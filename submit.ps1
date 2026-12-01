# Talk to the API of a ThatFixedIt server you choose (your own install, or the public thatfixedit.info) from
# Windows. Needs only Windows PowerShell 5.1, which is part of Windows 10 and 11 (no bash, curl or jq).
# Same commands and settings as submit.sh.
#
# Setup
#   submit.ps1 --connect --url <server> [name]   connect this machine to a server: prints a link and code to approve
#   submit.ps1 --connect-wait            wait for the approval, save the key and make that server the default
#   submit.ps1 --save-key --url <server> type or paste a key made on the server's Account page (hidden prompt)
#   submit.ps1 --site [url]              show which server is used (and whether there's a key for it), or switch
#   submit.ps1 --check                   show the account, its default status and unread messages
#
# Before writing (no key needed)
#   submit.ps1 --search "<words>" [n]    search published fixes for an existing answer
#   submit.ps1 --show <id>               one published fix: summary, worked count, comments
#
# Your fixes
#   submit.ps1 <draft.json>              POST a new fix (chat, script or article); response saved as <draft>.response.json
#   submit.ps1 --update <id> <draft>     change fix <id> to match the fields in <draft> (keeps its status)
#   submit.ps1 --list [n]                your n most recently changed fixes (default 10)
#   submit.ps1 --messages [n]            your n newest messages (admin decisions, comments; default 10)
#   submit.ps1 --mark-read <id>          mark messages up to and including <id> as read
#
# Other people's fixes
#   submit.ps1 --worked <id> [note]      say a published fix worked for you (note: where you tried it)
#   submit.ps1 --unworked <id>           take that back
#   submit.ps1 --comment <id> <file.md> [--ack-sensitive]   comment on a published fix
#
# Build a draft from files, byte for byte (instead of jq), then check it:
#   submit.ps1 --build <out.json> --title "..." --summary "..." --tags "a,b,c" --ai "Claude Opus 5.5"
#        --user question.md --assistant answer.md          (repeat the pair for more messages)
#        [--summary-file s.md] [--status draft|published] [--kind chat|script|article]
#        [--script-file load.sql [--script-filename load.sql] [--script-language sql]]
#        [--article-file article.md]
#
# New fixes are sent with an Idempotency-Key derived from the draft's contents, so
# re-running the same unchanged draft (e.g. after a timeout) can't create a duplicate.
#
# Which server: --url <server> on any command, else $env:THATFIXEDIT_URL, else the one saved by
# --connect-wait, --save-key or --site (~\.config\thatfixedit\url). There is no default: with none of those,
# every command that would contact a server stops first (--connect asks for the address if run in a terminal).
# Servers must be https://, except http://localhost, 127.0.0.1 and [::1]. Other plain-http
# servers need THATFIXEDIT_ALLOW_HTTP=1, because the key then crosses the network unencrypted.
#
# Each server has its own key file, ~\.config\thatfixedit\token-<host>, so a key is only ever sent to the
# server that issued it. $env:THATFIXEDIT_API_KEY or $env:THATFIXEDIT_TOKEN_FILE override that.
# The key is only ever sent in a request header from this process, and never printed.

# PowerShell 7 lacks the JSON parser used below; hand over to Windows PowerShell, which is always there.
if ($PSVersionTable.PSVersion.Major -ge 6) {
  & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath @args
  exit $LASTEXITCODE
}

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

# Unquoted lists (a,b,c) arrive as arrays and numbers as ints; turn every argument back into a string.
$argv = @($args | ForEach-Object { if ($_ -is [array]) { $_ -join ',' } else { "$_" } })
# Pull "--url <server>" out of the arguments, wherever it is.
$UrlArg = ''
$rest = New-Object System.Collections.Generic.List[string]
for ($i = 0; $i -lt $argv.Count; $i++) {
  if ($argv[$i] -ceq '--url') {
    if ($i + 1 -ge $argv.Count) { [Console]::Error.WriteLine('usage: --url <server, e.g. https://fixes.example.com>'); exit 2 }
    $UrlArg = $argv[$i + 1]; $i++
  } else { $rest.Add($argv[$i]) }
}
$argv = @($rest)
function Get-Arg([int]$i) { if ($argv.Count -gt $i) { return $argv[$i] } return '' }

function Write-Err([string]$m) { [Console]::Error.WriteLine($m) }
function Stop-Script([string]$m, [int]$code = 2) { Write-Err $m; exit $code }

# There is deliberately no default server: nothing is contacted until the user names one.
# Only keys saved by versions before per-server files are tied to this address (see Set-Site).
$LegacyUrl = 'https://thatfixedit.info'
$ConfRoot = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path $HOME '.config' }
$ConfDir = Join-Path $ConfRoot 'thatfixedit'
$UrlFile = Join-Path $ConfDir 'url'
$UserAgent = 'ThatFixedItSkill/1.4 (+https://github.com/tbeebe/ThatFixedItSkill)'
$Utf8 = New-Object Text.UTF8Encoding($false)
$Invariant = [Globalization.CultureInfo]::InvariantCulture

# Normalize-Url URL: drop trailing slashes and a trailing /api; refuse what isn't a plain server address.
function Normalize-Url([string]$u) {
  $orig = $u
  if ($u -notmatch '^[A-Za-z][A-Za-z0-9+.-]*://') { $u = "https://$u" }
  $k = $u.IndexOf('://')
  $u = $u.Substring(0, $k).ToLowerInvariant() + $u.Substring($k)
  $u = $u.TrimEnd('/')
  if ($u.EndsWith('/api')) { $u = $u.Substring(0, $u.Length - 4) }
  $u = $u.TrimEnd('/')
  $m = [regex]::Match($u, '^(https?)://([A-Za-z0-9.-]+|\[[0-9A-Fa-f:]+\])(:[0-9]{1,5})?(/[A-Za-z0-9._~/-]*)?$')
  if (-not $m.Success) { Stop-Script "error: '$orig' doesn't look like a server address (e.g. https://fixes.example.com)." }
  if ($m.Groups[1].Value -eq 'http') {
    $h = $m.Groups[2].Value.ToLowerInvariant()
    if (@('localhost', '127.0.0.1', '[::1]') -notcontains $h) {
      if ($env:THATFIXEDIT_ALLOW_HTTP -ne '1') {
        Write-Err "error: $u is plain http://, so the key would cross the network unencrypted."
        Stop-Script '       Use https:// (recommended), or set THATFIXEDIT_ALLOW_HTTP=1 if you accept that risk.'
      }
      Write-Err "warning: $u is plain http://; the key is sent unencrypted (THATFIXEDIT_ALLOW_HTTP=1)."
    }
  }
  return $u
}

# Get-HostId URL: the host (and port) as a file-name-safe string, e.g. fixes.example.com or localhost_8080.
function Get-HostId([string]$u) {
  $h = $u.Substring($u.IndexOf('://') + 3)
  $s = $h.IndexOf('/'); if ($s -ge 0) { $h = $h.Substring(0, $s) }
  return ($h.ToLowerInvariant() -replace '[^a-z0-9.-]', '_')
}

# Set-Site URL FROM: use URL as the server and pick its key file.
function Set-Site([string]$u, [string]$from) {
  $script:Base = $u; $script:SiteFrom = $from; $script:Api = "$u/api"
  if ($env:THATFIXEDIT_TOKEN_FILE) {
    $script:TokenFile = $env:THATFIXEDIT_TOKEN_FILE
  } else {
    $script:TokenFile = Join-Path $ConfDir ('token-' + (Get-HostId $u))
    # Keys saved before per-server files existed were always for thatfixedit.info.
    $legacy = Join-Path $ConfDir 'token'
    if ($u -eq $LegacyUrl -and -not (Test-Path -LiteralPath $script:TokenFile) -and (Test-Path -LiteralPath $legacy)) {
      $script:TokenFile = $legacy
    }
  }
}

# Assert-Site: stop unless a server has been named (by --url, THATFIXEDIT_URL or a saved setting).
function Assert-Site {
  if ($script:Base) { return }
  Write-Err 'error: no ThatFixedIt server is set, so nothing was contacted.'
  Write-Err '       Connect to your server first:  submit.cmd --connect --url https://<your server>'
  Write-Err '       (or pass --url <server> on this command, or set THATFIXEDIT_URL).'
  $legacy = Join-Path $ConfDir 'token'
  if (Test-Path -LiteralPath $legacy) {
    Write-Err "       $legacy is a key from an earlier version, issued by $LegacyUrl."
    Write-Err "       To keep using that server, run:  submit.cmd --site $LegacyUrl"
  }
  exit 2
}

$Base = ''; $SiteFrom = 'not set'; $Api = ''; $TokenFile = ''
if ($UrlArg) {
  Set-Site (Normalize-Url $UrlArg) '--url'
} elseif ($env:THATFIXEDIT_URL) {
  Set-Site (Normalize-Url $env:THATFIXEDIT_URL) 'THATFIXEDIT_URL'
} elseif ((Test-Path -LiteralPath $UrlFile -PathType Leaf) -and (([IO.File]::ReadAllText($UrlFile)) -replace '\s', '')) {
  Set-Site (Normalize-Url (([IO.File]::ReadAllText($UrlFile)) -replace '\s', '')) "saved in $UrlFile"
}
$PendingFile = if ($env:THATFIXEDIT_TOKEN_FILE) { "$($env:THATFIXEDIT_TOKEN_FILE).connect-pending.json" } else { Join-Path $ConfDir 'connect-pending.json' }

# Save-Site URL: make URL this machine's default server.
function Save-Site([string]$u) {
  if (-not (Test-Path -LiteralPath $ConfDir)) { [void](New-Item -ItemType Directory -Force -Path $ConfDir) }
  [IO.File]::WriteAllText($UrlFile, "$u`n", $Utf8)
}

# ---------------------------------------------------------------- files

# ~ and relative paths, resolved against PowerShell's current folder (not the process's).
function Resolve-UserPath([string]$p) {
  if ($p -eq '~') { $p = $HOME }
  elseif ($p.StartsWith('~/') -or $p.StartsWith('~\')) { $p = Join-Path $HOME $p.Substring(2) }
  return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($p)
}

function Remove-Bom([byte[]]$b) {
  if ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) {
    $out = New-Object byte[] ($b.Length - 3)
    [Array]::Copy($b, 3, $out, 0, $out.Length)
    return ,$out
  }
  return ,$b
}

# Text of a file as it is on disk: UTF-8 (with or without BOM) or UTF-16 with BOM; anything else is read as ANSI.
function Read-TextFile([string]$path) {
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Stop-Script "error: cannot read $path" }
  $b = [IO.File]::ReadAllBytes($path)
  if ($b.Length -ge 2 -and $b[0] -eq 0xFF -and $b[1] -eq 0xFE) { return [Text.Encoding]::Unicode.GetString($b, 2, $b.Length - 2) }
  if ($b.Length -ge 2 -and $b[0] -eq 0xFE -and $b[1] -eq 0xFF) { return [Text.Encoding]::BigEndianUnicode.GetString($b, 2, $b.Length - 2) }
  $b = Remove-Bom $b
  try { return (New-Object Text.UTF8Encoding($false, $true)).GetString($b) }
  catch {
    Write-Err "warning: $path is not UTF-8; reading it in the Windows ANSI code page."
    return [Text.Encoding]::Default.GetString($b)
  }
}

# Create the file readable by the current user only, then write to it (the umask 077 / chmod 600 of submit.sh).
function Write-PrivateFile([string]$path, [string]$text) {
  $dir = Split-Path -Parent $path
  if ($dir -and -not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Force -Path $dir) }
  if (-not (Test-Path -LiteralPath $path)) { [IO.File]::WriteAllBytes($path, (New-Object byte[] 0)) }
  try {
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl = New-Object Security.AccessControl.FileSecurity
    $acl.SetAccessRuleProtection($true, $false)
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($me, 'FullControl', 'Allow')))
    [IO.File]::SetAccessControl($path, $acl)
  } catch {
    Write-Err "warning: could not restrict access to ${path}: $($_.Exception.Message)"
  }
  [IO.File]::WriteAllText($path, $text, $Utf8)
}

# ---------------------------------------------------------------- JSON

Add-Type -AssemblyName System.Web.Extensions
$Json = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$Json.MaxJsonLength = [int]::MaxValue
$Json.RecursionLimit = 200

# Objects come back as dictionaries and lists as arrays. Returns $null (and sets $script:JsonOk) on bad JSON.
$script:JsonOk = $true
function ConvertFrom-JsonText([string]$text) {
  $script:JsonOk = $true
  if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
  try { return ,$Json.DeserializeObject($text) } catch { $script:JsonOk = $false; return $null }
}

function Add-JsonString([Text.StringBuilder]$sb, [string]$s) {
  $e = $s.Replace('\', '\\').Replace('"', '\"').Replace("`n", '\n').Replace("`r", '\r').Replace("`t", '\t')
  $e = [regex]::Replace($e, '[\x00-\x1f]', [Text.RegularExpressions.MatchEvaluator] { param($m) '\u' + ([int][char]$m.Value).ToString('x4') })
  [void]$sb.Append('"').Append($e).Append('"')
}

function Add-JsonValue([Text.StringBuilder]$sb, $v, [string]$indent) {
  if ($null -eq $v) { [void]$sb.Append('null'); return }
  if ($v -is [string] -or $v -is [char]) { Add-JsonString $sb ([string]$v); return }
  if ($v -is [bool]) { [void]$sb.Append($(if ($v) { 'true' } else { 'false' })); return }
  $inner = $indent + '  '
  if ($v -is [Collections.IDictionary]) {
    if ($v.Count -eq 0) { [void]$sb.Append('{}'); return }
    [void]$sb.Append("{`n")
    $first = $true
    foreach ($k in @($v.Keys)) {
      if (-not $first) { [void]$sb.Append(",`n") }
      $first = $false
      [void]$sb.Append($inner)
      Add-JsonString $sb ([string]$k)
      [void]$sb.Append(': ')
      Add-JsonValue $sb ($v[$k]) $inner
    }
    [void]$sb.Append("`n").Append($indent).Append('}')
    return
  }
  if ($v -is [Collections.IEnumerable]) {
    $first = $true
    foreach ($item in $v) {
      if ($first) { [void]$sb.Append("[`n") } else { [void]$sb.Append(",`n") }
      $first = $false
      [void]$sb.Append($inner)
      Add-JsonValue $sb $item $inner
    }
    if ($first) { [void]$sb.Append('[]') } else { [void]$sb.Append("`n").Append($indent).Append(']') }
    return
  }
  if ($v -is [double] -or $v -is [single]) { [void]$sb.Append($v.ToString('R', $Invariant)); return }
  if ($v -is [IFormattable]) { [void]$sb.Append($v.ToString($null, $Invariant)); return }
  Add-JsonString $sb ([string]$v)
}

function ConvertTo-JsonText($v) {
  $sb = New-Object Text.StringBuilder
  Add-JsonValue $sb $v ''
  return $sb.ToString()
}

# A field of a JSON object, or $null when it is missing or the value is not an object.
function Get-Field($obj, [string]$name) {
  if ($obj -is [Collections.IDictionary]) { return ,$obj[$name] }
  return $null
}
# A JSON list as an array ($null and non-lists give an empty one).
function Get-List($v) {
  if ($null -eq $v -or $v -is [string] -or $v -is [Collections.IDictionary] -or $v -isnot [Collections.IEnumerable]) { return ,@() }
  return ,@($v)
}
# How jq prints a value inside a string.
function Format-Value($v) {
  if ($null -eq $v) { return 'null' }
  if ($v -is [string]) { return $v }
  if ($v -is [bool]) { if ($v) { return 'true' } else { return 'false' } }
  if ($v -is [Collections.IDictionary] -or $v -is [Collections.IEnumerable]) { return ($Json.Serialize($v)) }
  if ($v -is [IFormattable]) { return $v.ToString($null, $Invariant) }
  return "$v"
}
function Get-Or($v, $default) { if ($null -eq $v -or ($v -is [bool] -and -not $v)) { return $default } return $v }
function Get-Text($v) { if ($v -is [string]) { return $v } return '' }
function Get-Head([string]$s, [int]$n) { if ($s.Length -gt $n) { return $s.Substring(0, $n) } return $s }
function Get-CodepointCount([string]$s) {
  if (-not $s) { return 0 }
  return $s.Length - [regex]::Matches($s, '[\uD800-\uDBFF][\uDC00-\uDFFF]').Count
}
function Get-LineCount([string]$s) {
  if (-not $s) { return 0 }
  $n = [regex]::Matches($s, "`n").Count
  if ($s.EndsWith("`n")) { return $n }
  return $n + 1
}
function Get-Utf8Size([string]$s) { if (-not $s) { return 0 } return $Utf8.GetByteCount($s) }

# ---------------------------------------------------------------- HTTP

[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Net.Http
$handler = New-Object System.Net.Http.HttpClientHandler
$handler.AllowAutoRedirect = $false
try { $handler.DefaultProxyCredentials = [Net.CredentialCache]::DefaultCredentials } catch {}
$client = New-Object System.Net.Http.HttpClient($handler)
$client.Timeout = [TimeSpan]::FromMinutes(5)

$script:Key = ''
function Read-Key {
  $k = if ($env:THATFIXEDIT_API_KEY) { $env:THATFIXEDIT_API_KEY } else { '' }
  if (-not $k -and (Test-Path -LiteralPath $TokenFile -PathType Leaf)) {
    $k = ([IO.File]::ReadAllText($TokenFile)) -replace '\s', ''
  }
  return $k
}
function Import-Key {
  $script:Key = Read-Key
  if (-not $script:Key) {
    Write-Err "error: no API key for $Base ($SiteFrom)."
    Write-Err "       Run: submit.cmd --connect --url <your server>   (or create a key at $Base/account"
    Write-Err "       and save it with: submit.cmd --save-key, or set `$env:THATFIXEDIT_API_KEY)."
    exit 2
  }
}

# Send a request. $Auth adds the key. Returns Code (HTTP status), Text and Bytes (the body) and Replayed.
function Invoke-Api([string]$Method, [string]$Path, [switch]$Auth, [byte[]]$Body, [string]$IdempotencyKey) {
  $req = New-Object System.Net.Http.HttpRequestMessage((New-Object System.Net.Http.HttpMethod($Method)), "$Api$Path")
  [void]$req.Headers.TryAddWithoutValidation('User-Agent', $UserAgent)
  [void]$req.Headers.TryAddWithoutValidation('Accept', 'application/json')
  if ($Auth) { [void]$req.Headers.TryAddWithoutValidation('Authorization', "Bearer $($script:Key)") }
  if ($IdempotencyKey) { [void]$req.Headers.TryAddWithoutValidation('Idempotency-Key', $IdempotencyKey) }
  if ($null -ne $Body) {
    $req.Content = [System.Net.Http.ByteArrayContent]::new($Body)
    [void]$req.Content.Headers.TryAddWithoutValidation('Content-Type', 'application/json')
  }
  try {
    $resp = $client.SendAsync($req).GetAwaiter().GetResult()
    $bytes = $resp.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
  } catch {
    $ex = $_.Exception
    while ($ex.InnerException) { $ex = $ex.InnerException }
    Stop-Script "error: could not reach ${Base}: $($ex.Message)" 1
  }
  $replayed = $false
  $values = $null
  if ($resp.Headers.TryGetValues('Idempotent-Replayed', [ref]$values)) {
    foreach ($v in $values) { if ("$v".Trim() -ieq 'true') { $replayed = $true } }
  }
  return [pscustomobject]@{ Code = [int]$resp.StatusCode; Bytes = $bytes; Text = $Utf8.GetString($bytes); Replayed = $replayed }
}

function Test-Ok($r) { return ($r.Code -ge 200 -and $r.Code -lt 300) }
function ConvertTo-Body($obj) { return ,$Utf8.GetBytes((ConvertTo-JsonText $obj)) }

# A public endpoint without the key; on a members-only site (401) retry with the key if there is one.
function Invoke-PublicGet([string]$Path) {
  $r = Invoke-Api GET $Path
  if ($r.Code -eq 401) {
    $script:Key = Read-Key
    if ($script:Key) { $r = Invoke-Api GET $Path -Auth }
  }
  return $r
}

function Show-Error($r) {
  $code = $r.Code
  $o = ConvertFrom-JsonText $r.Text
  $c = Get-Text (Get-Field $o 'code')
  Write-Err "error: HTTP $code"
  if ($o -is [Collections.IDictionary]) {
    $e = Get-Field $o 'error'
    if ($null -ne $e -and $e -isnot [bool]) { Write-Err (Format-Value $e) }
    foreach ($x in (Get-List (Get-Field $o 'errors'))) { Write-Err "  - $(Format-Value $x)" }
    $w = Get-List (Get-Field $o 'warnings')
    if ($w.Count -gt 0) { Write-Err 'warnings:'; foreach ($x in $w) { Write-Err "  - $(Format-Value $x)" } }
  } elseif ($r.Text) {
    Write-Err (Get-Head $r.Text 500)
  }
  switch -Regex ("$code") {
    '^401$' { Write-Err 'hint: the key is missing, invalid or was revoked. Run --connect, or create a new key on the Account page.' }
    '^403$' {
      if ($c -eq 'https_required') { Write-Err 'hint: the request went over plain HTTP. Revoke that key on the Account page and create a new one.' }
      else { Write-Err 'hint: if the body mentions error 1010, Cloudflare blocked the client signature, not the site.' }
    }
    '^404$' { Write-Err "hint: no such fix (or it isn't yours / isn't published)." }
    '^409$' {
      if ($c -eq 'request_in_progress') { Write-Err 'hint: the first attempt is still being processed; wait a moment and run the same command again.' }
      elseif ($c -eq 'too_many_keys') { Write-Err 'hint: the account already has 20 keys; revoke one on the Account page, then --connect again.' }
      else { Write-Err 'hint: the fix was changed (probably on the site) since it was read; re-read it and redo the change.' }
    }
    '^413$' { Write-Err 'hint: the request is over 3 MB; trim long output or files.' }
    '^422$' {
      if ($c -eq 'blocked_content') { Write-Err 'hint: the hate-speech filter refused it. Remove or redact the listed words; do not retry unchanged.' }
      elseif ($c -eq 'idempotency_key_reused') { Write-Err 'hint: the idempotency key was reused with a different body; this should not happen, report it.' }
    }
    '^429$' {
      if ($c -eq 'rate_limited') { Write-Err 'hint: public API rate limit (60/minute); wait a minute.' }
      else { Write-Err 'hint: too many failed key attempts from this IP; wait 15 minutes.' }
    }
    '^5' {
      Write-Err 'hint: re-running the same UNCHANGED draft is safe (same idempotency key, no duplicate).'
      Write-Err "      If you change the draft first, run --list to check it wasn't saved."
    }
  }
}

# Stop with the error unless the request succeeded; otherwise return the parsed body.
function Get-Result($r) {
  if (-not (Test-Ok $r)) { Show-Error $r; exit 1 }
  return ,(ConvertFrom-JsonText $r.Text)
}

# Print the result of a POST or PATCH.
function Show-Result($o) {
  if (Get-Field $o 'action') { "action:  $(Format-Value (Get-Field $o 'action'))" }
  "status:  $(Format-Value (Get-Field $o 'status'))"
  if (Get-Field $o 'kind') { "kind:    $(Format-Value (Get-Field $o 'kind'))" }
  "url:     $(Format-Value (Get-Field $o 'url'))"
  "edit:    $(Format-Value (Get-Field $o 'edit_url'))"
  if (Get-Field $o 'draft_reason') { "why draft: $(Format-Value (Get-Field $o 'draft_reason'))" }
  if (Get-Field $o 'held_for_review') { 'HELD FOR REVIEW: an admin must approve it; the answer arrives in --messages.' }
  $w = Get-List (Get-Field $o 'warnings')
  if ($w.Count -gt 0) { 'warnings:'; foreach ($x in $w) { "  - $(Format-Value $x)" } }
}

# ---------------------------------------------------------------- drafts

# The problems that would get a 422, found before anything is sent.
# "new" also checks that the fields the entry's kind needs are there; "patch" only checks what is present.
function Get-DraftProblems($d, [string]$mode) {
  $p = New-Object Collections.Generic.List[string]
  $scr = Get-Field $d 'script'
  $kind = Get-Field $d 'kind'
  if ($null -eq $kind) { $kind = if ($scr) { 'script' } elseif (Get-Field $d 'article') { 'article' } else { 'chat' } }
  if (@('chat', 'script', 'article') -cnotcontains $kind) { $p.Add('kind must be chat, script or article') }
  $title = Get-Text (Get-Field $d 'title')
  $summary = Get-Text (Get-Field $d 'summary')
  $article = Get-Text (Get-Field $d 'article')
  $code = Get-Text (Get-Field $scr 'code')
  $messages = Get-List (Get-Field $d 'messages')
  $roles = @($messages | ForEach-Object { Get-Text (Get-Field $_ 'role') })
  if ($mode -eq 'new') {
    if ($title.Length -eq 0) { $p.Add('title is missing') }
    if ($summary.Length -eq 0) { $p.Add('summary is missing') }
    if ($kind -eq 'chat') {
      if ($roles -cnotcontains 'user') { $p.Add('messages needs a user message') }
      if ($roles -cnotcontains 'assistant') { $p.Add('messages needs an assistant message') }
      if ($roles.Count -eq 0 -or $roles[0] -cne 'user') { $p.Add('the first message should be from the user') }
    } elseif ($kind -eq 'script') {
      if ($code.Length -eq 0) { $p.Add('script.code is missing') }
    } elseif ($kind -eq 'article') {
      if ($article.Length -eq 0) { $p.Add('article is missing') }
    }
  }
  if ((Get-CodepointCount $title) -gt 200) { $p.Add('title is over 200 characters') }
  if ((Get-Utf8Size $summary) -gt 60000) { $p.Add('summary is over 60,000 bytes') }
  $total = 0
  foreach ($m in $messages) { $total += Get-Utf8Size (Get-Text (Get-Field $m 'content')) }
  if ($total -gt 2000000) { $p.Add('messages add up to over 2,000,000 bytes') }
  if ((Get-Utf8Size $code) -gt 1000000) { $p.Add('script.code is over 1,000,000 bytes') }
  if ((Get-Utf8Size $article) -gt 1000000) { $p.Add('article is over 1,000,000 bytes') }
  if ((Get-CodepointCount (Get-Text (Get-Field $d 'ai_used'))) -gt 60) { $p.Add('ai_used is over 60 characters') }
  $tags = Get-List (Get-Field $d 'tags')
  if ($tags.Count -gt 10) { $p.Add('more than 10 tags') }
  foreach ($t in $tags) { if ($t -is [string] -and (Get-CodepointCount $t) -gt 50) { $p.Add("tag over 50 characters: $t") } }
  return ,$p
}

# Read and check a draft. Returns Bytes (what is sent: the file without a BOM) and Data (parsed).
function Read-Draft([string]$path, [string]$mode) {
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Stop-Script "error: cannot read $path" }
  $bytes = Remove-Bom ([IO.File]::ReadAllBytes($path))
  $d = ConvertFrom-JsonText ($Utf8.GetString($bytes))
  if (-not $script:JsonOk -or $d -isnot [Collections.IDictionary]) { Stop-Script "error: $path is not valid JSON" }
  $problems = Get-DraftProblems $d $mode
  if ($problems.Count -gt 0) {
    Write-Err 'error: draft is not ready:'
    foreach ($x in $problems) { Write-Err "  - $x" }
    exit 2
  }
  if ($bytes.Length -gt 3000000) { Stop-Script 'error: draft is over the 3 MB request limit; trim long output or files.' }
  return [pscustomobject]@{ Bytes = $bytes; Data = $d }
}

function Assert-Id([string]$value, [string]$what) {
  if ($value -notmatch '^[0-9]+$') { Stop-Script "error: $what must be a number" }
}
function Get-Count([int]$i, [int]$default) {
  $v = Get-Arg $i
  if (-not $v) { return $default }
  if ($v -notmatch '^[0-9]+$') { Stop-Script 'error: the count must be a number' }
  return [int]$v
}
function Get-ResponsePath([string]$draft, [string]$suffix) {
  $stem = if ($draft.ToLowerInvariant().EndsWith('.json')) { $draft.Substring(0, $draft.Length - 5) } else { $draft }
  return "$stem$suffix"
}
function Get-UnixTime { return [long][Math]::Floor(([DateTime]::UtcNow - [DateTime]'1970-01-01').TotalSeconds) }

# ---------------------------------------------------------------- commands

$command = Get-Arg 0
# Every command that contacts a server needs one to have been named first.
if ($command -cmatch '^--(search|show|check|list|messages|mark-read|worked|unworked|comment|update|save-key)$' -or
    ($command -and -not $command.StartsWith('-'))) { Assert-Site }

switch -Regex -CaseSensitive ($command) {

  '^--connect$' {
    if (-not $Base) {
      if (-not [Console]::IsInputRedirected) {
        $answer = (Read-Host 'Address of your ThatFixedIt server (e.g. https://fixes.example.com)').Trim()
        if (-not $answer) { Stop-Script 'No server given; nothing was contacted.' }
        Set-Site (Normalize-Url $answer) 'typed in'
      } else {
        Write-Err 'error: say which ThatFixedIt server to connect to; nothing was contacted.'
        Write-Err '       Run: submit.cmd --connect --url https://<your server> [name]'
        Write-Err ''
        Write-Err 'NOTE FOR AI ASSISTANTS (Claude Code and others) running this for a user:'
        Write-Err '  Do not choose a server address yourself. Ask the user which ThatFixedIt server to connect to, e.g.'
        Write-Err '  "What is the address of the ThatFixedIt server you want to connect to?", and wait for their answer.'
        Write-Err '  Do not suggest, assume or default to thatfixedit.info, or reuse an address from earlier in the conversation,'
        Write-Err '  unless the user types it in reply to that question. Then run this again with the address they gave.'
        exit 2
      }
    }
    "server: $Base ($SiteFrom)"
    $name = Get-Arg 1
    if (-not $name) { $name = "Claude Code skill ($(if ($env:COMPUTERNAME) { $env:COMPUTERNAME.ToLowerInvariant() } else { 'this machine' }))" }
    $r = Invoke-Api POST '/connect' -Body (ConvertTo-Body ([ordered]@{ client_name = $name }))
    if (Test-Ok $r) {
      $o = ConvertFrom-JsonText $r.Text
      if (-not (Get-Text (Get-Field $o 'device_code'))) { Stop-Script "error: $Base answered, but not like a ThatFixedIt server. Check the address." 1 }
    } else {
      $o = Get-Result $r
    }
    $pending = [ordered]@{
      device_code = Get-Field $o 'device_code'
      interval    = Get-Field $o 'interval'
      expires_at  = (Get-UnixTime) + [long](Get-Field $o 'expires_in')
      url         = $Base
      token_file  = $TokenFile
    }
    Write-PrivateFile $PendingFile (ConvertTo-JsonText $pending)
    Format-Value (Get-Field $o 'message')
    ''
    "Approve here: $(Format-Value (Get-Field $o 'verification_url_complete'))"
    "Code:         $(Format-Value (Get-Field $o 'user_code'))   (expires in $([Math]::Floor([double](Get-Field $o 'expires_in') / 60)) minutes)"
    ''
    'Then run: submit.ps1 --connect-wait'
    break
  }

  '^--connect-wait$' {
    if (-not (Test-Path -LiteralPath $PendingFile -PathType Leaf)) { Stop-Script 'error: nothing to wait for; run --connect first.' }
    $pending = ConvertFrom-JsonText (Read-TextFile $PendingFile)
    $device = Get-Text (Get-Field $pending 'device_code')
    $interval = [int](Get-Or (Get-Field $pending 'interval') 5)
    $expires = [long](Get-Field $pending 'expires_at')
    # Finish against the server --connect was started on, whatever is the default now.
    $pendingUrl = Get-Text (Get-Field $pending 'url')
    if (-not $pendingUrl) { Remove-Item -LiteralPath $PendingFile -Force; Stop-Script "error: the pending request doesn't say which server it was for. Run --connect again." }
    Set-Site $pendingUrl 'pending connect'
    $tf = Get-Text (Get-Field $pending 'token_file')
    if ($tf -and [IO.Path]::IsPathRooted($tf)) { $TokenFile = $tf }
    "waiting for approval on $Base ..."
    $request = ConvertTo-Body ([ordered]@{ device_code = $device })
    while ((Get-UnixTime) -lt $expires) {
      Start-Sleep -Seconds $interval
      $r = Invoke-Api POST '/connect/token' -Body $request
      $o = ConvertFrom-JsonText $r.Text
      if (Test-Ok $r) {
        $newKey = Get-Text (Get-Field $o 'api_key')
        if (-not $newKey) { Stop-Script 'error: the site approved the request but sent no key. Run --connect again.' 1 }
        $kept = $false
        if (Test-Path -LiteralPath $TokenFile -PathType Leaf) {
          Write-PrivateFile "$TokenFile.old" ([IO.File]::ReadAllText($TokenFile))
          $kept = $true
        }
        Write-PrivateFile $TokenFile "$newKey`n"
        Remove-Item -LiteralPath $PendingFile -Force
        Save-Site $Base
        "Connected to $Base as $(Format-Value (Get-Field $o 'display_name')) ($(Format-Value (Get-Field $o 'username'))). Key `"$(Format-Value (Get-Field $o 'key_name'))`" saved to $TokenFile."
        "API submissions are saved as: $(Format-Value (Get-Field $o 'default_status'))"
        "$Base is now this machine's default server (saved in $UrlFile)."
        if ($env:THATFIXEDIT_URL -and (Normalize-Url $env:THATFIXEDIT_URL) -ne $Base) {
          "note: THATFIXEDIT_URL is set to another server and takes precedence; unset it to use $Base."
        }
        if ($kept) { "The previous key was kept in $TokenFile.old; revoke it on the Account page if it's no longer used." }
        if ($env:THATFIXEDIT_API_KEY) { 'note: THATFIXEDIT_API_KEY is set and takes precedence over the saved key; unset it to use the new one.' }
        exit 0
      }
      switch (Get-Text (Get-Field $o 'code')) {
        'authorization_pending' { }
        'slow_down' { $interval += 5 }
        'access_denied' { Remove-Item -LiteralPath $PendingFile -Force; Stop-Script 'The request was denied on the site. Nothing was saved.' 1 }
        'expired_token' { Remove-Item -LiteralPath $PendingFile -Force; Stop-Script 'The code expired or was already used. Run --connect again.' 1 }
        default { Show-Error $r; exit 1 }
      }
    }
    Remove-Item -LiteralPath $PendingFile -Force
    Stop-Script 'The code expired before it was approved. Run --connect again.' 1
  }

  '^--save-key$' {
    try { $secure = Read-Host -AsSecureString 'API key (input is hidden)' }
    catch { Stop-Script 'error: --save-key needs a terminal to type into. Run it yourself in PowerShell or Command Prompt.' }
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { $typed = ([Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)) -replace '\s', '' }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    if ($typed -notmatch '^[A-Za-z0-9_-]+$') { Stop-Script 'error: that does not look like an API key. Nothing was saved.' }
    Write-PrivateFile $TokenFile "$typed`n"
    Save-Site $Base
    "Key for $Base saved to $TokenFile; $Base is now this machine's default server."
    'Check it with: submit.cmd --check'
    break
  }

  '^--site$' {
    $new = Get-Arg 1
    if ($new) {
      $u = Normalize-Url $new
      Save-Site $u
      Set-Site $u "saved in $UrlFile"
      if ($env:THATFIXEDIT_URL) { 'note: THATFIXEDIT_URL is set and takes precedence over the saved server.' }
    }
    if (-not $Base) {
      'server:   none set (nothing will be contacted until you choose one)'
      '          Run: submit.cmd --connect --url https://<your server>'
      exit 0
    }
    "server:   $Base"
    "from:     $SiteFrom"
    if ($env:THATFIXEDIT_API_KEY) { 'key:      from THATFIXEDIT_API_KEY' }
    elseif ($TokenFile -and (Test-Path -LiteralPath $TokenFile -PathType Leaf) -and (Get-Item -LiteralPath $TokenFile).Length -gt 0) { "key:      $TokenFile" }
    else { "key:      none yet. Run: submit.cmd --connect --url $Base" }
    break
  }

  '^--search$' {
    $q = Get-Arg 1
    if (-not $q) { Stop-Script 'usage: submit.ps1 --search "<words>" [n]' }
    $n = Get-Count 2 5
    $o = Get-Result (Invoke-PublicGet "/public/fixes?q=$([uri]::EscapeDataString($q))&limit=$n")
    "$(Format-Value (Get-Field $o 'total')) match(es)"
    foreach ($f in (Get-List (Get-Field $o 'fixes'))) {
      $replaced = if (Get-Field $f 'superseded_by') { ", REPLACED by #$(Format-Value (Get-Field $f 'superseded_by'))" } else { '' }
      ''
      "#$(Format-Value (Get-Field $f 'id'))  $(Format-Value (Get-Field $f 'title'))"
      "    $(Format-Value (Get-Field $f 'kind')), $(Format-Value (Get-Or (Get-Field $f 'ai_used') 'AI')), by $(Format-Value (Get-Field $f 'author')), worked for $(Format-Value (Get-Or (Get-Field $f 'worked_count') 0))$replaced"
      "    $(Format-Value (Get-Field $f 'url'))"
      "    $(Get-Head ((Get-Text (Get-Field $f 'summary')) -replace '\s+', ' ') 200)"
    }
    break
  }

  '^--show$' {
    Assert-Id (Get-Arg 1) 'fix id'
    $o = Get-Result (Invoke-PublicGet "/public/fixes/$(Get-Arg 1)")
    $tagList = Get-List (Get-Field $o 'tags')
    $tags = @($tagList | ForEach-Object { Format-Value (Get-Field $_ 'name') }) -join ', '
    "#$(Format-Value (Get-Field $o 'id'))  $(Format-Value (Get-Field $o 'title'))"
    "$(Format-Value (Get-Field $o 'kind')), $(Format-Value (Get-Or (Get-Field $o 'ai_used') 'AI')), by $(Format-Value (Get-Field $o 'author')), worked for $(Format-Value (Get-Or (Get-Field $o 'worked_count') 0)), tags: $tags"
    Format-Value (Get-Field $o 'url')
    ''
    'Summary:'
    Format-Value (Get-Field $o 'summary')
    if (Get-Field $o 'superseded_by') { ''; "Replaced by #$(Format-Value (Get-Field $o 'superseded_by'))" }
    $comments = Get-List (Get-Field $o 'comments')
    if ($comments.Count -gt 0) {
      ''
      'Comments:'
      foreach ($cm in $comments) { "- $(Format-Value (Get-Field $cm 'author')): $(Format-Value (Get-Field $cm 'body'))" }
    }
    break
  }

  '^--check$' {
    Import-Key
    "server: $Base ($SiteFrom)"
    $r = Invoke-Api GET '/me' -Auth
    $o = Get-Result $r
    if ($script:JsonOk) { ConvertTo-JsonText $o } else { $r.Text }
    break
  }

  '^--list$' {
    Import-Key
    $n = Get-Count 1 10
    $o = Get-Result (Invoke-Api GET "/fixes?limit=$n" -Auth)
    foreach ($f in (Get-List (Get-Field $o 'fixes'))) {
      "$(Format-Value (Get-Field $f 'id'))`t$(Format-Value (Get-Field $f 'status'))`t$(Format-Value (Get-Or (Get-Field $f 'kind') 'chat'))`t$(Get-Head (Get-Text (Get-Field $f 'updated_at')) 16)`t$(Format-Value (Get-Field $f 'title'))"
      "`t$(Format-Value (Get-Field $f 'url'))"
    }
    break
  }

  '^--messages$' {
    Import-Key
    $n = Get-Count 1 10
    $o = Get-Result (Invoke-Api GET "/messages?limit=$n" -Auth)
    "unread: $(Format-Value (Get-Field $o 'unread'))"
    foreach ($m in (Get-List (Get-Field $o 'messages'))) {
      $unread = if (Get-Field $m 'read') { '' } else { ' (unread)' }
      ''
      "#$(Format-Value (Get-Field $m 'id')) [$(Get-Head (Get-Text (Get-Field $m 'created_at')) 16)] $((Get-Text (Get-Field $m 'kind')).ToUpperInvariant())${unread}: $(Format-Value (Get-Field $m 'subject'))"
      Format-Value (Get-Field $m 'body')
      if (Get-Field $m 'note') { "Admin note: $(Format-Value (Get-Field $m 'note'))" }
      if (Get-Field $m 'fix_url') { Format-Value (Get-Field $m 'fix_url') }
    }
    break
  }

  '^--mark-read$' {
    Import-Key
    Assert-Id (Get-Arg 1) 'message id'
    $o = Get-Result (Invoke-Api POST '/messages/read' -Auth -Body ($Utf8.GetBytes("{`"up_to_id`": $(Get-Arg 1)}")))
    "marked read: $(Format-Value (Get-Field $o 'marked')), still unread: $(Format-Value (Get-Field $o 'unread'))"
    break
  }

  '^--worked$' {
    Import-Key
    Assert-Id (Get-Arg 1) 'fix id'
    $note = Get-Arg 2
    $payload = if ($note) { [ordered]@{ note = $note } } else { [ordered]@{} }
    $o = Get-Result (Invoke-Api POST "/fixes/$(Get-Arg 1)/worked" -Auth -Body (ConvertTo-Body $payload))
    "Marked fix #$(Format-Value (Get-Field $o 'fix_id')) as working for you. It has now worked for $(Format-Value (Get-Field $o 'worked_count'))."
    break
  }

  '^--unworked$' {
    Import-Key
    Assert-Id (Get-Arg 1) 'fix id'
    $o = Get-Result (Invoke-Api DELETE "/fixes/$(Get-Arg 1)/worked" -Auth)
    "Removed your confirmation from fix #$(Format-Value (Get-Field $o 'fix_id')). Worked count: $(Format-Value (Get-Field $o 'worked_count'))."
    break
  }

  '^--comment$' {
    Import-Key
    Assert-Id (Get-Arg 1) 'fix id'
    if (-not (Get-Arg 2)) { Stop-Script 'usage: submit.ps1 --comment <id> <file.md> [--ack-sensitive]' }
    $text = Read-TextFile (Resolve-UserPath (Get-Arg 2))
    if ((Get-CodepointCount $text) -gt 5000) { Stop-Script 'error: comments are limited to 5,000 characters.' }
    $payload = [ordered]@{ body = $text }
    if ((Get-Arg 3) -ceq '--ack-sensitive') { $payload['ack_sensitive'] = $true }
    $o = Get-Result (Invoke-Api POST "/fixes/$(Get-Arg 1)/comments" -Auth -Body (ConvertTo-Body $payload))
    "Comment posted: $(Format-Value (Get-Or (Get-Field $o 'url') '(no url returned)'))"
    break
  }

  '^--update$' {
    Import-Key
    Assert-Id (Get-Arg 1) 'fix id'
    $id = Get-Arg 1
    if (-not (Get-Arg 2)) { Stop-Script 'usage: submit.ps1 --update <id> <draft.json>' }
    $draftPath = Resolve-UserPath (Get-Arg 2)
    $draft = Read-Draft $draftPath 'patch'
    # Read the current version so edits made on the site since then are not overwritten.
    $current = Get-Result (Invoke-Api GET "/fixes/$id" -Auth)
    "updating: $(Format-Value (Get-Field $current 'title')) ($(Format-Value (Get-Field $current 'status')))"
    # Only fields present in the draft are sent; status is never sent, so the fix keeps it.
    $patch = [ordered]@{}
    foreach ($k in @($draft.Data.Keys)) {
      if (@('title', 'summary', 'tags', 'ai_used', 'messages', 'kind', 'script', 'article', 'superseded_by') -ccontains $k) { $patch[$k] = $draft.Data[$k] }
    }
    $patch['if_version'] = Format-Value (Get-Field $current 'version')
    $r = Invoke-Api PATCH "/fixes/$id" -Auth -Body (ConvertTo-Body $patch)
    $respPath = Get-ResponsePath $draftPath '.update-response.json'
    [IO.File]::WriteAllBytes($respPath, $r.Bytes)
    Show-Result (Get-Result $r)
    "saved:   $respPath"
    break
  }

  '^--build$' {
    if (-not (Get-Arg 1) -or (Get-Arg 1).StartsWith('--')) { Stop-Script 'usage: submit.ps1 --build <out.json> --title "..." --summary "..." --tags "a,b" --ai "..." --user q.md --assistant a.md' }
    $outPath = Resolve-UserPath (Get-Arg 1)
    $opt = @{}
    $messages = New-Object Collections.ArrayList
    for ($i = 2; $i -lt $argv.Count; $i += 2) {
      $name = $argv[$i]
      if ($i + 1 -ge $argv.Count) { Stop-Script "error: $name needs a value" }
      $value = $argv[$i + 1]
      switch -CaseSensitive ($name) {
        '--user' { [void]$messages.Add([ordered]@{ role = 'user'; content = (Read-TextFile (Resolve-UserPath $value)) }) }
        '--assistant' { [void]$messages.Add([ordered]@{ role = 'assistant'; content = (Read-TextFile (Resolve-UserPath $value)) }) }
        { @('--title', '--summary', '--tags', '--ai', '--kind', '--status', '--script-filename', '--script-language') -ccontains $_ } { $opt[$name] = $value }
        { @('--summary-file', '--script-file', '--article-file') -ccontains $_ } { $opt[$name] = Resolve-UserPath $value }
        default { Stop-Script "error: unknown option $name (run submit.ps1 with no arguments for the list)" }
      }
    }
    $kind = $opt['--kind']
    if (-not $kind) { $kind = if ($opt['--script-file']) { 'script' } elseif ($opt['--article-file']) { 'article' } else { 'chat' } }
    $d = [ordered]@{}
    $d['title'] = Get-Text $opt['--title']
    $d['summary'] = if ($opt['--summary-file']) { Read-TextFile $opt['--summary-file'] } else { Get-Text $opt['--summary'] }
    $d['tags'] = @((Get-Text $opt['--tags']).Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($opt['--ai']) { $d['ai_used'] = $opt['--ai'] }
    if ($kind -ne 'chat') { $d['kind'] = $kind }
    if ($opt['--status']) { $d['status'] = $opt['--status'] }
    if ($messages.Count -gt 0) { $d['messages'] = $messages }
    if ($opt['--script-file']) {
      $file = $opt['--script-file']
      $ext = [IO.Path]::GetExtension($file).TrimStart('.').ToLowerInvariant()
      $known = @{ ps1 = 'powershell'; py = 'python'; js = 'javascript'; ts = 'typescript'; yml = 'yaml'; ksh = 'sh'; bash = 'sh'; cmd = 'bat' }
      $d['script'] = [ordered]@{
        code     = Read-TextFile $file
        filename = if ($opt['--script-filename']) { $opt['--script-filename'] } else { [IO.Path]::GetFileName($file) }
        language = if ($opt['--script-language']) { $opt['--script-language'] } elseif ($known[$ext]) { $known[$ext] } elseif ($ext) { $ext } else { 'text' }
      }
    }
    if ($opt['--article-file']) { $d['article'] = Read-TextFile $opt['--article-file'] }
    $dir = Split-Path -Parent $outPath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Force -Path $dir) }
    $bytes = $Utf8.GetBytes((ConvertTo-JsonText $d) + "`n")
    [IO.File]::WriteAllBytes($outPath, $bytes)
    "saved:   $outPath ($($bytes.Length) bytes)"
    foreach ($m in $messages) { "  $($m['role']) message: $(Get-LineCount $m['content']) lines" }
    if ($d.Contains('script')) { "  script $($d['script']['filename']) ($($d['script']['language'])): $(Get-LineCount $d['script']['code']) lines" }
    if ($d.Contains('article')) { "  article: $(Get-LineCount $d['article']) lines" }
    $problems = Get-DraftProblems $d 'new'
    if ($bytes.Length -gt 3000000) { $problems.Add('draft is over the 3 MB request limit') }
    if ($problems.Count -gt 0) {
      Write-Err 'error: draft is not ready:'
      foreach ($x in $problems) { Write-Err "  - $x" }
      exit 2
    }
    'check:   ok'
    break
  }

  '^$|^-' {
    foreach ($line in [IO.File]::ReadAllLines($PSCommandPath)) {
      if (-not $line.StartsWith('#')) { break }
      Write-Err ($line -replace '^# ?', '')
    }
    exit 2
  }

  default {
    Import-Key
    $draftPath = Resolve-UserPath $command
    $draft = Read-Draft $draftPath 'new'
    $sha = [Security.Cryptography.SHA256]::Create()
    $hash = -join ($sha.ComputeHash($draft.Bytes) | ForEach-Object { $_.ToString('x2') })
    $r = Invoke-Api POST '/fixes' -Auth -Body $draft.Bytes -IdempotencyKey "tfi-skill-$hash"
    $respPath = Get-ResponsePath $draftPath '.response.json'
    [IO.File]::WriteAllBytes($respPath, $r.Bytes)
    $o = Get-Result $r
    if ($r.Replayed) { 'note:    this draft was already submitted; showing the original result (no duplicate made).' }
    Show-Result $o
    "saved:   $respPath"
  }
}
exit 0
