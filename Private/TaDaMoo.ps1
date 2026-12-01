# Private/TaDaMoo.ps1 - the terminal as a face of the TaDaMoo harness: a line that starts with the prefix goes to an agent, its answer is printed under the prompt.
# Written to run in Windows PowerShell 5.1 and in PowerShell 7. The file is plain ASCII: the prefix and the bar are built from their code points.

$script:TdmDefaults = [ordered]@{
    prefix = [string][char]0x00A7           # the section sign
    color  = '#2E7BFF'                      # the colour of the agent's result, electric blue
    server = 'http://127.0.0.1:7232'
    key    = ''
    mode   = ''                             # empty: the level the server gives the chat; a level above the one set in Settings is refused by the server
    lang   = 'it'                           # the language of the commands' descriptions and answers: it or en
    effort = ''                             # the thinking level a new conversation of the terminal starts with: none low medium high xhigh max auto; empty: the profile's
}
$script:TdmState = @{ Session = $null; Cwd = ''; Mark = 0; Transcript = ''; Pending = ''; Seq = 0; Commands = $null; CommandsAt = $null; History = @(); Editor = $null }

function Get-TaDaMooSettingsPath {
    $base = if ($env:APPDATA) { Join-Path $env:APPDATA 'TaDaMoo' } else { Join-Path $HOME '.tadamoo' }
    Join-Path $base 'terminal.json'
}

function Get-TaDaMooSettings {
    $out = @{}
    foreach ($k in $script:TdmDefaults.Keys) { $out[$k] = $script:TdmDefaults[$k] }
    $path = Get-TaDaMooSettingsPath
    if (Test-Path -LiteralPath $path) {
        try {
            $raw = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8) | ConvertFrom-Json
            foreach ($k in @($out.Keys)) { if ($raw.PSObject.Properties.Name -contains $k -and "$($raw.$k)".Length -gt 0) { $out[$k] = "$($raw.$k)" } }
        } catch { }
    }
    $out
}

# -- colour ---------------------------------------------------------------------------------------------------------

function ConvertTo-TaDaMooAnsi([string]$Hex) {
    $h = $Hex.TrimStart('#')
    if ($h -notmatch '^[0-9a-fA-F]{6}$') { $h = '2E7BFF' }
    $r = [Convert]::ToInt32($h.Substring(0, 2), 16); $g = [Convert]::ToInt32($h.Substring(2, 2), 16); $b = [Convert]::ToInt32($h.Substring(4, 2), 16)
    "$([char]27)[38;2;$r;$g;${b}m"
}

function Write-TaDaMooResult([string]$Text, [hashtable]$Settings) {
    # the agent's answer: its Markdown coloured by the server (headings, bold, lists, tables, code with its syntax), after a bar in the accent colour that keeps it recognisable where there is no colour
    $on = ConvertTo-TaDaMooAnsi $Settings.color; $off = "$([char]27)[0m"
    $bar = "$on$([char]0x2502)$off "
    $lines = $null
    try {
        $got = Invoke-TaDaMooApi -Method POST -Path '/api/cli/render' -Body @{ text = $Text; width = ((Get-TaDaMooWidth) - 3); accent = [string]$Settings.color } -Settings $Settings
        if ($got.ansi) { $lines = @(([string]$got.ansi) -split "\r?\n") }
    } catch { $lines = $null }
    if ($null -eq $lines) { $lines = @($Text -split "\r?\n") }
    foreach ($line in $lines) { Out-TaDaMooLine ($bar + $line + $off) }
}

function Write-TaDaMooStep([string]$Text, [string]$Tool = '') {
    # a step of the agent, grey, or in a colour that says what kind of work it is: looking (cyan), changing (yellow), commands (magenta), the web (blue); an error is red
    $esc = [char]27
    $code = '90'
    if ($Tool) {
        if ($Tool -match '(?i)shell|exec|run_|terminal|bash|powershell|command') { $code = '35' }
        elseif ($Tool -match '(?i)write|edit|create|replace|delete|move|copy|save|publish|install') { $code = '33' }
        elseif ($Tool -match '(?i)browse|web|fetch|http|url|online') { $code = '34' }
        elseif ($Tool -match '(?i)read|list|search|find|grep|glob|get|open|view|recall|outline|query') { $code = '36' }
    } elseif ($Text -match '^(?i)(error|the conversation is blocked)') { $code = '31' }
    Out-TaDaMooLine "$esc[${code}m  $Text$esc[0m"
}

# -- the server -----------------------------------------------------------------------------------------------------

function Invoke-TaDaMooApi {
    param([string]$Method, [string]$Path, $Body, [hashtable]$Settings)
    $uri = $Settings.server.TrimEnd('/') + $Path
    $headers = @{}
    if ($Settings.key) { $headers['Authorization'] = "Bearer $($Settings.key)" }
    $args = @{ Uri = $uri; Method = $Method; Headers = $headers; UseBasicParsing = $true; ErrorAction = 'Stop'; TimeoutSec = 60 }
    if ($null -ne $Body) {
        $args['Body'] = [Text.Encoding]::UTF8.GetBytes(($Body | ConvertTo-Json -Depth 8 -Compress))
        $args['ContentType'] = 'application/json; charset=utf-8'
    }
    $script:TdmState.ApiDown = $false
    try { $resp = Invoke-WebRequest @args } catch {
        $msg = $_.Exception.Message
        # no answer at all (timeout, refused, reset) or a server error: the server is busy or gone for a while, which the one who is waiting for it may outlast
        $reply = $_.Exception.Response
        $script:TdmState.ApiDown = (-not $reply) -or ([int]$reply.StatusCode -ge 500)
        $body = if ($_.ErrorDetails -and $_.ErrorDetails.Message) { $_.ErrorDetails.Message } else { '' }
        if (-not $body -and $_.Exception.Response -and ($_.Exception.Response | Get-Member -Name GetResponseStream -ErrorAction SilentlyContinue)) {
            try { $body = (New-Object IO.StreamReader($_.Exception.Response.GetResponseStream())).ReadToEnd() } catch { }
        }
        if ($body) { try { $j = $body | ConvertFrom-Json; if ($j.error.message) { $msg = [string]$j.error.message } } catch { } }
        throw "TaDaMoo ($($Settings.server)): $msg"
    }
    [Text.Encoding]::UTF8.GetString($resp.RawContentStream.ToArray()) | ConvertFrom-Json
}

function Get-TaDaMooTerminalInfo {
    $v = $PSVersionTable.PSVersion
    $os = if ($PSVersionTable.PSObject.Properties.Name -contains 'OS' -and $PSVersionTable.OS) { [string]$PSVersionTable.OS } else { 'Windows' }
    $venv = if ($env:VIRTUAL_ENV) { $env:VIRTUAL_ENV } elseif ($env:CONDA_PREFIX) { $env:CONDA_PREFIX } else { '' }
    $cwd = (Get-Location -PSProvider FileSystem).ProviderPath
    @{ shell = 'PowerShell'; version = $v.ToString(); os = $os; cwd = $cwd; venv = $venv }
}

# -- the conversation of this terminal ------------------------------------------------------------------------------

function Stop-TaDaMooSession([hashtable]$Settings) {
    # leaving a conversation keeps it, with its name, to be found again (tadamoo --continue, /resume, the list of Agentic coding); one with nothing said in it is deleted
    $id = $script:TdmState.Session
    if ($id) {
        $said = $true
        try {
            $h = Invoke-TaDaMooApi -Method GET -Path "/api/agent/sessions/$id/history" -Settings $Settings
            $said = (@($h.messages).Count -gt 0) -or ([int]$h.turns -gt 0)
        } catch { }                                          # a server that does not answer: the conversation stays
        if (-not $said) {
            try { $null = Invoke-TaDaMooApi -Method POST -Path "/api/agent/sessions/$id/close" -Body @{} -Settings $Settings } catch { }
            try { $null = Invoke-TaDaMooApi -Method POST -Path "/api/agent/sessions/$id/delete" -Body @{} -Settings $Settings } catch { }
        }
    }
    $script:TdmState.Session = $null; $script:TdmState.Seq = 0
}

function New-TaDaMooSession([hashtable]$Settings, [string]$Cwd, [switch]$Say) {
    Stop-TaDaMooSession $Settings                            # the one before stays, unless nothing was said in it
    $make = @{ workspace = $Cwd; worktree = 'off'; origin = 'terminal' }    # the server names it and lists it with the folder
    if ($Settings.mode) { $make['mode'] = $Settings.mode }
    $made = Invoke-TaDaMooApi -Method POST -Path '/api/agent/sessions' -Settings $Settings -Body $make
    $id = if ($made.session -is [string]) { $made.session } elseif ($made.session.id) { $made.session.id } else { $made.id }
    if (-not $id) { throw 'TaDaMoo did not say which conversation it made.' }
    $script:TdmState.Session = [string]$id; $script:TdmState.Seq = 0
    if ($Settings.effort) { Set-TaDaMooEffort $Settings $Settings.effort }
    if ($Say -and $made.session.title) { Write-TaDaMooStep $(if ($Settings.lang -eq 'en') { "conversation: $($made.session.title)" } else { "conversazione: $($made.session.title)" }) }
}

function ConvertTo-TaDaMooFolderKey([string]$Path) {
    ([string]$Path).Replace('\', '/').TrimEnd('/').ToLowerInvariant()
}

function Find-TaDaMooLastSession {
    # the conversation of this folder used last (one of the terminal or one of Agentic coding), with something said in it; $null when there is none
    param([hashtable]$Settings, [string]$Cwd)
    $want = ConvertTo-TaDaMooFolderKey $Cwd
    $all = Invoke-TaDaMooApi -Method GET -Path '/api/agent/sessions' -Settings $Settings
    $rows = @(@($all.sessions) | Where-Object { $_.state -ne 'closed' -and -not $_.ask_only -and [int]$_.turns -gt 0 -and (ConvertTo-TaDaMooFolderKey $_.workspace) -eq $want })
    if (-not $rows.Count) { return $null }
    $rows | Sort-Object -Property @{ Expression = { [double]$_.updated } } -Descending | Select-Object -First 1
}

function Show-TaDaMooHistory {
    # what was said in a conversation, in the colours of a live one: the person's words, the steps of the agent, its answers
    param([string]$Id, [hashtable]$Settings)
    $esc = [char]27
    $h = Invoke-TaDaMooApi -Method GET -Path "/api/agent/sessions/$Id/history" -Settings $Settings
    foreach ($m in @($h.messages)) {
        if ($m.role -eq 'user') {
            $text = if ($m.raw) { [string]$m.raw } else { [string]$m.content }
            $text = ($text -split "\r?\n\r?\n\[the terminal since your last answer")[0].Trim()
            if (-not $text -or $text.StartsWith('[terminal] ')) { continue }      # the note of the shell is the harness's, not the person's words
            $first = $true
            foreach ($line in ($text -split "\r?\n")) {
                Out-TaDaMooLine ("$esc[1m" + $(if ($first) { '> ' } else { '  ' }) + $line + "$esc[0m"); $first = $false
            }
        }
        elseif ($m.role -eq 'assistant') {
            foreach ($c in @($m.tool_calls)) {
                $fn = if ($c.function) { $c.function } else { $c }
                if (-not $fn.name) { continue }
                $argText = if ($fn.arguments -is [string]) { [string]$fn.arguments } else { ($fn.arguments | ConvertTo-Json -Compress -Depth 3) }
                $argText = $argText -replace '\s+', ' '
                if ($argText.Length -gt 80) { $argText = $argText.Substring(0, 80) + '...' }
                Write-TaDaMooStep ("{0} {1}" -f $fn.name, $argText) ([string]$fn.name)
            }
            if ($m.content -is [string] -and $m.content.Trim()) { Write-TaDaMooResult ([string]$m.content) $Settings }
        }
    }
}

function Resume-TaDaMooSession {
    # moves to a conversation that exists (the last of the folder, or one chosen with /resume) and shows what was said in it
    param([string]$Id, [hashtable]$Settings)
    if ($Id -ne $script:TdmState.Session) { Stop-TaDaMooSession $Settings }
    $script:TdmState.Session = $Id
    $script:TdmState.Seq = Get-TaDaMooLastSeq $Id $Settings
    Show-TaDaMooHistory $Id $Settings
    try {
        $rec = (Invoke-TaDaMooApi -Method GET -Path "/api/agent/sessions/$Id/history" -Settings $Settings).session
        if ($rec.title) { Write-TaDaMooStep $(if ($Settings.lang -eq 'en') { "conversation: $($rec.title)" } else { "conversazione: $($rec.title)" }) }
    } catch { }
}

function Set-TaDaMooEffort {
    # the thinking level of the open conversation, with the names of the Chat's /effort (high and auto are the profile's own)
    param([hashtable]$Settings, [string]$Level)
    $map = @{ none = 'none'; off = 'none'; low = 'low'; medium = 'medium'; high = ''; auto = ''; 'default' = ''; xhigh = 'xhigh'; max = 'max' }
    $want = $Level.ToLowerInvariant()
    if (-not $map.ContainsKey($want)) { throw "the thinking level is one of: none, low, medium, high, xhigh, max, auto" }
    $null = Invoke-TaDaMooApi -Method POST -Path "/api/agent/sessions/$($script:TdmState.Session)/effort" -Body @{ level = $map[$want] } -Settings $Settings
}

function Get-TaDaMooTranscriptSince {
    # what appeared in this window since the mark: the commands the person ran and what they printed (kept in the transcript file)
    $path = $script:TdmState.Transcript
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { return '' }
    try {
        $fs = New-Object IO.FileStream($path, 'Open', 'Read', 'ReadWrite')
        try {
            $from = [Math]::Min([int64]$script:TdmState.Mark, $fs.Length); $fs.Position = $from
            $text = (New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)).ReadToEnd()
        } finally { $fs.Dispose() }
    } catch { return '' }
    $text = ($text -split "\r?\n" | Where-Object { $_ -notmatch '^\*{10,}|^(Windows PowerShell|PowerShell) transcript (start|end)|^Start time:|^End time:|^Username:|^RunAs User:|^Configuration Name:|^Machine:|^Host Application:|^Process ID:|^PSVersion:|^PSEdition:|^GitCommitId:|^OS:|^Platform:|^PSCompatibleVersions:|^PSRemotingProtocolVersion:|^SerializationVersion:|^WSManStackVersion:' }) -join "`n"
    $text = $text.Trim()
    if ($text.Length -gt 20000) { $text = '[... earlier output left out]' + "`n" + $text.Substring($text.Length - 20000) }
    $text
}

function Set-TaDaMooMark {
    $path = $script:TdmState.Transcript
    $script:TdmState.Mark = if ($path -and (Test-Path -LiteralPath $path)) { (Get-Item -LiteralPath $path).Length } else { 0 }
}

function ConvertTo-TaDaMooCardAnswer {
    # the questions of a card (the agent's ask_user) put to the person in the terminal, one after the other; returns the answer as the page sends it ("ask:" and a JSON text)
    # Numbers choose an option; Enter takes the recommended one; 0 skips every question and c answers in the chat; a text that is no number is the person's own answer where that is allowed.
    param($Ask, [string]$Lang, [scriptblock]$ReadLine, [scriptblock]$Say)
    $it = $Lang -ne 'en'
    $esc = [char]27
    $answers = @{}
    if ($Ask.intro) { & $Say "$esc[33m$($Ask.intro)$esc[0m" }
    $help = if ($it) { '0 salta le domande, c risponde nella chat' } else { '0 skips the questions, c answers in the chat' }
    foreach ($q in @($Ask.questions)) {
        $kind = [string]$q.kind
        $opts = @($q.options)
        $required = $q.required -ne $false
        $other = [bool]$q.allow_other
        & $Say "$esc[33m? $($q.text)$esc[0m"
        for ($i = 0; $i -lt $opts.Count; $i++) {
            $mark = if ($opts[$i].recommended) { if ($it) { ' (consigliata)' } else { ' (recommended)' } } else { '' }
            $desc = if ($opts[$i].description) { "  - $($opts[$i].description)" } else { '' }
            & $Say ("  {0}. {1}{2}{3}" -f ($i + 1), $opts[$i].label, $mark, $desc)
        }
        $recommended = @($opts | Where-Object { $_.recommended } | ForEach-Object { [string]$_.id })
        $picked = @(); $text = ''
        while ($true) {
            $prompt = switch ($kind) {
                'free'  { if ($q.default) { "$(if ($it) { 'scrivi la risposta' } else { 'type the answer' }) [$($q.default)], $help" } else { "$(if ($it) { 'scrivi la risposta' } else { 'type the answer' }), $help" } }
                'multi' { "$(if ($it) { 'numeri separati da virgola' } else { 'numbers separated by commas' }), $help" }
                default { "$(if ($it) { "scegli 1-$($opts.Count)" } else { "choose 1-$($opts.Count)" })$(if ($other) { if ($it) { ' o scrivi la tua' } else { ' or type your own' } }), $help" }
            }
            $line = ([string](& $ReadLine $prompt)).Trim()
            if ($line -eq '0') { return 'ask:' + (@{ status = 'skipped'; answers = @{} } | ConvertTo-Json -Compress) }
            if ($line -eq 'c') { return 'ask:' + (@{ status = 'chat'; answers = @{} } | ConvertTo-Json -Compress) }
            if ($kind -eq 'free') {
                $text = if ($line) { $line } else { [string]$q.default }
                if ($text -or -not $required) { break }
                continue
            }
            if (-not $line) {
                if ($recommended.Count) { $picked = if ($kind -eq 'multi') { $recommended } else { @($recommended[0]) }; break }
                if (-not $required) { break }
                continue
            }
            $numbers = @($line -split '[,\s]+' | Where-Object { $_ })
            $ok = $numbers.Count -gt 0
            $chosen = @()
            foreach ($w in $numbers) { $n = 0; if ([int]::TryParse($w, [ref]$n) -and $n -ge 1 -and $n -le $opts.Count) { $chosen += [string]$opts[$n - 1].id } else { $ok = $false } }
            if ($ok -and ($kind -eq 'multi' -or $chosen.Count -eq 1)) { $picked = @($chosen | Select-Object -Unique); break }
            if (-not $ok -and $other) { $text = $line; break }
        }
        $answers[[string]$q.id] = @{ picked = [string[]]$picked; text = $text }
    }
    'ask:' + (@{ status = 'submitted'; answers = $answers } | ConvertTo-Json -Compress -Depth 5)
}

function Send-TaDaMooAnswer($Ask, [hashtable]$Settings) {
    # a question the agent waits on (permission to run something): asked here, in the terminal; Enter alone is the last choice, which is a refusal
    $ed = $script:TdmState.Editor
    if ($ed) { Hide-TaDaMooEditor $ed }
    $read = if ($script:TdmKeys.Line) { $script:TdmKeys.Line } else { { param($Prompt) Read-Host $Prompt } }
    if (@($Ask.questions).Count) {                                  # a card of questions: asked here, and answered as the page would
        $value = ConvertTo-TaDaMooCardAnswer $Ask ([string]$Settings.lang) $read { param($Text) [Console]::Out.WriteLine($Text) }
        $null = Invoke-TaDaMooApi -Method POST -Path "/api/agent/sessions/$($script:TdmState.Session)/answer" -Body @{ ask = $Ask.id; value = $value } -Settings $Settings
        return
    }
    if ($Ask.free) {                                                 # a code the agent needs (a second factor): typed here
        [Console]::Out.WriteLine("$([char]27)[33m? $($Ask.question)$([char]27)[0m")
        $code = [string](& $read $(if ($Settings.lang -eq 'en') { 'code' } else { 'codice' }))
        $null = Invoke-TaDaMooApi -Method POST -Path "/api/agent/sessions/$($script:TdmState.Session)/answer" -Body @{ ask = $Ask.id; value = $code.Trim() } -Settings $Settings
        return
    }
    $options = @($Ask.options | Where-Object { $_.value })
    if (-not $options) { Write-TaDaMooStep "the agent asks: $($Ask.question) (answer it in the TaDaMoo page)"; return }
    [Console]::Out.WriteLine("$([char]27)[33m? $($Ask.question)$([char]27)[0m")
    for ($i = 0; $i -lt $options.Count; $i++) { [Console]::Out.WriteLine(("  {0}. {1}" -f ($i + 1), $options[$i].label)) }
    $pick = Read-Host ("choose 1-{0} (Enter: {1})" -f $options.Count, $options[-1].label)
    $n = 0
    $chosen = if ([int]::TryParse($pick, [ref]$n) -and $n -ge 1 -and $n -le $options.Count) { $options[$n - 1] } else { $options[-1] }
    $null = Invoke-TaDaMooApi -Method POST -Path "/api/agent/sessions/$($script:TdmState.Session)/answer" -Body @{ ask = $Ask.id; value = $chosen.value } -Settings $Settings
}

function Get-TaDaMooRouteWords {
    # what the agent did with a message that came while it worked, in a few ASCII words of the person's language
    param([string]$Lang, $Event)
    $it = $Lang -ne 'en'
    switch ([string]$Event.how) {
        'steer' { if ($it) { '-> unito al lavoro in corso' } else { '-> joined to the work in hand' } }
        'queue' { if ($it) { '-> in coda: parte quando il lavoro in corso finisce' } else { '-> queued: it starts when the work in hand is done' } }
        'urgent' { if ($it) { '-> urgente: lo faccio prima, poi riprendo il lavoro' } else { '-> urgent: done first, then the work in hand goes on' } }
        'parallel' { if ($it) { '-> in parallelo al lavoro in corso' } else { '-> in parallel with the work in hand' } }
        default { '-> ' + [string]$Event.how }
    }
}

function Submit-TaDaMooWhileBusy {
    # a line typed while the agent works goes to it as it would in the Chat: the agent looks at it and joins it to the work, queues it or does it first; a command of the Chat is carried out
    param([hashtable]$Ed, [hashtable]$Settings)
    $text = $Ed.Buf.Trim()
    $Ed.Buf = ''; $Ed.Pos = 0; $Ed.Sel = 0; $Ed.Closed = $false; $Ed.Hist = -1; $Ed.Draft = ''
    if (-not $text) { Show-TaDaMooEditor $Ed; return }
    Add-TaDaMooHistory $text
    Out-TaDaMooLine ("$([char]27)[90m> " + ($text -replace "`n", "$([char]27)[0m$([char]27)[90m`n  ") + "$([char]27)[0m")
    try {
        if ($text.StartsWith('/')) {
            $send = Invoke-TaDaMooSlash $text $Settings
            if ($null -eq $send) { $send = $text }
            $text = [string]$send
        }
        if ($text) { $null = Invoke-TaDaMooApi -Method POST -Path "/api/agent/sessions/$($script:TdmState.Session)/send" -Body @{ text = $text; terminal = (Get-TaDaMooTerminalInfo) } -Settings $Settings }
    } catch { Write-TaDaMooStep ("error: " + [string]$_) }
    Show-TaDaMooEditor $Ed
}

function Send-TaDaMooMessage {
    # sends one message and prints what the agent does until it is done; returns the command it wants on the prompt, or ''.
    # With -Editor the person goes on typing while it works: a line sent then is looked at by the agent (joined to the task, queued, or done first).
    param([string]$Text, [hashtable]$Settings, [hashtable]$Editor, [switch]$Follow)
    $id = $script:TdmState.Session
    if (-not $Follow) { $null = Invoke-TaDaMooApi -Method POST -Path "/api/agent/sessions/$id/send" -Body @{ text = $Text; terminal = (Get-TaDaMooTerminalInfo) } -Settings $Settings }
    $command = ''; $last = ''; $finished = $false; $silent = $false
    $ed = $Editor
    if ($ed) { $ed.Settings = $Settings; $script:TdmState.Editor = $ed; Show-TaDaMooEditor $ed }
    try {
        while ($true) {
            $until = (Get-Date).AddMilliseconds(400)
            do {
                if ($ed -and (& $script:TdmKeys.Available)) {
                    $k = & $script:TdmKeys.Read
                    $ed.Detect = [bool]$script:TdmKeys.Paste
                    $r = Update-TaDaMooEditor $ed $k
                    if ($r -eq 'submit') { Submit-TaDaMooWhileBusy $ed $Settings }
                    elseif ($ed.Detect -and (Test-TaDaMooKeysWaiting)) { $ed.ShownAt = [Diagnostics.Stopwatch]::GetTimestamp() }
                    else { Show-TaDaMooEditor $ed }
                } else { Start-Sleep -Milliseconds 25 }
            } while ((Get-Date) -lt $until)
            try {
                $got = Invoke-TaDaMooApi -Method GET -Path "/api/agent/sessions/$id/events?after=$($script:TdmState.Seq)" -Settings $Settings
            } catch {
                # a server that does not answer for a while must not end the turn: the agent goes on without us, so we go on asking (Ctrl+C stops it)
                if (-not $script:TdmState.ApiDown) { throw }
                if (-not $silent) {
                    Write-TaDaMooStep $(if ($Settings.lang -eq 'en') { 'the server does not answer: trying again (Ctrl+C stops the work)' } else { 'il server non risponde: riprovo (Ctrl+C ferma il lavoro)' })
                    $silent = $true
                }
                continue
            }
            if ($silent) { Write-TaDaMooStep $(if ($Settings.lang -eq 'en') { 'the server answers again' } else { 'il server risponde di nuovo' }); $silent = $false }
            foreach ($e in @($got.events)) {
                if ($e.seq -gt $script:TdmState.Seq) { $script:TdmState.Seq = [int]$e.seq }
                switch ($e.event) {
                    'terminal_command' { $command = [string]$e.command }
                    'agent' {
                        $d = $e.data
                        if ($d.type -eq 'tool_start') {
                            $argText = (($d.arguments | ConvertTo-Json -Compress -Depth 3) -replace '\s+', ' ')
                            if ($argText.Length -gt 80) { $argText = $argText.Substring(0, 80) + '...' }
                            Write-TaDaMooStep ("{0} {1}" -f $d.name, $argText) ([string]$d.name)
                        }
                        elseif ($d.type -eq 'assistant' -and $d.content) { $last = [string]$d.content; Write-TaDaMooResult $last $Settings }
                    }
                    'ask' { Send-TaDaMooAnswer $e $Settings }
                    'routed' { if ($ed) { Out-TaDaMooLine ("$([char]27)[90m  " + (Get-TaDaMooRouteWords $Settings.lang $e) + "$([char]27)[0m") } }
                    'dropped' { if ($ed) { Write-TaDaMooStep $(if ($Settings.lang -eq 'en') { '-> message dropped' } else { '-> messaggio scartato' }) } }
                    'retrying' { Write-TaDaMooStep ("waiting for the model (attempt {0}): {1}" -f $e.attempt, ([string]$e.error).Substring(0, [Math]::Min(120, ([string]$e.error).Length))) }
                    'error' { Write-TaDaMooStep "error: $($e.message)" }
                }
            }
            if ($got.state -in 'idle', 'closed', 'dormant', 'blocked') { break }
        }
        $finished = $true
    } finally {
        if ($ed) { Hide-TaDaMooEditor $ed; $script:TdmState.Editor = $null }
        if (-not $finished) { try { $null = Invoke-TaDaMooApi -Method POST -Path "/api/agent/sessions/$id/cancel" -Body @{} -Settings $Settings } catch { } }       # Ctrl+C stops the turn
    }
    if ($got.state -eq 'blocked') { Write-TaDaMooStep "the conversation is blocked: $($got.blocked)" }
    $command
}

function Invoke-TaDaMooLine {
    # one line that began with the prefix: one prefix starts a new conversation, two go on with the last one and bring the terminal's text since
    param([Parameter(Mandatory)][string]$Line)
    $s = Get-TaDaMooSettings; $p = $s.prefix
    $continue = $Line.StartsWith($p + $p)
    $body = $Line.Substring(($(if ($continue) { 2 * $p.Length } else { $p.Length }))).Trim()
    if (-not $body) { Write-TaDaMooStep "write what you want after $p ($p$p goes on with the last conversation)"; return }
    $oldEncoding = Use-TaDaMooUtf8
    try {
        $info = Get-TaDaMooTerminalInfo
        $isCommand = $body.StartsWith('/')
        if ($continue -and $script:TdmState.Session) {
            if (-not $isCommand) {
                $seen = Get-TaDaMooTranscriptSince
                if ($seen) { $body += "`n`n[the terminal since your last answer: what the person ran and what it printed]`n" + $seen }
            }
        } else {
            New-TaDaMooSession $s $info.cwd
        }
        if ($isCommand) {
            $send = Invoke-TaDaMooSlash $body $s                 # a command of the Chat: /effort, /mode, /status, /init ...; a first word that is no command is a question
            if ($null -ne $send) { $body = $send } else { $isCommand = $false }
            if ($isCommand -and -not $body) { Set-TaDaMooMark; return }
        }
        $command = Send-TaDaMooMessage $body $s
        Set-TaDaMooMark
        if ($command) { $script:TdmState.Pending = $command }
    } catch { Write-TaDaMooStep ([string]$_) }
    finally { Restore-TaDaMooEncoding $oldEncoding }
}

function Set-TaDaMooPending {
    # a command the agent wrote stays on the next prompt, waiting for Enter
    $cmd = $script:TdmState.Pending
    if (-not $cmd) { return }
    $script:TdmState.Pending = ''
    try { [Microsoft.PowerShell.PSConsoleReadLine]::Insert($cmd) } catch { Write-TaDaMooStep "for your prompt: $cmd" }
}
