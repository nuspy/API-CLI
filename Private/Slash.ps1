# Private/Slash.ps1 - the commands that start with a slash, in the terminal: the list from the server, a menu that follows what is typed (Up and Down to scroll,
# Tab to complete, Enter to run), a small line editor for `tadamoo`, and the way a line that starts with a slash is carried out.
# Written to run in Windows PowerShell 5.1 and in PowerShell 7. The file is plain ASCII: every word the person reads comes from the server, in their language.

$script:TdmMenuRows = 8

function Get-TaDaMooCommandList {
    # the commands of the Chat and the skills found on this PC, from the server (kept for a minute); an empty list when the server does not answer
    param([hashtable]$Settings, [switch]$Fresh)
    $age = if ($script:TdmState.CommandsAt) { ((Get-Date) - $script:TdmState.CommandsAt).TotalSeconds } else { 9999 }
    if (-not $Fresh -and $script:TdmState.Commands -and $age -lt 60) { return $script:TdmState.Commands }
    $list = @()
    try {
        $got = Invoke-TaDaMooApi -Method GET -Path ('/api/agent/commands?lang=' + $Settings.lang) -Settings $Settings
        $list = @($got.commands) + @($got.skills)
    } catch { $list = @() }
    $script:TdmState.Commands = $list
    $script:TdmState.CommandsAt = Get-Date
    $list
}

function Get-TaDaMooCandidates {
    # the commands that fit what was typed after the slash: names that begin with it first, then names that hold it, then descriptions that do; with nothing typed, the list as it is
    param([object[]]$Commands, [string]$Query)
    $q = $Query.ToLowerInvariant()
    $ranked = @(); $i = 0
    foreach ($c in @($Commands)) {
        $names = @([string]$c.name) + @($c.alias | ForEach-Object { [string]$_ })
        $rank = 3
        if ($q.Length -eq 0) { $rank = 0 }
        elseif (@($names | Where-Object { $_.StartsWith($q, [StringComparison]::Ordinal) }).Count) { $rank = 0 }
        elseif (@($names | Where-Object { $_.Contains($q) }).Count) { $rank = 1 }
        elseif (([string]$c.text).ToLowerInvariant().Contains($q)) { $rank = 2 }
        if ($rank -lt 3) { $ranked += [pscustomobject]@{ Rank = $rank; Order = $i; Item = $c } }
        $i++
    }
    @($ranked | Sort-Object -Property Rank, Order | ForEach-Object { $_.Item })
}

function Get-TaDaMooWidth {
    try { $w = [Console]::WindowWidth; if ($w -ge 20) { return $w } } catch { }
    100
}

function Format-TaDaMooMenuRow {
    # one row of the menu: the name, how its argument is written and what it does, cut to the width of the window; the chosen row is shown reversed
    param($Command, [bool]$On, [int]$Width)
    $esc = [char]27
    $text = '/' + [string]$Command.name
    if ($Command.args) { $text += ' ' + [string]$Command.args }
    if ($Command.text) { $text += '  -  ' + [string]$Command.text }
    if ($text.Length -gt $Width - 3) { $text = $text.Substring(0, [Math]::Max(1, $Width - 4)) + '~' }
    if ($On) { "$esc[7m $text $esc[0m" } else { "$esc[90m $text $esc[0m" }
}

function Write-TaDaMooMenu {
    # draws the menu under the line the cursor is on and puts the cursor back at the column it had; returns how many rows it wrote
    param([object[]]$Candidates, [int]$Selected, [int]$Column)
    $esc = [char]27; $out = [Console]::Out
    $rows = [Math]::Min($script:TdmMenuRows, @($Candidates).Count)
    if ($rows -lt 1) { return 0 }
    $first = [Math]::Max(0, [Math]::Min($Selected - $rows + 1, @($Candidates).Count - $rows))      # the window of rows follows the chosen one
    if ($Selected -lt $first) { $first = $Selected }
    $width = Get-TaDaMooWidth
    for ($r = 0; $r -lt $rows; $r++) {
        $idx = $first + $r
        $out.Write("`n$esc[K" + (Format-TaDaMooMenuRow -Command $Candidates[$idx] -On ($idx -eq $Selected) -Width $width))
    }
    $out.Write("$esc[$rows" + "A$esc[" + ($Column + 1) + 'G')
    $rows
}

function Clear-TaDaMooMenu {
    param([int]$Column)
    $esc = [char]27
    [Console]::Out.Write("$esc[J$esc[" + ($Column + 1) + 'G')
}

function Select-TaDaMooCommand {
    # a menu under the line being typed: the person types letters to narrow it, scrolls with Up and Down, and takes one with Tab or Enter (Esc leaves it).
    # `$KeySource` gives the keys (the console's by default). Returns the name of the command chosen, or $null.
    param([string]$Query = '', [hashtable]$Settings, [int]$Column = 0, [scriptblock]$KeySource = { [Console]::ReadKey($true) })
    $commands = Get-TaDaMooCommandList $Settings
    $q = $Query; $sel = 0
    while ($true) {
        $cands = @(Get-TaDaMooCandidates -Commands $commands -Query $q)
        if ($sel -ge $cands.Count) { $sel = [Math]::Max(0, $cands.Count - 1) }
        $null = Write-TaDaMooMenu -Candidates $cands -Selected $sel -Column $Column
        $k = & $KeySource
        Clear-TaDaMooMenu -Column $Column
        switch ($k.Key) {
            'UpArrow' { if ($cands.Count) { $sel = ($sel + $cands.Count - 1) % $cands.Count }; continue }
            'DownArrow' { if ($cands.Count) { $sel = ($sel + 1) % $cands.Count }; continue }
            'Escape' { return $null }
            'Tab' { if ($cands.Count) { return [string]$cands[$sel].name } else { return $null } }
            'Enter' { if ($cands.Count) { return [string]$cands[$sel].name } else { return $null } }
            'Backspace' { if ($q.Length) { $q = $q.Substring(0, $q.Length - 1); $sel = 0 } else { return $null }; continue }
            default {
                if ($k.KeyChar -and [int]$k.KeyChar -ge 32 -and $k.KeyChar -ne ' ') { $q += [string]$k.KeyChar; $sel = 0 }
            }
        }
    }
}





function Get-TaDaMooLastSeq {
    # where the events of a conversation stand, so that what was said before is not printed again
    param([string]$Id, [hashtable]$Settings)
    try {
        $got = Invoke-TaDaMooApi -Method GET -Path "/api/agent/sessions/$Id/events?after=0" -Settings $Settings
        $seqs = @($got.events | ForEach-Object { [int]$_.seq })
        if ($seqs.Count) { return ($seqs | Measure-Object -Maximum).Maximum }
    } catch { }
    0
}

function Invoke-TaDaMooSlash {
    # carries out one line that starts with a slash in the open conversation: the server does it and answers in lines; what only the terminal can do (a new conversation,
    # the clipboard, a file, another conversation) is done here. Returns the message the command wants sent to the model, '' for none, or $null when the first word is no command.
    param([Parameter(Mandatory)][string]$Line, [hashtable]$Settings)
    $id = $script:TdmState.Session
    $r = Invoke-TaDaMooApi -Method POST -Path "/api/agent/sessions/$id/cli-command" -Body @{ line = $Line; lang = $Settings.lang } -Settings $Settings
    if ($r.unknown) { return $null }
    foreach ($l in @($r.lines)) { [Console]::Out.WriteLine([string]$l) }
    switch ([string]$r.action) {
        'new_session' { New-TaDaMooSession $Settings (Get-TaDaMooTerminalInfo).cwd -Say }
        'resume' { Resume-TaDaMooSession ([string]$r.value) $Settings }
        'follow' { $cmd = Send-TaDaMooMessage '' $Settings $null -Follow; if ($cmd) { $script:TdmState.Pending = $cmd; Set-TaDaMooPending } }       # a run that is not a message (a skill): what it does is shown as for a message
        'copy' { try { Set-Clipboard -Value ([string]$r.value) } catch { Write-TaDaMooStep ([string]$_) } }
        'export' {
            $file = Join-Path (Get-Location -PSProvider FileSystem).ProviderPath ("tadamoo-$id.txt")
            [IO.File]::WriteAllText($file, [string]$r.value, (New-Object Text.UTF8Encoding($false)))
            [Console]::Out.WriteLine($file)
        }
        'switch' {
            $script:TdmState.Session = [string]$r.value
            $script:TdmState.Seq = Get-TaDaMooLastSeq ([string]$r.value) $Settings
        }
    }
    if ($r.send) { [string]$r.send } else { '' }
}

function Use-TaDaMooUtf8 {
    # the console reads UTF-8 while the server's words are printed; returns the encoding to put back
    $old = $null
    try { $old = [Console]::OutputEncoding; [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
    $old
}

function Restore-TaDaMooEncoding {
    param($Old)
    if ($null -ne $Old) { try { [Console]::OutputEncoding = $Old } catch { } }
}
