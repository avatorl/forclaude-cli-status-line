# Claude Code Status Line

Version **1.0.0** is a dependency-free PowerShell 7+ status line for Claude Code on Windows. It renders Claude Code's status JSON as up to five ANSI-colored lines with model, context usage, token counts, session cost and duration, workspace, Git state, and available rate limits.

## Display

```text
Opus high fast [context usage bar] 43% 200K | prompt i 4.5K o 1.2K ... | API 1m session 54m
D:\work\my-project | Refactor status output | +12 -3
owner/repo | ● synced | main
5h ▉▉▉▉▉▉▉▉▉▉ 24% ↻ 4h1m pace ▉◆▉▉▉▉▉▉▉▉ 11m ahead | 7d ▉▉▉▉▉▉▉▉▉▉ 82% ↻ 3d0h pace ▉▉▉▉▉▉▉▉▉▉▉▉◆▉▉▉▉▉▉▉▉ 1d17h ahead | cost $0.0123 | v2.1.350
```

Segments disappear when their source data is not present. Rate-limit values appear only when Claude Code provides them for the current account or gateway. The script makes no network requests; Git information is read locally.

## Install

Requirements: Windows, PowerShell 7+, Claude Code, and a terminal that supports ANSI colors and Unicode.

1. Keep `statusline.ps1` and `statusline.cmd` together in a stable directory.
2. Add the command to `~/.claude/settings.json` (or the applicable project settings):

   ```json
   {
     "statusLine": {
       "type": "command",
       "command": "pwsh -NoProfile -File \"D:\\GITHUB\\claude-status-line\\statusline.ps1\"",
       "padding": 2
     }
   }
   ```

   Alternatively, point `command` to the absolute path of `statusline.cmd`.
3. Restart Claude Code or wait for the settings change to take effect.

The script reads Claude Code's JSON payload from stdin and writes the status lines to stdout. It does not need `jq`, `gh`, or third-party PowerShell modules.

## Customize

Edit the layout arrays at the top of `statusline.ps1`. Remove, reorder, or move segment names between lines:

```powershell
$Line2Layout = @('path', 'added_dirs', 'session_name', 'lines_changed')
$Line3Layout = @('repo_name', 'git_sync', 'git_detail')
$Line1Layout = @('model', 'mode', 'context_bar', 'last_call_tokens', 'tokens', 'duration')
$Line4Layout = @('rate_limits', 'cost', 'version')
```

Other settings at the top of `statusline.ps1`:

| Setting | Default | Purpose |
| --- | --- | --- |
| `$DurationFallbackMode` | `'show-available'` | `'require-both'` hides the Time segment unless both API and session durations exist |
| `$DebugLog` | `$false` | `$true` appends the raw stdin JSON to `statusline.stdin.log` next to the script |
| `$GitFetchRefreshSeconds` | `300` | Starts a hidden `git fetch` in the background at most this often, so ahead/behind stays current. `0` disables it. |
| `$GitFetchLockTimeoutSeconds` | `600` | Age after which a stuck fetch lock is ignored |
| `$SegmentFallbackMaxLength` | `50` | Max length for session, repo, path and branch text when the terminal width cannot be read |

Session names, repo names, paths and git branch names are shortened to 40% of the terminal width (minimum 20) with an ellipsis.

Available segments:

| Segment | Displays |
| --- | --- |
| `model` | Model display name, falling back to its ID |
| `context_bar` | Ten-cell bar, used percentage, context window size, and a yellow `200K+` marker once the session passes 200K tokens |
| `last_call_tokens` | Latest input, output, cache-creation, and cache-read token counts |
| `tokens` | Cumulative session input, output, cache-write and cache-read tokens, summed from the session transcript (`transcript_path`). Claude Code's `total_input_tokens`/`total_output_tokens` only hold the last call's values, so they are not used. The transcript is read incrementally, with the offset and running totals kept in `%LOCALAPPDATA%\claude-status-line\session-tokens`; the first refresh of a long session takes a few seconds. Subagent calls are not counted. |
| `duration` | API wait time and total session duration |
| `path` | Current workspace directory |
| `session_name` | Custom or generated session title, when available |
| `lines_changed` | Session lines added and removed |
| `repo_name` | Repository owner/name from Claude Code's payload, or GitHub origin |
| `git_sync` | Local upstream sync and working-tree state |
| `git_detail` | Branch and staged, unstaged, untracked, or conflicted file counts |
| `cost` | Estimated session cost in USD |
| `version` | Claude Code version, dim (for example `v2.1.345`) |
| `added_dirs` | Count of directories added with `/add-dir` (`+2 dirs`), hidden when none |
| `rate_limits` | Five-hour, seven-day, and spend-limit usage as 10-cell bars (green, yellow from 75%, red from 90%) with percentages and a reset countdown (`↻ 4h23m`). The 5h and 7d windows also get a pace calendar modeled on the Copilot status line: time slots (5h: 10 x 30 min, 7d: 21 x 8 hours) (light grey past, `◆` now, dark grey future), green slots behind `◆` when usage trails an even pace, red slots after `◆` when it runs ahead, and the gap as time (`21m behind`, `1d17h ahead`, `on pace`, or `limit reached`). |
| `mode` | Reasoning effort, fast mode, extended thinking, non-default output style, agent name, and/or Vim mode when available |

`$ShowSectionLabels` (default `$false`) shows or hides the `Tokens:`, `Time:` and `Usage:` labels.

## Data and behavior

Claude Code sends a JSON status payload to standard input. This version reads `model`, `workspace`, `cwd`, `session_name`, `transcript_path`, `context_window`, `cost`, `rate_limits`, `effort`, `fast_mode`, `thinking`, `output_style`, `exceeds_200k_tokens`, `version`, `agent`, and `vim`. Optional or null fields are omitted from the output. Token and percentage formatting uses invariant numeric parsing; terminal control characters in displayed text are removed.

Git segments use local `git status --porcelain=v2 --branch` data. The script does not fetch, change files, or query Claude or GitHub services. ANSI colors mark model, context pressure, token counts, costs, and Git state.

Claude Code supports multiple status-line output rows, ANSI colors, and a `padding` setting. See the [official status-line documentation](https://code.claude.com/docs/en/statusline) for the current payload schema and settings behavior.

## Test

Run the focused smoke checks with:

```powershell
pwsh -NoProfile -File .\tests\statusline-smoke.ps1
```

## License

MIT
