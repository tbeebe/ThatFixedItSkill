# mcp-headers.ps1: the Windows version of mcp-headers.sh, a headersHelper for a ThatFixedIt server's MCP
# endpoint in Claude Code. Prints {"Authorization": "Bearer <key>"} from a key file, so the key never has to be
# stored in Claude Code's config. Needs only the PowerShell that comes with Windows.
# Point headersHelper at mcp-headers.cmd, which runs this file whatever the execution policy:
#
#   claude mcp add-json --scope user thatfixedit '{"type":"http","url":"https://<your server>/mcp",
#     "headersHelper":"C:/Users/<you>/.claude/skills/thatfixedit/mcp-headers.cmd"}'
#
# Which server's key: the MCP server's URL if Claude Code passes it ($env:CLAUDE_CODE_MCP_SERVER_URL),
# else $env:THATFIXEDIT_URL, else the server saved by submit.ps1/submit.sh (~/.config/thatfixedit/url).
# With none of those it sends no key at all.
# Key file: $env:THATFIXEDIT_TOKEN_FILE, else mcp-token-<host>, else token-<host> (both in ~/.config/thatfixedit).
# A key is only ever sent to the server it was saved for.

$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding $false
$cfgRoot = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path $HOME '.config' }
$dir = Join-Path $cfgRoot 'thatfixedit'

$url = $env:CLAUDE_CODE_MCP_SERVER_URL
if (-not $url) { $url = $env:THATFIXEDIT_URL }
$urlFile = Join-Path $dir 'url'
if (-not $url -and (Test-Path -LiteralPath $urlFile -PathType Leaf)) {
  $url = [IO.File]::ReadAllText($urlFile, $utf8) -replace '\s', ''
}
if (-not $url) {
  [Console]::Out.WriteLine('{}')
  [Console]::Error.WriteLine('thatfixedit mcp-headers.ps1: no server set, so no key was sent (run: submit.cmd --connect --url <server>)')
  exit 0
}

# Same host id as submit.ps1 / submit.sh: host[:port], lower case, unsafe characters as _.
if ($url -notmatch '://') { $url = "https://$url" }
$hostId = $url.Substring($url.IndexOf('://') + 3)
$slash = $hostId.IndexOf('/'); if ($slash -ge 0) { $hostId = $hostId.Substring(0, $slash) }
$hostId = $hostId.ToLowerInvariant() -replace '[^a-z0-9.-]', '_'

$files = @($env:THATFIXEDIT_TOKEN_FILE, (Join-Path $dir "mcp-token-$hostId"), (Join-Path $dir "token-$hostId"))
# Files saved before per-server keys existed were always for thatfixedit.info.
if ($hostId -eq 'thatfixedit.info') { $files += @((Join-Path $dir 'mcp-token'), (Join-Path $dir 'token')) }

foreach ($f in $files) {
  if ($f -and (Test-Path -LiteralPath $f -PathType Leaf)) {
    $key = [IO.File]::ReadAllText($f, $utf8) -replace '\s', ''
    # Keys are tfi_ plus hex, so they need no JSON escaping; refuse anything else.
    if ($key -cmatch '^[A-Za-z0-9_-]+$') {
      [Console]::Out.WriteLine('{"Authorization":"Bearer ' + $key + '"}')
      exit 0
    } elseif ($key) {
      [Console]::Error.WriteLine("thatfixedit mcp-headers.ps1: $f does not look like an API key")
    }
  }
}

# No key: send no auth header, so read-only tools still work on a public server.
[Console]::Out.WriteLine('{}')
[Console]::Error.WriteLine("thatfixedit mcp-headers.ps1: no key for $hostId in $dir (run: submit.cmd --connect --url <server>)")
exit 0
