$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$scriptPath = Join-Path $PSScriptRoot '..\statusline.ps1'

# Fake transcript: message A is split over two lines (counted once), a sidechain
# call is excluded, and message C has no trailing newline yet (counted only once
# the line is complete).
$transcriptPath = Join-Path ([System.IO.Path]::GetTempPath()) "statusline-smoke-$([guid]::NewGuid()).jsonl"
function New-TranscriptLine([string]$Id, [int]$In, [int]$Out, [int]$CacheWrite, [int]$CacheRead, [bool]$Sidechain = $false) {
    @{
        type = 'assistant'
        isSidechain = $Sidechain
        message = @{
            id = $Id
            usage = @{ input_tokens = $In; output_tokens = $Out; cache_creation_input_tokens = $CacheWrite; cache_read_input_tokens = $CacheRead }
        }
    } | ConvertTo-Json -Depth 5 -Compress
}
$transcriptLines = @(
    (New-TranscriptLine 'msg_A' 3 100 1000 0),
    (New-TranscriptLine 'msg_A' 3 100 1000 0),
    '{"type":"user","message":{"role":"user","content":"tool result"}}',
    (New-TranscriptLine 'msg_S' 50 9999 0 0 $true),
    (New-TranscriptLine 'msg_B' 2 1100 500 200000)
)
[System.IO.File]::WriteAllText($transcriptPath, ($transcriptLines -join "`n") + "`n" + (New-TranscriptLine 'msg_C' 1 800 0 100000))

$payload = @{
    transcript_path = $transcriptPath
    cwd = 'D:\TEST'
    session_name = 'Status line test'
    model = @{ id = 'claude-opus-5-5'; display_name = 'Opus' }
    workspace = @{
        current_dir = 'D:\TEST'
        repo = @{ host = 'github.com'; owner = 'example'; name = 'project' }
    }
    context_window = @{
        total_input_tokens = 155000
        total_output_tokens = 1200
        context_window_size = 200000
        used_percentage = 42.5
        current_usage = @{
            input_tokens = 4500
            output_tokens = 1200
            cache_creation_input_tokens = 500
            cache_read_input_tokens = 2000
        }
    }
    cost = @{
        total_cost_usd = 0.01234
        total_duration_ms = 3240000
        total_api_duration_ms = 62000
        total_lines_added = 12
        total_lines_removed = 3
    }
    rate_limits = @{
        five_hour = @{ used_percentage = 23.5; resets_at = [DateTimeOffset]::UtcNow.AddHours(4).AddSeconds(30).ToUnixTimeSeconds() }
        seven_day = @{ used_percentage = 82; resets_at = [DateTimeOffset]::UtcNow.AddDays(3).ToUnixTimeSeconds() }
    }
    effort = @{ level = 'high' }
    fast_mode = $true
} | ConvertTo-Json -Depth 8 -Compress

$output = $payload | & pwsh -NoLogo -NoProfile -File $scriptPath
if ($LASTEXITCODE -ne 0) { throw "Status line exited with code $LASTEXITCODE" }
$plain = [regex]::Replace(($output -join "`n"), "$([char]27)\[[0-9;]*m", '')
if ($plain -notmatch '^Opus high fast \S') { throw "Model and context bar should be adjacent: $plain" }

foreach ($expected in @(
    'Opus',
    '42%',
    'prompt i 4.5K',
    'session i 5 o 1.2K cache w 1.5K cache r 200K',
    'API 1m session 54m',
    'D:\TEST',
    'Status line test',
    '+12',
    '-3',
    'example/project',
    '5h ',
    '24%',
    '7d',
    '82%',
    'cost $0.0123',
    "$([char]0x21BB) 4h1m",
    "$([char]0x21BB) 3d0h",
    'pace',
    '11m ahead',
    '1d17h ahead',
    'Opus high fast',
    'fast'
)) {
    if (-not $plain.Contains($expected)) { throw "Expected output to contain '$expected'. Output: $plain" }
}

# Completing message C's line must add it on the next (incremental) refresh.
[System.IO.File]::AppendAllText($transcriptPath, "`n")
$output = $payload | & pwsh -NoLogo -NoProfile -File $scriptPath
$plain = [regex]::Replace(($output -join "`n"), "$([char]27)\[[0-9;]*m", '')
Remove-Item -LiteralPath $transcriptPath -Force
if (-not $plain.Contains('session i 6 o 2K cache w 1.5K cache r 300K')) {
    throw "Incremental session totals were not updated: $plain"
}

$minimal = '{"model":{"id":"claude-sonnet-4-5"},"context_window":{"context_window_size":200000,"used_percentage":0}}' |
    & pwsh -NoLogo -NoProfile -File $scriptPath
if ($LASTEXITCODE -ne 0) { throw "Minimal payload exited with code $LASTEXITCODE" }
$minimalPlain = [regex]::Replace(($minimal -join "`n"), "$([char]27)\[[0-9;]*m", '')
if (-not $minimalPlain.Contains('claude-sonnet-4-5') -or -not $minimalPlain.Contains('0%')) {
    throw "Minimal payload was not rendered correctly: $minimalPlain"
}

$invalid = 'not-json' | & pwsh -NoLogo -NoProfile -File $scriptPath
if ($LASTEXITCODE -ne 0) { throw "Invalid payload exited with code $LASTEXITCODE" }

Write-Output 'Claude Code status line smoke checks passed.'
