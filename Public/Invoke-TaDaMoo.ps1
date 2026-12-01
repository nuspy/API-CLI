# Public/Invoke-TaDaMoo.ps1 - `tadamoo`: a TaDaMoo agent working in the current folder, like a coding agent in the terminal

function Invoke-TaDaMoo {
    <#
    .SYNOPSIS
        tadamoo "task"   does one task in the current folder and prints the result.
        tadamoo          opens a conversation with the agent in the current folder; an empty line or `exit` leaves it. A line that starts with a slash is a command of the Chat
                         (/effort, /mode, /status, /init, the skills...): `/` shows them with what each does, Up and Down scroll, Tab completes, Enter runs.
        tadamoo -Effort high "task"   starts the conversation with that thinking level (none low medium high xhigh max auto).
        tadamoo --continue   (also --continua) goes on with the conversation of this folder used last, and shows what was said in it; without it a new conversation is begun.
        Every conversation keeps its name (made by the server) and is listed in Agentic coding with the others of the folder; /resume lists those of the folder, /rename gives another name.
        A command the agent wants in your shell is left on the prompt, waiting for Enter.
    #>
    [CmdletBinding()]
    param([ValidateSet('', 'none', 'low', 'medium', 'high', 'xhigh', 'max', 'auto')][string]$Effort = '', [Alias('Continua')][switch]$Continue, [Parameter(Position = 0, ValueFromRemainingArguments)][string[]]$Task)
    if ($Task -and (@($Task) | Where-Object { $_ -in '--continue', '--continua' })) {      # the double hyphen is not a parameter of PowerShell: it comes as a word
        $Continue = [switch]$true
        $Task = @($Task | Where-Object { $_ -notin '--continue', '--continua' })
    }
    $s = Get-TaDaMooSettings
    if ($Effort) { $s['effort'] = $Effort }
    $cwd = (Get-Location -PSProvider FileSystem).ProviderPath
    $oldEncoding = Use-TaDaMooUtf8
    $last = $null
    if ($Continue) {
        try { $last = Find-TaDaMooLastSession $s $cwd } catch { Write-TaDaMooStep ([string]$_) }
        if (-not $last) { Write-TaDaMooStep $(if ($s.lang -eq 'en') { 'no earlier conversation in this folder: a new one' } else { 'nessuna conversazione precedente in questa cartella: ne comincio una nuova' }) }
    }
    if ($last) {
        try { Resume-TaDaMooSession ([string]$last.id) $s; if ($s.effort) { Set-TaDaMooEffort $s $s.effort } } catch { Write-TaDaMooStep ([string]$_); New-TaDaMooSession $s $cwd -Say }
    } else { New-TaDaMooSession $s $cwd -Say }
    $pending = ''
    $editor = $null
    $typed = -not [Console]::IsInputRedirected                  # a window a person types in: the line editor with the menu of the commands; else Read-Host
    try {
        if ($Task -and ($Task -join ' ').Trim()) {
            $text = ($Task -join ' ').Trim()
            if ($text.StartsWith('/')) {                          # `tadamoo "/status"` carries out a command of the Chat
                $send = Invoke-TaDaMooSlash $text $s
                $text = if ($null -ne $send) { $send } else { $text }
            }
            if ($text) { $pending = Send-TaDaMooMessage $text $s $(if ($typed) { New-TaDaMooEditor } else { $null }) }
        } else {
            if ($typed) { $editor = New-TaDaMooEditor }
            [Console]::Out.WriteLine("TaDaMoo in $cwd. Write what you want, or / for the commands; an empty line leaves.")
            while ($true) {
                $line = if ($typed) { Read-TaDaMooLine -Prompt 'tadamoo' -Settings $s -Editor $editor } else { Read-Host 'tadamoo' }
                if (-not $line -or $line.Trim() -in 'exit', 'quit') { break }
                $text = $line.Trim()
                Add-TaDaMooHistory $text
                if ($text.StartsWith('/')) {
                    try { $send = Invoke-TaDaMooSlash $text $s } catch { Write-TaDaMooStep ([string]$_); continue }
                    if ($null -ne $send) { $text = $send }
                    if (-not $text) { continue }
                }
                $got = Send-TaDaMooMessage $text $s $editor
                if ($got) { $pending = $got }
            }
        }
    } catch { Write-TaDaMooStep ([string]$_) }
    finally { Stop-TaDaMooSession $s; Restore-TaDaMooEncoding $oldEncoding }
    if ($pending) { $script:TdmState.Pending = $pending; Set-TaDaMooPending }
}

Set-Alias -Name tadamoo -Value Invoke-TaDaMoo
