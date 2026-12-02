# headersHelper for the thatfixedit.info MCP server in Claude Code on Windows (the counterpart of mcp-headers.sh).
# Prints {"Authorization": "Bearer <key>"} from a key file, so the key never has to be stored in
# Claude Code's config. Point headersHelper at mcp-headers.cmd, which runs this file.
#
# Key file: $env:THATFIXEDIT_TOKEN_FILE, else ~\.config\thatfixedit\mcp-token, else ~\.config\thatfixedit\token.
$ErrorActionPreference = 'Stop'

$root = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path $HOME '.config' }
$dir = Join-Path $root 'thatfixedit'
foreach ($f in @($env:THATFIXEDIT_TOKEN_FILE, (Join-Path $dir 'mcp-token'), (Join-Path $dir 'token'))) {
  if ($f -and (Test-Path -LiteralPath $f -PathType Leaf)) {
    $key = ([IO.File]::ReadAllText($f)) -replace '\s', ''
    # Keys are tfi_ plus hex, so they need no JSON escaping; refuse anything else.
    if ($key -match '^[A-Za-z0-9_-]+$') {
      [Console]::Out.WriteLine('{"Authorization":"Bearer ' + $key + '"}')
      exit 0
    } elseif ($key) {
      [Console]::Error.WriteLine("thatfixedit mcp-headers.ps1: $f does not look like an API key")
    }
  }
}

# No key: send no auth header, so read-only tools still work on a public site.
[Console]::Out.WriteLine('{}')
[Console]::Error.WriteLine("thatfixedit mcp-headers.ps1: no key file found in $dir")
