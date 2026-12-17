# Claude Code Status Line for Windows / PowerShell 7+
# Version: 1.0.0

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$Line1Layout = @('model', 'mode', 'context_bar', 'last_call_tokens', 'tokens', 'duration')
$Line2Layout = @('path', 'added_dirs', 'session_name', 'lines_changed')
$Line3Layout = @('repo_name', 'git_sync', 'git_detail')
$Line4Layout = @('rate_limits', 'cost', 'version')
$Line5Layout = @()
$ShowSectionLabels = $false

# Duration segment: 'show-available' shows whichever of API/session exists;
# 'require-both' hides the Time segment unless both values exist.
$DurationFallbackMode = 'show-available'

# $true appends the raw stdin JSON to statusline.stdin.log next to this script.
$DebugLog = $true

# Background `git fetch` for ahead/behind accuracy (0 disables it).
$GitFetchRefreshSeconds = 300
$GitFetchLockTimeoutSeconds = 600

# Long session names, repo names and paths are shortened to 40% of the terminal
# width (minimum 20). This is used when the width cannot be read.
$SegmentFallbackMaxLength = 50

$stdinLogPath = Join-Path $PSScriptRoot 'statusline.stdin.log'
$script:Ellipsis = [string][char]0x2026
$script:ResetIcon = [string][char]0x21BB
$script:NowMarker = [string][char]0x25C6
$script:PastSlot = "$([char]27)[38;5;248m"

$script:Utf8NoBom = [System.Text.UTF8Encoding]::new($false)
[Console]::InputEncoding = $script:Utf8NoBom
[Console]::OutputEncoding = $script:Utf8NoBom
$OutputEncoding = $script:Utf8NoBom

$script:Esc = [char]27
$script:Reset = "$($script:Esc)[0m"
$script:Dim = "$($script:Esc)[90m"
$script:Grey = "$($script:Esc)[38;5;250m"
$script:Green = "$($script:Esc)[32m"
$script:Yellow = "$($script:Esc)[33m"
$script:Red = "$($script:Esc)[31m"
$script:BrightRed = "$($script:Esc)[91m"
$script:BrightYellow = "$($script:Esc)[93m"
$script:Cyan = "$($script:Esc)[36m"
$script:Unused = "$($script:Esc)[38;5;236m"
$script:Separator = " $($script:Dim)|$($script:Reset) "

# Returns the terminal width, or $null when no console is attached.
function Get-WindowWidth {
    try {
        $width = [Console]::WindowWidth
        if ($width -gt 0) { return $width }
    } catch {}
    return $null
}

# Max visible length for shortenable text segments.
function Get-SegmentMaxLength {
    $width = Get-WindowWidth
    if ($null -eq $width) { return $script:SegmentFallbackMaxLength }
    return [math]::Max(20, [int][math]::Floor($width * 0.4))
}

# Shortens text to $max characters, ending with an ellipsis when cut.
function Limit-SegmentText([string]$Text, [int]$Max) {
    if ([string]::IsNullOrEmpty($Text) -or $Text.Length -le $Max) { return $Text }
    return $Text.Substring(0, [math]::Max(1, $Max - 1)) + $script:Ellipsis
}

# Appends timestamped raw stdin to statusline.stdin.log when debug logging is on.
function Write-StdinLog([string]$Raw) {
    if (-not $script:DebugLog -or [string]::IsNullOrWhiteSpace($Raw)) { return }
    try {
        $timestamp = (Get-Date).ToString("s")
        Add-Content -Path $script:stdinLogPath -Value @("===== $timestamp =====", $Raw, "") -Encoding utf8
    } catch {}
}

# Git fetch state lives outside the repo, keyed by a hash of the workspace path.
function Get-StatuslineStateRoot() {
    $basePath = $env:LOCALAPPDATA
    if ([string]::IsNullOrWhiteSpace($basePath)) {
        $basePath = [System.IO.Path]::GetTempPath().TrimEnd('\')
    }
    return Join-Path $basePath 'claude-status-line'
}

function Get-Sha256Hex([string]$Text) {
    if ([string]::IsNullOrEmpty($Text)) { return $null }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    $hashBytes = [System.Security.Cryptography.SHA256]::HashData($bytes)
    return ([System.BitConverter]::ToString($hashBytes)).Replace('-', '').ToLowerInvariant()
}

function Get-GitFetchMarkerBasePath([string]$WorkspacePath) {
    if ([string]::IsNullOrWhiteSpace($WorkspacePath)) { return $null }
    $cacheKey = Get-Sha256Hex $WorkspacePath.ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($cacheKey)) { return $null }
    return Join-Path (Join-Path (Get-StatuslineStateRoot) 'git-fetch') $cacheKey
}

function Get-FileAgeSeconds([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        $item = Get-Item -LiteralPath $Path -ErrorAction Stop
        return [double]([DateTimeOffset]::UtcNow - [DateTimeOffset]$item.LastWriteTimeUtc).TotalSeconds
    } catch {
        return $null
    }
}

# Starts `git fetch` in a hidden process when tracking refs are stale.
# Rendering never waits for it; the next refresh picks up the new refs.
function Start-GitFetchRefreshInBackground([string]$WorkspacePath) {
    if ($script:GitFetchRefreshSeconds -le 0) { return }
    $markerBasePath = Get-GitFetchMarkerBasePath $WorkspacePath
    if ([string]::IsNullOrWhiteSpace($markerBasePath)) { return }

    $markerDirectory = Split-Path -Parent $markerBasePath
    try {
        if (-not (Test-Path -LiteralPath $markerDirectory)) {
            New-Item -ItemType Directory -Path $markerDirectory -Force | Out-Null
        }
    } catch {
        return
    }

    $attemptPath = "$markerBasePath.attempt"
    $successPath = "$markerBasePath.success"
    $lockPath = "$markerBasePath.lock"

    $lockAgeSeconds = Get-FileAgeSeconds $lockPath
    if ($null -ne $lockAgeSeconds -and $lockAgeSeconds -lt $script:GitFetchLockTimeoutSeconds) { return }
    if ($null -ne $lockAgeSeconds) {
        try { Remove-Item -LiteralPath $lockPath -Force -ErrorAction Stop } catch {}
    }

    $attemptAgeSeconds = Get-FileAgeSeconds $attemptPath
    $successAgeSeconds = Get-FileAgeSeconds $successPath
    $attemptIsFresh = ($null -ne $attemptAgeSeconds -and $attemptAgeSeconds -lt $script:GitFetchRefreshSeconds)
    $successIsFresh = ($null -ne $successAgeSeconds -and $successAgeSeconds -lt $script:GitFetchRefreshSeconds)
    if ($attemptIsFresh -or $successIsFresh) { return }

    $timestamp = [DateTimeOffset]::UtcNow.ToString('o')
    try {
        Set-Content -Path $attemptPath -Value $timestamp -Encoding ascii
        Set-Content -Path $lockPath -Value $timestamp -Encoding ascii
    } catch {
        return
    }

    $escapedWorkspacePath = $WorkspacePath.Replace('"', '""')
    $escapedSuccessPath = $successPath.Replace('"', '""')
    $escapedLockPath = $lockPath.Replace('"', '""')
    $cmdCommand = "git -C ""$escapedWorkspacePath"" fetch --quiet --no-tags --prune 1>nul 2>nul && (copy /y nul ""$escapedSuccessPath"" >nul) & del /q ""$escapedLockPath"" >nul 2>nul"

    try {
        Start-Process -FilePath 'cmd.exe' -ArgumentList @('/d', '/c', $cmdCommand) -WindowStyle Hidden | Out-Null
    } catch {
        try { Remove-Item -LiteralPath $lockPath -Force -ErrorAction Stop } catch {}
    }
}

function Get-Field($Object, [string]$Path) {
    $current = $Object
    foreach ($part in $Path.Split('.')) {
        if ($null -eq $current) { return $null }
        if ($current -is [System.Collections.IDictionary]) {
            if (-not $current.Contains($part)) { return $null }
            $current = $current[$part]
            continue
        }
        $property = $current.PSObject.Properties[$part]
        if ($null -eq $property) { return $null }
        $current = $property.Value
    }
    return ,$current
}

function Get-Number($Value) {
    if ($null -eq $Value -or $Value -is [bool]) { return $null }
    $number = 0.0
    $parsed = [double]::TryParse(
        [string]$Value,
        [System.Globalization.NumberStyles]::Float,
        [System.Globalization.CultureInfo]::InvariantCulture,
        [ref]$number
    )
    if (-not $parsed -or [double]::IsNaN($number) -or [double]::IsInfinity($number)) { return $null }
    return $number
}

function Get-SafeText($Value) {
    if ($null -eq $Value) { return $null }
    $text = [string]$Value
    $text = [regex]::Replace($text, '[\x00-\x1F\x7F]', ' ')
    $text = [regex]::Replace($text, '\s+', ' ').Trim()
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    return $text
}

function Format-CompactNumber($Value) {
    $number = Get-Number $Value
    if ($null -eq $number) { return $null }
    if ($number -ge 1000000) {
        return ([math]::Round($number / 1000000, 1, [MidpointRounding]::AwayFromZero)).ToString('0.#', [cultureinfo]::InvariantCulture) + 'M'
    }
    if ($number -ge 1000) {
        return ([math]::Round($number / 1000, 1, [MidpointRounding]::AwayFromZero)).ToString('0.#', [cultureinfo]::InvariantCulture) + 'K'
    }
    return ([math]::Round($number, 0, [MidpointRounding]::AwayFromZero)).ToString('0', [cultureinfo]::InvariantCulture)
}

function Get-TokenColor($Value) {
    $number = Get-Number $Value
    if ($null -eq $number) { return $script:Reset }
    if ($number -ge 10000000) { return $script:Red }
    if ($number -ge 1000000) { return $script:BrightRed }
    if ($number -ge 100000) { return $script:Yellow }
    if ($number -ge 10000) { return $script:BrightYellow }
    return $script:Reset
}

function Format-TokenValue([string]$Label, $Value) {
    $formatted = Format-CompactNumber $Value
    if ($null -eq $formatted) { return $null }
    return "$($script:Dim)$Label$($script:Reset) $(Get-TokenColor $Value)$formatted$($script:Reset)"
}

function Get-PercentColor($Value) {
    $number = Get-Number $Value
    if ($null -eq $number) { return $script:Dim }
    if ($number -ge 90) { return $script:Red }
    if ($number -ge 75) { return $script:Yellow }
    return $script:Green
}

function Format-Percent($Value) {
    $number = Get-Number $Value
    if ($null -eq $number) { return $null }
    $number = [math]::Max(0, [math]::Min(100, $number))
    return ([math]::Round($number, 0, [MidpointRounding]::AwayFromZero)).ToString('0', [cultureinfo]::InvariantCulture) + '%'
}

function Get-Bar($Value, [int]$Width = 10, [string]$Color = '') {
    $number = Get-Number $Value
    if ($null -eq $number) { return $null }
    $number = [math]::Max(0, [math]::Min(100, $number))
    $filled = [int][math]::Round($number * $Width / 100, 0, [MidpointRounding]::AwayFromZero)
    $color = if ($Color) { $Color } else { Get-PercentColor $number }
    return "$color" + ('▉' * $filled) + "$($script:Reset)$($script:Unused)" + ('▉' * ($Width - $filled)) + "$($script:Reset)"
}

function Format-Duration($Milliseconds) {
    $number = Get-Number $Milliseconds
    if ($null -eq $number -or $number -lt 30000) { return $null }
    $minutes = [long][math]::Round($number / 60000, 0, [MidpointRounding]::AwayFromZero)
    $hours = [math]::Floor($minutes / 60)
    $remainingMinutes = $minutes % 60
    if ($hours -gt 0) { return "${hours}h ${remainingMinutes}m" }
    return "${minutes}m"
}

function Get-WorkspacePath($Payload) {
    $path = Get-Field $Payload 'workspace.current_dir'
    if ([string]::IsNullOrWhiteSpace([string]$path)) { $path = Get-Field $Payload 'cwd' }
    if ([string]::IsNullOrWhiteSpace([string]$path)) { $path = (Get-Location).Path }
    return Get-SafeText $path
}

function Get-ContextBar($Payload) {
    $percentage = Get-Field $Payload 'context_window.used_percentage'
    $displayPercentage = Format-Percent $percentage
    if ($null -eq $displayPercentage) { return $null }
    $color = Get-PercentColor $percentage
    $bar = Get-Bar $percentage
    $size = Format-CompactNumber (Get-Field $Payload 'context_window.context_window_size')
    if ($size) { $size = " $size" }
    $warning = ''
    if ((Get-Field $Payload 'exceeds_200k_tokens') -eq $true) { $warning = " $($script:Yellow)200K+$($script:Reset)" }
    return "$color$bar$($script:Reset) $displayPercentage$size$warning"
}

function Get-LastCallTokens($Payload) {
    $usage = Get-Field $Payload 'context_window.current_usage'
    if ($null -eq $usage) { return $null }
    $parts = [System.Collections.Generic.List[string]]::new()
    foreach ($field in @(
        @{ Name = 'i'; Key = 'input_tokens' },
        @{ Name = 'o'; Key = 'output_tokens' },
        @{ Name = 'cache w'; Key = 'cache_creation_input_tokens' },
        @{ Name = 'cache r'; Key = 'cache_read_input_tokens' }
    )) {
        $value = Get-Field $usage $field.Key
        if ((Get-Number $value) -gt 0) {
            $parts.Add((Format-TokenValue $field.Name $value))
        }
    }
    if ($parts.Count -eq 0) { return $null }
    return "prompt $($parts -join ' ')"
}

# Cumulative API token usage for the session, summed from the transcript JSONL.
# Claude Code's context_window.total_input_tokens / total_output_tokens hold the
# last call's prompt size and output, not session totals, so they are not used.
# The transcript is read incrementally: a state file remembers the byte offset and
# running totals, so each refresh only parses lines appended since the last one.
# One API response is written as several lines (one per content block) that share
# message.id and carry the same usage, so it is counted once. Subagent (sidechain)
# calls are excluded.
function Get-SessionTokenTotals($Payload) {
    $path = [string](Get-Field $Payload 'transcript_path')
    if ([string]::IsNullOrWhiteSpace($path)) { return $null }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }

    $stateDirectory = Join-Path (Get-StatuslineStateRoot) 'session-tokens'
    $statePath = Join-Path $stateDirectory ((Get-Sha256Hex $path.ToLowerInvariant()) + '.json')
    $length = (Get-Item -LiteralPath $path).Length

    $state = $null
    if (Test-Path -LiteralPath $statePath) {
        try { $state = Get-Content -Raw -LiteralPath $statePath | ConvertFrom-Json -AsHashtable } catch { $state = $null }
    }
    if ($null -eq $state -or $null -eq $state.Offset -or [long]$state.Offset -gt $length) {
        $state = @{ Offset = 0; RecentIds = @(); Input = 0; Output = 0; CacheWrite = 0; CacheRead = 0 }
    }
    if ([long]$state.Offset -ge $length) { return $state }

    $recentIds = [System.Collections.Generic.List[string]]::new()
    foreach ($id in @($state.RecentIds)) { if ($id) { $recentIds.Add([string]$id) } }

    $stream = [System.IO.FileStream]::new($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
        [void]$stream.Seek([long]$state.Offset, [System.IO.SeekOrigin]::Begin)
        $buffer = [byte[]]::new($length - [long]$state.Offset)
        $read = 0
        while ($read -lt $buffer.Length) {
            $n = $stream.Read($buffer, $read, $buffer.Length - $read)
            if ($n -le 0) { break }
            $read += $n
        }
    } finally {
        $stream.Dispose()
    }

    # Only complete lines: a line still being written is picked up next refresh.
    $lastNewline = [Array]::LastIndexOf($buffer, [byte]10, $read - 1)
    if ($read -le 0 -or $lastNewline -lt 0) { return $state }
    $text = [System.Text.Encoding]::UTF8.GetString($buffer, 0, $lastNewline + 1)

    foreach ($line in $text.Split("`n")) {
        if ($line.IndexOf('"usage"') -lt 0 -or $line.IndexOf('"assistant"') -lt 0) { continue }
        $entry = $null
        try { $entry = ConvertFrom-Json -InputObject $line -AsHashtable -ErrorAction Stop } catch { continue }
        if ($entry -isnot [System.Collections.IDictionary]) { continue }
        if ($entry['type'] -ne 'assistant' -or $entry['isSidechain'] -eq $true) { continue }
        $message = $entry['message']
        if ($message -isnot [System.Collections.IDictionary]) { continue }
        $usage = $message['usage']
        if ($usage -isnot [System.Collections.IDictionary]) { continue }

        $id = [string]$message['id']
        if ($id) {
            if ($recentIds.Contains($id)) { continue }
            $recentIds.Add($id)
            if ($recentIds.Count -gt 50) { $recentIds.RemoveAt(0) }
        }

        foreach ($pair in @(
            @('Input', 'input_tokens'),
            @('Output', 'output_tokens'),
            @('CacheWrite', 'cache_creation_input_tokens'),
            @('CacheRead', 'cache_read_input_tokens')
        )) {
            $value = Get-Number $usage[$pair[1]]
            if ($null -ne $value) { $state[$pair[0]] = [long]$state[$pair[0]] + [long]$value }
        }
    }

    $state.Offset = [long]$state.Offset + $lastNewline + 1
    $state.RecentIds = $recentIds.ToArray()
    try {
        if (-not (Test-Path -LiteralPath $stateDirectory)) {
            New-Item -ItemType Directory -Path $stateDirectory -Force | Out-Null
        }
        $state | ConvertTo-Json -Compress | Set-Content -LiteralPath $statePath -Encoding utf8
    } catch {}
    return $state
}

function Get-TokenSummary($Payload) {
    $totals = $null
    try { $totals = Get-SessionTokenTotals $Payload } catch { $totals = $null }
    if ($null -eq $totals) { return $null }
    $parts = [System.Collections.Generic.List[string]]::new()
    $parts.Add((Format-TokenValue 'i' $totals.Input))
    $parts.Add((Format-TokenValue 'o' $totals.Output))
    if ([long]$totals.CacheWrite -gt 0) { $parts.Add((Format-TokenValue 'cache w' $totals.CacheWrite)) }
    if ([long]$totals.CacheRead -gt 0) { $parts.Add((Format-TokenValue 'cache r' $totals.CacheRead)) }
    if (([long]$totals.Input + [long]$totals.Output + [long]$totals.CacheWrite + [long]$totals.CacheRead) -eq 0) { return $null }
    return "session $($parts -join ' ')"
}

function Get-DurationSegment($Payload) {
    $api = Format-Duration (Get-Field $Payload 'cost.total_api_duration_ms')
    $session = Format-Duration (Get-Field $Payload 'cost.total_duration_ms')
    if (-not $api -and -not $session) { return $null }
    if ($script:DurationFallbackMode -eq 'require-both' -and -not ($api -and $session)) { return $null }
    $parts = [System.Collections.Generic.List[string]]::new()
    if ($api) { $parts.Add("$($script:Dim)API$($script:Reset) $($script:Cyan)$api$($script:Reset)") }
    if ($session) { $parts.Add("$($script:Dim)session$($script:Reset) $session") }
    return $parts -join ' '
}

function Get-PlanName {
    try {
        $path = Join-Path $HOME '.claude/.credentials.json'
        if (-not (Test-Path -LiteralPath $path)) { return $null }
        $type = (Get-Content -LiteralPath $path -Raw | ConvertFrom-Json).claudeAiOauth.subscriptionType
        if (-not $type) { return $null }
        return (Get-Culture).TextInfo.ToTitleCase([string]$type)
    } catch { return $null }
}

function Get-CostSegment($Payload) {
    $cost = Get-Number (Get-Field $Payload 'cost.total_cost_usd')
    if ($null -eq $cost) { return $null }
    $amount = '$' + $cost.ToString('0.00', [cultureinfo]::InvariantCulture)
    return "$($script:Grey)cost$($script:Reset) $($script:Yellow)$amount$($script:Reset)"
}

# Seconds until a rate-limit window resets. Accepts Unix seconds or milliseconds,
# an ISO 8601 string, or a DateTime (ConvertFrom-Json turns ISO strings into one).
function Get-ResetSecondsLeft($ResetsAt) {
    if ($null -eq $ResetsAt) { return $null }
    $resetTime = $null
    if ($ResetsAt -is [datetime]) {
        $resetTime = [DateTimeOffset]$ResetsAt
    } elseif ($ResetsAt -is [DateTimeOffset]) {
        $resetTime = $ResetsAt
    } else {
        $number = Get-Number $ResetsAt
        if ($null -ne $number) {
            if ($number -gt 100000000000) { $number = $number / 1000 }
            $resetTime = [DateTimeOffset]::FromUnixTimeSeconds([long]$number)
        } else {
            $parsed = [DateTimeOffset]::MinValue
            $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal
            if ([DateTimeOffset]::TryParse([string]$ResetsAt, [cultureinfo]::InvariantCulture, $styles, [ref]$parsed)) {
                $resetTime = $parsed
            }
        }
    }
    if ($null -eq $resetTime) { return $null }
    return ($resetTime - [DateTimeOffset]::UtcNow).TotalSeconds
}

# 37m, 4h23m, 6d20h
function Format-Countdown([double]$Seconds) {
    if ($Seconds -le 0) { return $null }
    $minutes = [long][math]::Ceiling($Seconds / 60)
    $days = [long][math]::Floor($minutes / 1440)
    $hours = [long][math]::Floor(($minutes % 1440) / 60)
    $mins = $minutes % 60
    if ($days -gt 0) { return "${days}d${hours}h" }
    if ($hours -gt 0) { return "${hours}h${mins}m" }
    return "${mins}m"
}

# Pace calendar, modeled on the Copilot status line's monthly quota calendar.
# The window is drawn as $Width slots (5h: 10 x 30 min, 7d: 21 x 8 hours):
#   [light grey past ▉] [green behind-pace ▉] [◆ now] [red ahead-pace ▉] [dark grey future ▉]
# Behind pace (used% < elapsed time%) is good: green slots extend back into the past.
# Ahead of pace (used% > elapsed time%) is bad: red slots extend into the future.
# The gap is shown as time, e.g. "21m behind": how far usage trails or leads an
# even spend of the allowance over the window.
function Get-PaceMeter($UsedPercentage, [double]$SecondsLeft, [double]$WindowSeconds, [int]$Width = 10) {
    $used = Get-Number $UsedPercentage
    if ($null -eq $used -or $WindowSeconds -le 0) { return $null }

    $elapsedPct = [math]::Max(0.0, [math]::Min(100.0, ($WindowSeconds - $SecondsLeft) / $WindowSeconds * 100.0))
    $elapsedSlots = $elapsedPct / 100.0 * $Width
    $nowIndex = [int][math]::Min($Width - 1, [math]::Floor($elapsedSlots))
    $slotFrac = $elapsedSlots - $nowIndex
    $futureCount = $Width - $nowIndex - 1

    $char = [string][char]0x2589
    $past = $script:PastSlot
    $future = $script:Unused
    $rst = $script:Reset
    $label = "$($script:Grey)pace$rst "

    if ($used -ge 100) {
        $cal = "$past$($char * $nowIndex)$rst$($script:Red)$($script:NowMarker)$rst$future$($char * $futureCount)$rst"
        return "$label$cal $($script:Red)limit reached$rst"
    }

    $diff = $used - $elapsedPct                       # > 0 ahead (too fast), < 0 behind
    $deltaSlots = $Width * [math]::Abs($diff) / 100.0
    $deltaTime = Format-Countdown ($WindowSeconds * [math]::Abs($diff) / 100.0)

    if ([math]::Abs($diff) -lt 0.5 -or -not $deltaTime) {
        $cal = "$past$($char * $nowIndex)$($script:NowMarker)$rst$future$($char * $futureCount)$rst"
        return "$label$cal on pace"
    }

    if ($diff -gt 0) {
        $spillover = $deltaSlots - (1.0 - $slotFrac)
        $count = [int][math]::Round($spillover, [MidpointRounding]::AwayFromZero)
        $redSlots = if ($count -gt 0) { [math]::Min($count, $futureCount) } else { 0 }
        $cal = "$past$($char * $nowIndex)$rst$($script:Red)$($script:NowMarker)$($char * $redSlots)$rst$future$($char * ($futureCount - $redSlots))$rst"
        return "$label$cal $($script:Red)$deltaTime ahead$rst"
    }

    $spillover = $deltaSlots - $slotFrac
    $count = [int][math]::Round($spillover, [MidpointRounding]::AwayFromZero)
    $greenSlots = if ($count -gt 0) { [math]::Min($count, $nowIndex) } else { 0 }
    $cal = "$past$($char * ($nowIndex - $greenSlots))$rst$($script:Green)$($char * $greenSlots)$($script:NowMarker)$rst$future$($char * $futureCount)$rst"
    return "$label$cal $($script:Green)$deltaTime behind$rst"
}

function Get-RateLimitSegment($Payload) {
    $parts = [System.Collections.Generic.List[string]]::new()
    foreach ($window in @(
        @{ Path = 'rate_limits.five_hour'; Label = '5h'; Seconds = 18000; PaceSlots = 10 },     # 30 min per slot
        @{ Path = 'rate_limits.seven_day'; Label = '7d'; Seconds = 604800; PaceSlots = 21; ShowResetTime = $true },    # 8 hours per slot
        @{ Path = 'rate_limits.spend_limit'; Label = 'spend'; Seconds = 0; PaceSlots = 0 }
    )) {
        $limit = Get-Field $Payload $window.Path
        $percentage = Get-Field $limit 'used_percentage'
        $formatted = Format-Percent $percentage
        if ($null -eq $formatted) { continue }
        $color = Get-PercentColor $percentage
        $text = "$($script:Grey)$($window.Label)$($script:Reset) $(Get-Bar $percentage) $color$formatted$($script:Reset)"
        $secondsLeft = Get-ResetSecondsLeft (Get-Field $limit 'resets_at')
        if ($null -ne $secondsLeft -and $secondsLeft -gt 0) {
            $text += " $($script:Dim)$($script:ResetIcon) $(Format-Countdown $secondsLeft)$($script:Reset)"
            if ($window.ShowResetTime) {
                $resetLocal = [DateTimeOffset]::UtcNow.AddSeconds($secondsLeft).ToLocalTime()
                $text += " $($script:Dim)$($resetLocal.ToString('yyyy-MM-dd HH:mm', [cultureinfo]::InvariantCulture))$($script:Reset)"
            }
            if ($window.Seconds -gt 0 -and $secondsLeft -le $window.Seconds) {
                $pace = Get-PaceMeter $percentage $secondsLeft $window.Seconds $window.PaceSlots
                if ($pace) { $text += " $pace" }
            }
        }
        $parts.Add($text)
    }
    if ($parts.Count -eq 0) { return $null }
    $joined = $parts -join $script:Separator
    if ($script:ShowSectionLabels) { return "$($script:Grey)Usage:$($script:Reset) $joined" }
    return $joined
}

function Get-ModeSegment($Payload) {
    $parts = [System.Collections.Generic.List[string]]::new()
    $effort = Get-SafeText (Get-Field $Payload 'effort.level')
    $agent = Get-SafeText (Get-Field $Payload 'agent.name')
    $vim = Get-SafeText (Get-Field $Payload 'vim.mode')
    if ($effort) { $parts.Add($effort) }
    if ((Get-Field $Payload 'fast_mode') -eq $true) { $parts.Add('fast') }
    if ((Get-Field $Payload 'thinking.enabled') -eq $true) { $parts.Add('thinking') }
    $style = Get-SafeText (Get-Field $Payload 'output_style.name')
    if ($style -and $style -ne 'default') { $parts.Add("style $style") }
    if ($agent) { $parts.Add("agent $agent") }
    if ($vim) { $parts.Add("vim $vim") }
    if ($parts.Count -eq 0) { return $null }
    return "$($script:Dim)$($parts -join ' ')$($script:Reset)"
}

function Get-LinesChanged($Payload) {
    $added = Get-Number (Get-Field $Payload 'cost.total_lines_added')
    $removed = Get-Number (Get-Field $Payload 'cost.total_lines_removed')
    if ($null -eq $added -and $null -eq $removed) { return $null }
    if ($null -eq $added) { $added = 0 }
    if ($null -eq $removed) { $removed = 0 }
    return "$($script:Green)+$([long]$added)$($script:Reset) $($script:BrightRed)-$([long]$removed)$($script:Reset)"
}

function Get-RepoName($Payload, [string]$WorkspacePath) {
    $owner = Get-SafeText (Get-Field $Payload 'workspace.repo.owner')
    $name = Get-SafeText (Get-Field $Payload 'workspace.repo.name')
    if ($owner -and $name) { return "$owner/$name" }
    if (-not $WorkspacePath -or -not (Get-Command git -ErrorAction SilentlyContinue)) { return $null }
    $remote = $null
    try { $remote = (& git -C $WorkspacePath remote get-url origin 2>$null | Select-Object -First 1) } catch { return $null }
    if ($LASTEXITCODE -ne 0 -or -not $remote) { return $null }
    $remote = [string]$remote
    if ($remote -match '^(?:https?://|ssh://)?(?:[^@/]+@)?(?<host>[^/:]+)[:/](?<path>.+?)(?:\.git)?$') {
        $repoPath = $Matches.path.Trim('/')
        if ($Matches.host -match '^(?i:github\.com)$' -and $repoPath -match '^(?<owner>.+)/(?<name>[^/]+)$') {
            return (Get-SafeText "$($Matches.owner)/$($Matches.name)")
        }
    }
    return $null
}

function Get-GitSnapshot([string]$WorkspacePath) {
    if (-not $WorkspacePath -or -not (Get-Command git -ErrorAction SilentlyContinue)) { return $null }
    $lines = @()
    try { $lines = @(& git -C $WorkspacePath status --porcelain=v2 --branch 2>$null) } catch { return $null }
    if ($LASTEXITCODE -ne 0) { return $null }

    $snapshot = [ordered]@{
        Branch = $null
        Upstream = $null
        Ahead = 0
        Behind = 0
        Staged = 0
        Unstaged = 0
        Untracked = 0
        Conflicts = 0
    }
    foreach ($line in $lines) {
        if ($line -match '^# branch\.head (.+)$') {
            if ($Matches[1] -ne '(detached)') { $snapshot.Branch = Get-SafeText $Matches[1] }
            continue
        }
        if ($line -match '^# branch\.upstream (.+)$') { $snapshot.Upstream = Get-SafeText $Matches[1]; continue }
        if ($line -match '^# branch\.ab \+(\d+) -(\d+)$') {
            $snapshot.Ahead = [int]$Matches[1]
            $snapshot.Behind = [int]$Matches[2]
            continue
        }
        if ($line -match '^\? ') { $snapshot.Untracked++; continue }
        if ($line -match '^(?:1|2|u) \S+ (?<xy>\S+)') {
            $xy = $Matches.xy
            if ($xy -match 'U|AA|DD') { $snapshot.Conflicts++ }
            else {
                if ($xy[0] -ne '.') { $snapshot.Staged++ }
                if ($xy[1] -ne '.') { $snapshot.Unstaged++ }
            }
        }
    }
    return [pscustomobject]$snapshot
}

function Get-GitSync($Snapshot) {
    if ($null -eq $Snapshot) { return $null }
    $dirty = ($Snapshot.Staged + $Snapshot.Unstaged + $Snapshot.Untracked + $Snapshot.Conflicts) -gt 0
    if (-not $Snapshot.Upstream) {
        $state = 'no upstream'
    } elseif ($Snapshot.Ahead -gt 0 -and $Snapshot.Behind -gt 0) {
        $state = "diverged $($Snapshot.Ahead)/$($Snapshot.Behind)"
    } elseif ($Snapshot.Ahead -gt 0) {
        $state = "ahead $($Snapshot.Ahead)"
    } elseif ($Snapshot.Behind -gt 0) {
        $state = "behind $($Snapshot.Behind)"
    } elseif ($dirty) {
        $state = 'synced dirty'
    } else {
        $state = 'synced'
    }
    $indicator = if ($state -eq 'synced') { "$($script:Green)●$($script:Reset)" } else { "$($script:Dim)○$($script:Reset)" }
    return "$indicator $state"
}

function Get-GitDetail($Snapshot) {
    if ($null -eq $Snapshot) { return $null }
    $parts = [System.Collections.Generic.List[string]]::new()
    if ($Snapshot.Branch) { $parts.Add((Limit-SegmentText $Snapshot.Branch (Get-SegmentMaxLength))) }
    if ($Snapshot.Conflicts -gt 0) { $parts.Add("!$($Snapshot.Conflicts) conflicts") }
    if ($Snapshot.Staged -gt 0) { $parts.Add("+$($Snapshot.Staged) staged") }
    if ($Snapshot.Unstaged -gt 0) { $parts.Add("~$($Snapshot.Unstaged) unstaged") }
    if ($Snapshot.Untracked -gt 0) { $parts.Add("?$($Snapshot.Untracked) untracked") }
    if ($parts.Count -eq 0) { return $null }
    return $parts -join ' '
}

function Resolve-Segment([string]$Name, $Payload, $GitSnapshot, [string]$WorkspacePath) {
    switch ($Name) {
        'model' {
            $model = Get-SafeText (Get-Field $Payload 'model.display_name')
            if (-not $model) { $model = Get-SafeText (Get-Field $Payload 'model.id') }
            if ($model) {
                $plan = Get-PlanName
                $prefix = ''
                if ($plan) { $prefix = "$($script:Esc)[97m$plan$($script:Reset) " }
                return "$prefix$($script:Cyan)$model$($script:Reset)"
            }
        }
        'context_bar' { return Get-ContextBar $Payload }
        'last_call_tokens' { return Get-LastCallTokens $Payload }
        'tokens' { return Get-TokenSummary $Payload }
        'duration' { return Get-DurationSegment $Payload }
        'path' { return "$($script:Grey)$(Limit-SegmentText $WorkspacePath (Get-SegmentMaxLength))$($script:Reset)" }
        'session_name' {
            $sessionName = Get-SafeText (Get-Field $Payload 'session_name')
            if ($sessionName) { return "$($script:Dim)$(Limit-SegmentText $sessionName (Get-SegmentMaxLength))$($script:Reset)" }
        }
        'lines_changed' { return Get-LinesChanged $Payload }
        'repo_name' {
            $repo = Get-RepoName $Payload $WorkspacePath
            if ($repo) { return Limit-SegmentText $repo (Get-SegmentMaxLength) }
        }
        'git_sync' { return Get-GitSync $GitSnapshot }
        'git_detail' { return Get-GitDetail $GitSnapshot }
        'cost' { return Get-CostSegment $Payload }
        'rate_limits' { return Get-RateLimitSegment $Payload }
        'mode' { return Get-ModeSegment $Payload }
        'version' {
            $version = Get-SafeText (Get-Field $Payload 'version')
            if ($version) { return "$($script:Dim)v$version$($script:Reset)" }
        }
        'added_dirs' {
            $rawDirs = Get-Field $Payload 'workspace.added_dirs'
            $dirs = @(foreach ($dir in @($rawDirs)) { if (-not [string]::IsNullOrWhiteSpace([string]$dir)) { $dir } })
            if ($dirs.Count -gt 0) {
                $noun = if ($dirs.Count -eq 1) { 'dir' } else { 'dirs' }
                return "$($script:Dim)+$($dirs.Count) $noun$($script:Reset)"
            }
        }
    }
    return $null
}

function Join-StatusSegments([string[]]$Segments, [string[]]$Names) {
    $result = [System.Text.StringBuilder]::new()
    for ($index = 0; $index -lt $Segments.Count; $index++) {
        if ($index -gt 0) {
            $separator = $script:Separator
            if (($Names[$index - 1] -eq 'model' -and $Names[$index] -in @('mode', 'context_bar')) -or ($Names[$index - 1] -eq 'mode' -and $Names[$index] -eq 'context_bar')) {
                $separator = ' '
            }
            [void]$result.Append($separator)
        }
        [void]$result.Append($Segments[$index])
    }
    return $result.ToString()
}

function Build-StatusLine([object[]]$Layout, $Payload, $GitSnapshot, [string]$WorkspacePath) {
    $segments = [System.Collections.Generic.List[string]]::new()
    $names = [System.Collections.Generic.List[string]]::new()
    $tokenLabelAdded = $false
    foreach ($name in $Layout) {
        $value = $null
        try { $value = Resolve-Segment $name $Payload $GitSnapshot $WorkspacePath } catch { $value = $null }
        if ([string]::IsNullOrWhiteSpace([string]$value)) { continue }
        if ($name -in @('last_call_tokens', 'tokens') -and -not $tokenLabelAdded) {
            if ($script:ShowSectionLabels) { $value = "$($script:Grey)Tokens:$($script:Reset) $value" }
            $tokenLabelAdded = $true
        } elseif ($name -eq 'duration' -and $script:ShowSectionLabels) {
            $value = "$($script:Grey)Time:$($script:Reset) $value"
        }
        $segments.Add([string]$value)
        $names.Add([string]$name)
    }
    return Join-StatusSegments $segments.ToArray() $names.ToArray()
}

$payload = $null
try {
    if ([Console]::IsInputRedirected) {
        $json = [Console]::In.ReadToEnd()
        Write-StdinLog $json
        if (-not [string]::IsNullOrWhiteSpace($json)) {
            $payload = ConvertFrom-Json -InputObject $json -AsHashtable -ErrorAction Stop
        }
    }
} catch {
    $payload = $null
}

$workspacePath = Get-WorkspacePath $payload
$layoutNames = @($Line1Layout + $Line2Layout + $Line3Layout + $Line4Layout + $Line5Layout)
$gitSnapshot = $null
if ($layoutNames | Where-Object { $_ -in @('repo_name', 'git_sync', 'git_detail') } | Select-Object -First 1) {
    try { $gitSnapshot = Get-GitSnapshot $workspacePath } catch { $gitSnapshot = $null }
    if ($gitSnapshot -and $gitSnapshot.Upstream) {
        try { Start-GitFetchRefreshInBackground $workspacePath } catch {}
    }
}

foreach ($layout in @($Line1Layout, $Line2Layout, $Line3Layout, $Line4Layout, $Line5Layout)) {
    $line = Build-StatusLine $layout $payload $gitSnapshot $workspacePath
    if (-not [string]::IsNullOrWhiteSpace($line)) { [Console]::Out.WriteLine($line) }
}
