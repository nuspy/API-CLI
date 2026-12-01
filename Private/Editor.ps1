# Private/Editor.ps1 - the line editor of `tadamoo`: a prompt of several lines, moved through with the arrows, the words and the history, with the menu of the commands under it
# (Private/Slash.ps1), that goes on being typed in while the agent works. Written to run in Windows PowerShell 5.1 and in PowerShell 7. The file is plain ASCII.
#
# The text is kept as one string with "`n" between the lines. It is drawn by hand: each line is cut one column short of the window, so that the terminal never wraps it by itself and the
# row and the column of the cursor are known from the text alone.

# where the keys come from while the agent works (replaced by the checks)
$script:TdmKeys = @{ Available = { [Console]::KeyAvailable }; Read = { [Console]::ReadKey($true) }; Paste = $true; Line = { param($Prompt) Read-Host $Prompt } }

function New-TaDaMooEditor {
    param([string]$Label = 'tadamoo> ')
    @{ Label = $Label; Buf = ''; Pos = 0; Sel = 0; Closed = $false; Hist = -1; Draft = ''; CursorRow = 0; Drawn = $false; Commands = $null; Settings = $null; Width = 0; Detect = $false; ShownAt = 0 }
}

function Test-TaDaMooWordChar { param([char]$C) [char]::IsLetterOrDigit($C) -or $C -eq [char]'_' }

function Test-TaDaMooKeysWaiting {
    try { [Console]::KeyAvailable } catch { $false }
}

function Test-TaDaMooPaste {
    # true when the key just read is part of a paste, not a person pressing it: it came with no wait after the editor was last drawn, or more keys are already waiting.
    # Only an editor on a real console looks (Detect); the checks that feed keys by hand do not.
    param([hashtable]$Ed)
    if (-not $Ed.Detect) { return $false }
    $ms = ([Diagnostics.Stopwatch]::GetTimestamp() - $Ed.ShownAt) * 1000.0 / [Diagnostics.Stopwatch]::Frequency
    ($ms -lt 15) -or (Test-TaDaMooKeysWaiting)
}

function Get-TaDaMooSegments {
    # the rows the text takes, as (Start, Len) in the string: a line of the text longer than the room in a row goes on in the next row
    param([hashtable]$Ed, [int]$Width)
    $cap = [Math]::Max(8, $Width - 1 - $Ed.Label.Length)
    $segs = New-Object System.Collections.ArrayList
    $lines = $Ed.Buf -split "`n"
    $start = 0
    foreach ($line in $lines) {
        $n = [Math]::Max(1, [int][Math]::Ceiling($line.Length / $cap))
        for ($c = 0; $c -lt $n; $c++) {
            $len = [Math]::Min($cap, $line.Length - $c * $cap)
            $null = $segs.Add(@{ Start = $start + $c * $cap; Len = $len; Last = ($c -eq $n - 1); First = ($c -eq 0 -and $segs.Count -eq 0) })
        }
        $start += $line.Length + 1
    }
    , @($segs)
}

function Get-TaDaMooCursorRow {
    param($Segs, [int]$Pos)
    for ($r = 0; $r -lt $Segs.Count; $r++) {
        $s = $Segs[$r]
        if ($Pos -lt $s.Start + $s.Len -or ($Pos -eq $s.Start + $s.Len -and $s.Last)) { return $r }
    }
    $Segs.Count - 1
}

function Get-TaDaMooMenuState {
    # the commands to offer under the line, or none: only while a command is being named (a slash, no space, one line)
    param([hashtable]$Ed)
    if ($Ed.Closed -or -not $Ed.Buf.StartsWith('/') -or $Ed.Buf.IndexOf(' ') -ge 0 -or $Ed.Buf.IndexOf("`n") -ge 0 -or $Ed.Pos -ne $Ed.Buf.Length) { return @() }
    if ($null -eq $Ed.Commands) { $Ed.Commands = Get-TaDaMooCommandList $Ed.Settings }
    @(Get-TaDaMooCandidates -Commands $Ed.Commands -Query $Ed.Buf.Substring(1))
}

function Get-TaDaMooMenuRows {
    # the rows of the menu: at most the room it has, the window of them following the chosen one
    param($Cands, [int]$Selected, [int]$Width)
    $rows = [Math]::Min($script:TdmMenuRows, @($Cands).Count)
    $out = @()
    if ($rows -lt 1) { return $out }
    $first = [Math]::Max(0, [Math]::Min($Selected - $rows + 1, @($Cands).Count - $rows))
    if ($Selected -lt $first) { $first = $Selected }
    for ($r = 0; $r -lt $rows; $r++) { $idx = $first + $r; $out += (Format-TaDaMooMenuRow -Command $Cands[$idx] -On ($idx -eq $Selected) -Width $Width) }
    $out
}

function Hide-TaDaMooEditor {
    # takes the editor off the screen and leaves the cursor where its first row was
    param([hashtable]$Ed)
    if (-not $Ed.Drawn) { return }
    $esc = [char]27; $out = [Console]::Out
    if ($Ed.CursorRow -gt 0) { $out.Write("$esc[$($Ed.CursorRow)A") }
    $out.Write("`r$esc[J")
    $Ed.Drawn = $false; $Ed.CursorRow = 0
}

function Show-TaDaMooEditor {
    # draws the editor where its first row is (or where the cursor is, the first time), the menu under it, and puts the cursor back in the text
    param([hashtable]$Ed)
    $esc = [char]27; $out = [Console]::Out
    $width = Get-TaDaMooWidth
    $Ed.Width = $width
    if ($Ed.Drawn -and $Ed.CursorRow -gt 0) { $out.Write("$esc[$($Ed.CursorRow)A") }
    $segs = Get-TaDaMooSegments $Ed $width
    $cands = @(Get-TaDaMooMenuState $Ed)
    if ($Ed.Sel -ge $cands.Count) { $Ed.Sel = [Math]::Max(0, $cands.Count - 1) }
    $pad = ' ' * $Ed.Label.Length
    $rows = @()
    for ($r = 0; $r -lt $segs.Count; $r++) {
        $s = $segs[$r]
        $rows += ($(if ($r -eq 0) { $Ed.Label } else { $pad }) + $Ed.Buf.Substring($s.Start, $s.Len))
    }
    $menu = @(Get-TaDaMooMenuRows $cands $Ed.Sel $width)
    $out.Write("`r$esc[J" + (($rows + $menu) -join "`n"))
    $cursorRow = Get-TaDaMooCursorRow $segs $Ed.Pos
    $col = $Ed.Label.Length + ($Ed.Pos - $segs[$cursorRow].Start)
    $up = ($rows.Count + $menu.Count - 1) - $cursorRow
    if ($up -gt 0) { $out.Write("$esc[$up" + 'A') }
    $out.Write("$esc[" + ($col + 1) + 'G')
    $Ed.CursorRow = $cursorRow; $Ed.Drawn = $true
    $Ed.ShownAt = [Diagnostics.Stopwatch]::GetTimestamp()
}

function Out-TaDaMooLine {
    # a line printed for the person: above the editor when one is on the screen, so that what is being typed is neither covered nor cut
    param([string]$Text)
    $ed = $script:TdmState.Editor
    if ($ed -and $ed.Drawn) { Hide-TaDaMooEditor $ed; [Console]::Out.WriteLine($Text); Show-TaDaMooEditor $ed } else { [Console]::Out.WriteLine($Text) }
}

function Move-TaDaMooWord {
    # the position a word further on (to its end) or back (to its start)
    param([string]$Text, [int]$Pos, [int]$Dir)
    $i = $Pos
    if ($Dir -gt 0) {
        while ($i -lt $Text.Length -and -not (Test-TaDaMooWordChar $Text[$i])) { $i++ }
        while ($i -lt $Text.Length -and (Test-TaDaMooWordChar $Text[$i])) { $i++ }
    } else {
        while ($i -gt 0 -and -not (Test-TaDaMooWordChar $Text[$i - 1])) { $i-- }
        while ($i -gt 0 -and (Test-TaDaMooWordChar $Text[$i - 1])) { $i-- }
    }
    $i
}

function Update-TaDaMooEditor {
    # one key into the editor. Returns 'submit' when the text is to be sent, 'eof' for Ctrl+D on an empty line, else 'none'.
    # Enter sends; Shift+Enter, or a backslash before Enter, goes to a new line, and so does every Enter of a paste (the lines of a pasted text are not sent one by one). Left and Right move; with Ctrl a word; Up and Down move between the rows of the text and, past its first
    # or last row, through the lines sent before (what was being typed comes back when the way down ends); Shift+Delete takes away a word.
    param([hashtable]$Ed, $Key)
    $shift = [bool]($Key.Modifiers -band [ConsoleModifiers]::Shift)
    $ctrl = [bool]($Key.Modifiers -band [ConsoleModifiers]::Control)
    $cands = @(Get-TaDaMooMenuState $Ed)
    $chosen = if ($cands.Count) { $cands[[Math]::Min($Ed.Sel, $cands.Count - 1)] } else { $null }
    $width = if ($Ed.Width -gt 0) { $Ed.Width } else { Get-TaDaMooWidth }
    switch ($Key.Key) {
        'Enter' {
            $pasted = (-not $ctrl) -and $Ed.Buf.Length -gt 0 -and (Test-TaDaMooPaste $Ed)
            if ($pasted -and $Key.KeyChar -eq [char]10 -and $Ed.Pos -gt 0 -and $Ed.Buf[$Ed.Pos - 1] -eq [char]10) { return 'none' }       # the line feed that follows the carriage return of a pasted line break
            if ($shift -or $pasted) { $Ed.Buf = $Ed.Buf.Insert($Ed.Pos, "`n"); $Ed.Pos++; $Ed.Sel = 0; return 'none' }
            if ($Ed.Pos -gt 0 -and $Ed.Buf[$Ed.Pos - 1] -eq [char]92) { $Ed.Buf = $Ed.Buf.Remove($Ed.Pos - 1, 1).Insert($Ed.Pos - 1, "`n"); $Ed.Sel = 0; return 'none' }
            if ($chosen -and $Ed.Buf.Substring(1) -ne [string]$chosen.name) {
                if (-not $chosen.args -and $chosen.kind -ne 'ask') { $Ed.Buf = '/' + [string]$chosen.name; $Ed.Pos = $Ed.Buf.Length; return 'submit' }
                $Ed.Buf = '/' + [string]$chosen.name + ' '; $Ed.Pos = $Ed.Buf.Length; $Ed.Sel = 0; $Ed.Closed = $false; return 'none'
            }
            return 'submit'
        }
        'Tab' {
            if ($chosen) { $Ed.Buf = '/' + [string]$chosen.name + ' '; $Ed.Pos = $Ed.Buf.Length; $Ed.Sel = 0 }
            elseif (Test-TaDaMooPaste $Ed) { $Ed.Buf = $Ed.Buf.Insert($Ed.Pos, '    '); $Ed.Pos += 4; $Ed.Closed = $false; $Ed.Sel = 0 }        # the indent of a pasted text
            return 'none'
        }
        'RightArrow' {
            if ($chosen -and $Ed.Pos -eq $Ed.Buf.Length) { $Ed.Buf = '/' + [string]$chosen.name + ' '; $Ed.Pos = $Ed.Buf.Length; $Ed.Sel = 0 }
            elseif ($ctrl) { $Ed.Pos = Move-TaDaMooWord $Ed.Buf $Ed.Pos 1 }
            elseif ($Ed.Pos -lt $Ed.Buf.Length) { $Ed.Pos++ }
            return 'none'
        }
        'LeftArrow' { if ($ctrl) { $Ed.Pos = Move-TaDaMooWord $Ed.Buf $Ed.Pos -1 } elseif ($Ed.Pos -gt 0) { $Ed.Pos-- }; return 'none' }
        'UpArrow' {
            if ($cands.Count) { $Ed.Sel = ($Ed.Sel + $cands.Count - 1) % $cands.Count; return 'none' }
            $segs = Get-TaDaMooSegments $Ed $width
            $r = Get-TaDaMooCursorRow $segs $Ed.Pos
            if ($r -gt 0) { $col = $Ed.Pos - $segs[$r].Start; $p = $segs[$r - 1]; $Ed.Pos = $p.Start + [Math]::Min($col, $p.Len); return 'none' }
            $hist = @($script:TdmState.History)
            if ($hist.Count -gt 0 -and $Ed.Hist -lt $hist.Count - 1) {
                if ($Ed.Hist -lt 0) { $Ed.Draft = $Ed.Buf }
                $Ed.Hist++; $Ed.Buf = [string]$hist[$Ed.Hist]; $Ed.Pos = $Ed.Buf.Length; $Ed.Closed = $true
            }
            return 'none'
        }
        'DownArrow' {
            if ($cands.Count) { $Ed.Sel = ($Ed.Sel + 1) % $cands.Count; return 'none' }
            $segs = Get-TaDaMooSegments $Ed $width
            $r = Get-TaDaMooCursorRow $segs $Ed.Pos
            if ($r -lt $segs.Count - 1) { $col = $Ed.Pos - $segs[$r].Start; $n = $segs[$r + 1]; $Ed.Pos = $n.Start + [Math]::Min($col, $n.Len); return 'none' }
            if ($Ed.Hist -ge 0) {
                $Ed.Hist--
                $Ed.Buf = if ($Ed.Hist -ge 0) { [string]@($script:TdmState.History)[$Ed.Hist] } else { $Ed.Draft }
                $Ed.Pos = $Ed.Buf.Length; $Ed.Closed = ($Ed.Hist -ge 0)
            }
            return 'none'
        }
        'Home' { $Ed.Pos = if ($Ed.Pos -eq 0) { 0 } else { $Ed.Buf.LastIndexOf("`n", $Ed.Pos - 1) + 1 }; return 'none' }
        'End' { $e = $Ed.Buf.IndexOf("`n", $Ed.Pos); $Ed.Pos = if ($e -lt 0) { $Ed.Buf.Length } else { $e }; return 'none' }
        'Escape' { if ($cands.Count) { $Ed.Closed = $true } else { $Ed.Buf = ''; $Ed.Pos = 0 }; return 'none' }
        'Backspace' {
            if ($ctrl -and $Ed.Pos -gt 0) { $to = Move-TaDaMooWord $Ed.Buf $Ed.Pos -1; $Ed.Buf = $Ed.Buf.Remove($to, $Ed.Pos - $to); $Ed.Pos = $to }
            elseif ($Ed.Pos -gt 0) { $Ed.Buf = $Ed.Buf.Remove($Ed.Pos - 1, 1); $Ed.Pos-- }
            $Ed.Closed = $false; $Ed.Sel = 0; return 'none'
        }
        'Delete' {
            if ($shift -or $ctrl) { $to = Move-TaDaMooWord $Ed.Buf $Ed.Pos 1; if ($to -gt $Ed.Pos) { $Ed.Buf = $Ed.Buf.Remove($Ed.Pos, $to - $Ed.Pos) } }
            elseif ($Ed.Pos -lt $Ed.Buf.Length) { $Ed.Buf = $Ed.Buf.Remove($Ed.Pos, 1) }
            $Ed.Closed = $false; $Ed.Sel = 0; return 'none'
        }
        default {
            if ($ctrl -and $Key.Key -eq 'D' -and -not $Ed.Buf.Length) { return 'eof' }
            if ($Key.KeyChar -and [int]$Key.KeyChar -ge 32) { $Ed.Buf = $Ed.Buf.Insert($Ed.Pos, [string]$Key.KeyChar); $Ed.Pos++; $Ed.Closed = $false; $Ed.Sel = 0 }
            return 'none'
        }
    }
}

function Read-TaDaMooLine {
    # one prompt typed in the terminal; replaces Read-Host for `tadamoo`. Returns the text, or $null on Ctrl+D. With -Editor the text and the history of an editor already in use go on
    # (what was typed while the agent worked is still there).
    param([string]$Prompt = 'tadamoo', [hashtable]$Settings, [hashtable]$Editor, [scriptblock]$KeySource = { [Console]::ReadKey($true) })
    $ed = if ($Editor) { $Editor } else { New-TaDaMooEditor -Label ($Prompt + '> ') }
    $ed.Settings = $Settings
    $ed.Detect = -not $PSBoundParameters.ContainsKey('KeySource')          # the keys of a console are looked at for a paste; keys handed in by a check are not
    $script:TdmState.Editor = $ed
    try {
        while ($true) {
            if ($ed.Detect -and (Test-TaDaMooKeysWaiting)) { $ed.ShownAt = [Diagnostics.Stopwatch]::GetTimestamp() } else { Show-TaDaMooEditor $ed }        # a paste is drawn once, when it has all come
            $k = & $KeySource
            $r = Update-TaDaMooEditor $ed $k
            if ($r -eq 'eof') { Hide-TaDaMooEditor $ed; [Console]::Out.WriteLine(''); return $null }
            if ($r -eq 'submit') {
                $text = $ed.Buf
                $ed.Pos = $ed.Buf.Length; $ed.Closed = $true; Show-TaDaMooEditor $ed                       # the text as sent, with no menu under it
                [Console]::Out.WriteLine()
                $ed.Drawn = $false; $ed.CursorRow = 0
                $ed.Buf = ''; $ed.Pos = 0; $ed.Sel = 0; $ed.Closed = $false; $ed.Hist = -1; $ed.Draft = ''
                return $text
            }
        }
    } finally { $script:TdmState.Editor = $null }
}

function Add-TaDaMooHistory {
    param([string]$Line)
    if ($Line -and ($script:TdmState.History.Count -eq 0 -or $script:TdmState.History[0] -ne $Line)) {
        $script:TdmState.History = @($Line) + @($script:TdmState.History | Select-Object -First 49)
    }
}
