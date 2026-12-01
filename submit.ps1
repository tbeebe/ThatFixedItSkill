# submit.ps1: the Windows version of submit.sh. Same commands, same files, same rules; needs only the
# PowerShell that comes with Windows (5.1 or later). No jq, curl, git or bash needed.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File "$HOME\.claude\skills\thatfixedit\submit.ps1" <command> ...
#
# Run it with no arguments for the list of commands. It shares ~/.config/thatfixedit with submit.sh,
# so a key saved by either works for both.

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$Usage = @'
Talk to the API of a ThatFixedIt server you choose (your own install, or the public thatfixedit.info).

Setup
  submit.ps1 --connect --url <server> [name]   connect this machine to a server: prints a link and code to approve
  submit.ps1 --connect-wait            wait for the approval, save the key and make that server the default
  submit.ps1 --site [url]              show which server is used (and whether there's a key for it), or switch
  submit.ps1 --check                   show the account, its default status and unread messages

Before writing (no key needed on a public server)
  submit.ps1 --search "<words>" [n]    search published fixes for an existing answer
  submit.ps1 --show <id>               one published fix: summary, worked count, comments

Your fixes
  submit.ps1 <draft.json>              POST a new fix (chat, script or article); response saved as <draft>.response.json
  submit.ps1 --update <id> <draft>     change fix <id> to match the fields in <draft> (keeps its status)
  submit.ps1 --list [n]                your n most recently changed fixes (default 10)
  submit.ps1 --messages [n]            your n newest messages (admin decisions, comments; default 10)
  submit.ps1 --mark-read <id>          mark messages up to and including <id> as read

Other people's fixes
  submit.ps1 --worked <id> [note]      say a published fix worked for you (note: where you tried it)
  submit.ps1 --unworked <id>           take that back
  submit.ps1 --comment <id> <file.md> [--ack-sensitive]   comment on a published fix

Which server: --url <server> on any command, else $env:THATFIXEDIT_URL, else the one saved by
--connect-wait or --site (~/.config/thatfixedit/url). There is no default: with none of those,
every command stops without contacting anything (--connect asks for the address if run in a terminal).
Servers must be https://, except http://localhost, 127.0.0.1 and [::1]. Other plain-http
servers need THATFIXEDIT_ALLOW_HTTP=1, because the key then crosses the network unencrypted.

Each server has its own key file, ~/.config/thatfixedit/token-<host>, so a key is only ever sent
to the server that issued it. $env:THATFIXEDIT_API_KEY or $env:THATFIXEDIT_TOKEN_FILE override that.

New fixes are sent with an Idempotency-Key derived from the draft's contents, so
re-running the same unchanged draft (e.g. after a timeout) can't create a duplicate.
'@

# There is deliberately no default server: nothing is contacted until the user names one.
# Only keys saved by versions before per-server files are tied to this address (see Set-Site).
$LegacyUrl = 'https://thatfixedit.info'
$CfgRoot = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path $HOME '.config' }
$ConfDir = Join-Path $CfgRoot 'thatfixedit'
$UrlFile = Join-Path $ConfDir 'url'
$UserAgent = 'ThatFixedItSkill/1.4 (+https://github.com/tbeebe/ThatFixedItSkill; PowerShell)'
$Utf8 = New-Object System.Text.UTF8Encoding $false

function Say([string]$s) { [Console]::Out.WriteLine($s) }
function Err([string]$s) { [Console]::Error.WriteLine($s) }
function Fail([string]$s, [int]$code = 2) { Err $s; exit $code }

# P OBJ NAME: a property of a parsed JSON object, or $null when it isn't there.
function P($o, [string]$n) {
  # (Arrays are returned with a leading comma so PowerShell doesn't turn a one-item list into a single value.)
  if ($null -ne $o -and $o -is [psobject] -and $o.PSObject.Properties[$n]) { $v = $o.$n; if ($v -is [array]) { return , $v }; return $v }
  return $null
}
function Or($v, $d) {
  if ($null -eq $v -or ($v -isnot [array] -and "$v" -eq '')) { $v = $d }
  if ($v -is [array]) { return , $v }; return $v
}
# .NET file calls resolve relative paths against the process directory, not PowerShell's; resolve them first.
function Full-Path([string]$p) { return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($p) }
function Read-Text([string]$p) { return [IO.File]::ReadAllText((Full-Path $p), $Utf8) }
function Write-Text([string]$p, [string]$s) { [IO.File]::WriteAllText((Full-Path $p), $s, $Utf8) }
function From-Json([string]$t) {
  if (-not $t) { return $null }
  try { return ($t | ConvertFrom-Json) } catch { return $null }
}
function To-Json($o) { return ($o | ConvertTo-Json -Depth 20 -Compress) }
# Dates: PowerShell 7 turns ISO date strings into DateTime; print them as the API sent them (to the minute).
function Str16($v) {
  if ($v -is [datetime]) { return $v.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm') }
  $s = [string]$v; if ($s.Length -gt 16) { return $s.Substring(0, 16) }; return $s
}
function Now-Unix { return [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }

# Make a file readable only by the current user (the Windows equivalent of chmod 600).
function Protect-File([string]$p) {
  if ($env:OS -eq 'Windows_NT') {
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    & icacls.exe $p /inheritance:r /grant:r "${me}:F" *> $null
  } else {
    & chmod 600 $p
  }
}
# Write a secret: create the file empty, lock it down, then fill it.
function Write-Secret([string]$p, [string]$s) {
  $d = Split-Path -Parent $p
  if ($d -and -not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
  Write-Text $p ''
  Protect-File $p
  Write-Text $p $s
}

# ---- arguments: pull "--url <server>" out, wherever it is ----
$UrlArg = ''
$Rest = New-Object System.Collections.Generic.List[string]
for ($i = 0; $i -lt $args.Count; $i++) {
  if ($args[$i] -eq '--url') {
    if ($i + 1 -ge $args.Count) { Fail 'usage: --url <server, e.g. https://fixes.example.com>' }
    $UrlArg = [string]$args[$i + 1]; $i++
  } else {
    $Rest.Add([string]$args[$i])
  }
}
function A([int]$n) { if ($Rest.Count -gt $n) { return $Rest[$n] }; return '' }
$Cmd = A 0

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
  if (-not $m.Success) { Fail "error: '$orig' doesn't look like a server address (e.g. https://fixes.example.com)." }
  if ($m.Groups[1].Value -eq 'http') {
    $h = $m.Groups[2].Value.ToLowerInvariant()
    if (@('localhost', '127.0.0.1', '[::1]') -notcontains $h) {
      if ($env:THATFIXEDIT_ALLOW_HTTP -ne '1') {
        Err "error: $u is plain http://, so the key would cross the network unencrypted."
        Fail '       Use https:// (recommended), or set THATFIXEDIT_ALLOW_HTTP=1 if you accept that risk.'
      }
      Err "warning: $u is plain http://; the key is sent unencrypted (THATFIXEDIT_ALLOW_HTTP=1)."
    }
  }
  return $u
}

# Host-Id URL: the host (and port) as a file-name-safe string, e.g. fixes.example.com or localhost_8080.
function Host-Id([string]$u) {
  $h = $u.Substring($u.IndexOf('://') + 3)
  $s = $h.IndexOf('/'); if ($s -ge 0) { $h = $h.Substring(0, $s) }
  return ($h.ToLowerInvariant() -replace '[^a-z0-9.-]', '_')
}

$script:Base = ''; $script:SiteFrom = 'not set'; $script:Api = ''; $script:TokenFile = ''; $script:Key = ''

# Set-Site URL FROM: use URL as the server and pick its key file.
function Set-Site([string]$u, [string]$from) {
  $script:Base = $u; $script:SiteFrom = $from; $script:Api = "$u/api"
  if ($env:THATFIXEDIT_TOKEN_FILE) {
    $script:TokenFile = $env:THATFIXEDIT_TOKEN_FILE
  } else {
    $script:TokenFile = Join-Path $ConfDir ('token-' + (Host-Id $u))
    # Keys saved before per-server files existed were always for thatfixedit.info.
    $legacy = Join-Path $ConfDir 'token'
    if ($u -eq $LegacyUrl -and -not (Test-Path -LiteralPath $script:TokenFile) -and (Test-Path -LiteralPath $legacy)) {
      $script:TokenFile = $legacy
    }
  }
}

# Need-Site: stop unless a server has been named (by --url, THATFIXEDIT_URL or a saved setting).
function Need-Site {
  if ($script:Base) { return }
  Err 'error: no ThatFixedIt server is set, so nothing was contacted.'
  Err '       Connect to your server first:  submit.ps1 --connect --url https://<your server>'
  Err '       (or pass --url <server> on this command, or set THATFIXEDIT_URL).'
  $legacy = Join-Path $ConfDir 'token'
  if (Test-Path -LiteralPath $legacy) {
    Err "       $legacy is a key from an earlier version, issued by $LegacyUrl."
    Err "       To keep using that server, run:  submit.ps1 --site $LegacyUrl"
  }
  exit 2
}

if ($UrlArg) {
  Set-Site (Normalize-Url $UrlArg) '--url'
} elseif ($env:THATFIXEDIT_URL) {
  Set-Site (Normalize-Url $env:THATFIXEDIT_URL) 'THATFIXEDIT_URL'
} elseif ((Test-Path -LiteralPath $UrlFile) -and ((Read-Text $UrlFile) -replace '\s', '')) {
  Set-Site (Normalize-Url ((Read-Text $UrlFile) -replace '\s', '')) "saved in $UrlFile"
}
$PendingFile = if ($env:THATFIXEDIT_TOKEN_FILE) { "$($env:THATFIXEDIT_TOKEN_FILE).connect-pending.json" } else { Join-Path $ConfDir 'connect-pending.json' }

function Read-KeyFile {
  if ($env:THATFIXEDIT_API_KEY) { return $env:THATFIXEDIT_API_KEY.Trim() }
  if ($script:TokenFile -and (Test-Path -LiteralPath $script:TokenFile -PathType Leaf)) { return ((Read-Text $script:TokenFile) -replace '\s', '') }
  return ''
}
function Load-Key {
  $script:Key = Read-KeyFile
  if (-not $script:Key) {
    Err "error: no API key for $($script:Base) ($($script:SiteFrom))."
    Err "       Run: submit.ps1 --connect --url <your server>   (or create a key at $($script:Base)/account"
    Err "       and put it in $($script:TokenFile), or set THATFIXEDIT_API_KEY)."
    exit 2
  }
}

# ---- HTTP ----
Add-Type -AssemblyName System.Net.Http
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
$script:Client = $null
function Get-Client {
  if (-not $script:Client) {
    $h = New-Object System.Net.Http.HttpClientHandler
    $h.AllowAutoRedirect = $false   # like curl without -L: never carry the key to another address
    $script:Client = New-Object System.Net.Http.HttpClient($h)
    $script:Client.Timeout = [TimeSpan]::FromSeconds(300)
  }
  return $script:Client
}

# Send METHOD PATH [BODY string|byte[]] [-Auth] [-Headers @{}]  ->  @{Code; Text; Replayed}  (Code 0: unreachable)
function Send([string]$method, [string]$path, $body = $null, [switch]$Auth, [hashtable]$Headers = @{}) {
  $req = New-Object System.Net.Http.HttpRequestMessage((New-Object System.Net.Http.HttpMethod($method)), "$($script:Api)$path")
  [void]$req.Headers.TryAddWithoutValidation('User-Agent', $UserAgent)
  [void]$req.Headers.TryAddWithoutValidation('Accept', 'application/json')
  if ($Auth) { [void]$req.Headers.TryAddWithoutValidation('Authorization', "Bearer $($script:Key)") }
  foreach ($k in $Headers.Keys) { [void]$req.Headers.TryAddWithoutValidation($k, [string]$Headers[$k]) }
  if ($body -is [byte[]]) {
    $req.Content = New-Object System.Net.Http.ByteArrayContent(, $body)
    $req.Content.Headers.ContentType = New-Object System.Net.Http.Headers.MediaTypeHeaderValue('application/json')
  } elseif ($null -ne $body) {
    $req.Content = New-Object System.Net.Http.StringContent([string]$body, $Utf8, 'application/json')
  }
  try {
    $resp = (Get-Client).SendAsync($req).GetAwaiter().GetResult()
  } catch {
    $e = $_.Exception; while ($e.InnerException) { $e = $e.InnerException }
    Err "error: $($e.Message)"
    return [pscustomobject]@{ Code = 0; Text = ''; Replayed = $false }
  }
  $text = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
  $vals = $null; $replayed = $false
  if ($resp.Headers.TryGetValues('Idempotent-Replayed', [ref]$vals)) { $replayed = (($vals -join '') -match '^\s*true') }
  return [pscustomobject]@{ Code = [int]$resp.StatusCode; Text = $text; Replayed = $replayed }
}
function Ok($r) { return ($r.Code -ge 200 -and $r.Code -lt 300) }

# Public-Get PATH: read a public endpoint without the key; on a members-only server (401) retry with the key if there is one.
function Public-Get([string]$path) {
  $r = Send GET $path
  if ($r.Code -eq 401) {
    $script:Key = Read-KeyFile
    if ($script:Key) { $r = Send GET $path -Auth }
  }
  return $r
}

function Show-Error($r) {
  $j = From-Json $r.Text
  $c = P $j 'code'
  Err "error: HTTP $($r.Code)"
  if ($null -ne $j) {
    if (P $j 'error') { Err (P $j 'error') }
    foreach ($e in @(Or (P $j 'errors') @())) { if ($e -is [string]) { Err "  - $e" } else { Err "  - $(To-Json $e)" } }
    $w = @(Or (P $j 'warnings') @())
    if ($w.Count -gt 0) { Err 'warnings:'; foreach ($x in $w) { Err "  - $x" } }
  } elseif ($r.Text) {
    Err ($r.Text.Substring(0, [Math]::Min(500, $r.Text.Length)))
  }
  switch ($r.Code) {
    0   { Err "hint: could not reach $($script:Base). Check the address (submit.ps1 --site) and that the server is running." }
    401 { Err 'hint: the key is missing, invalid or was revoked. Run --connect, or create a new key on the Account page.' }
    403 { if ($c -eq 'https_required') { Err 'hint: the request went over plain HTTP. Revoke that key on the Account page and create a new one.' }
          else { Err 'hint: if the body mentions error 1010, Cloudflare blocked the client signature, not the site.' } }
    404 { Err "hint: no such fix (or it isn't yours / isn't published)." }
    409 { switch ($c) {
            'request_in_progress' { Err 'hint: the first attempt is still being processed; wait a moment and run the same command again.' }
            'too_many_keys' { Err 'hint: the account already has 20 keys; revoke one on the Account page, then --connect again.' }
            default { Err 'hint: the fix was changed (probably on the site) since it was read; re-read it and redo the change.' } } }
    413 { Err 'hint: the request is over 3 MB; trim long output or files.' }
    422 { if ($c -eq 'blocked_content') { Err 'hint: the hate-speech filter refused it. Remove or redact the listed words; do not retry unchanged.' }
          elseif ($c -eq 'idempotency_key_reused') { Err 'hint: the idempotency key was reused with a different body; this should not happen, report it.' } }
    429 { if ($c -eq 'rate_limited') { Err 'hint: public API rate limit (60/minute); wait a minute.' }
          else { Err 'hint: too many failed key attempts from this IP; wait 15 minutes.' } }
  }
  if ($r.Code -ge 500) {
    Err 'hint: re-running the same UNCHANGED draft is safe (same idempotency key, no duplicate).'
    Err "      If you change the draft first, run --list to check it wasn't saved."
  }
}
function Check-Response($r) { if (-not (Ok $r)) { Show-Error $r; exit 1 }; return (From-Json $r.Text) }

# Print the result of a POST or PATCH.
function Show-Result($j) {
  if (P $j 'action') { Say "action:  $(P $j 'action')" }
  Say "status:  $(P $j 'status')"
  if (P $j 'kind') { Say "kind:    $(P $j 'kind')" }
  Say "url:     $(P $j 'url')"
  Say "edit:    $(P $j 'edit_url')"
  if (P $j 'draft_reason') { Say "why draft: $(P $j 'draft_reason')" }
  if (P $j 'held_for_review') { Say 'HELD FOR REVIEW: an admin must approve it; the answer arrives in --messages.' }
  $w = @(Or (P $j 'warnings') @())
  if ($w.Count -gt 0) {
    Say 'warnings:'
    foreach ($x in $w) { if ($x -is [string]) { Say "  - $x" } else { Say "  - $(To-Json $x)" } }
  }
}

# Check-Draft FILE new|patch: catch the obvious 422s before sending anything.
function Check-Draft([string]$draft, [string]$mode) {
  if (-not (Test-Path -LiteralPath $draft -PathType Leaf)) { Fail "error: cannot read $draft" }
  $d = From-Json (Read-Text $draft)
  if ($null -eq $d -or $d -isnot [psobject]) { Fail "error: $draft is not valid JSON" }
  $kind = P $d 'kind'
  if (-not $kind) { $kind = if (P $d 'script') { 'script' } elseif (P $d 'article') { 'article' } else { 'chat' } }
  $msgs = @(Or (P $d 'messages') @())
  $roles = @($msgs | ForEach-Object { P $_ 'role' })
  $p = New-Object System.Collections.Generic.List[string]
  if (@('chat', 'script', 'article') -notcontains $kind) { $p.Add('kind must be chat, script or article') }
  if ($mode -eq 'new') {
    if (-not (P $d 'title')) { $p.Add('title is missing') }
    if (-not (P $d 'summary')) { $p.Add('summary is missing') }
    if ($kind -eq 'chat') {
      if ($roles -notcontains 'user') { $p.Add('messages needs a user message') }
      if ($roles -notcontains 'assistant') { $p.Add('messages needs an assistant message') }
      if ($roles.Count -eq 0 -or $roles[0] -ne 'user') { $p.Add('the first message should be from the user') }
    } elseif ($kind -eq 'script') {
      if (-not (P (P $d 'script') 'code')) { $p.Add('script.code is missing') }
    } elseif ($kind -eq 'article') {
      if (-not (P $d 'article')) { $p.Add('article is missing') }
    }
  }
  if (([string](P $d 'title')).Length -gt 200) { $p.Add('title is over 200 characters') }
  if ($Utf8.GetByteCount([string](P $d 'summary')) -gt 60000) { $p.Add('summary is over 60,000 bytes') }
  $total = 0; foreach ($m in $msgs) { $total += $Utf8.GetByteCount([string](P $m 'content')) }
  if ($total -gt 2000000) { $p.Add('messages add up to over 2,000,000 bytes') }
  if ($Utf8.GetByteCount([string](P (P $d 'script') 'code')) -gt 1000000) { $p.Add('script.code is over 1,000,000 bytes') }
  if ($Utf8.GetByteCount([string](P $d 'article')) -gt 1000000) { $p.Add('article is over 1,000,000 bytes') }
  if (([string](P $d 'ai_used')).Length -gt 60) { $p.Add('ai_used is over 60 characters') }
  $tags = P $d 'tags'
  if ($tags -is [array]) {
    if ($tags.Count -gt 10) { $p.Add('more than 10 tags') }
    foreach ($t in $tags) { if (([string]$t).Length -gt 50) { $p.Add("tag over 50 characters: $t") } }
  }
  if ($p.Count -gt 0) {
    Err 'error: draft is not ready:'
    foreach ($x in $p) { Err "  - $x" }
    exit 2
  }
  if ((Get-Item -LiteralPath $draft).Length -gt 3000000) { Fail 'error: draft is over the 3 MB request limit; trim long output or files.' }
  return $d
}

function Need-Id([string]$v, [string]$what) { if ($v -notmatch '^[0-9]+$') { Fail "error: $what must be a number" } }
function Response-Path([string]$draft, [string]$suffix) {
  $b = if ($draft.EndsWith('.json')) { $draft.Substring(0, $draft.Length - 5) } else { $draft }
  return "$b$suffix"
}

$Known = @('--connect', '--connect-wait', '--site', '--search', '--show', '--check', '--list', '--messages',
           '--mark-read', '--worked', '--unworked', '--comment', '--update')
if ($Cmd -eq '' -or ($Cmd.StartsWith('-') -and $Known -cnotcontains $Cmd)) { Err $Usage; exit 2 }
# Every command except these needs a server before anything is contacted.
if (@('--connect', '--connect-wait', '--site') -cnotcontains $Cmd) { Need-Site }

switch -CaseSensitive ($Cmd) {
  '--connect' {
    if (-not $script:Base) {
      if (-not [Console]::IsInputRedirected) {
        $answer = Read-Host 'Address of your ThatFixedIt server (e.g. https://fixes.example.com)'
        if (-not $answer) { Fail 'No server given; nothing was contacted.' }
        Set-Site (Normalize-Url $answer) 'typed in'
      } else {
        Err 'error: say which ThatFixedIt server to connect to; nothing was contacted.'
        Fail '       Run: submit.ps1 --connect --url https://<your server> [name]'
      }
    }
    $name = A 1
    if (-not $name) { $name = "Claude Code skill ($([Environment]::MachineName))" }
    Say "server: $($script:Base) ($($script:SiteFrom))"
    $r = Send POST '/connect' (To-Json @{ client_name = $name })
    $j = From-Json $r.Text
    if (-not (Ok $r) -or -not (P $j 'device_code')) {
      if ($r.Code -eq 0) { Fail "error: could not reach $($script:Base). Check the address and that the server is running." 1 }
      if (Ok $r) { Fail "error: $($script:Base) answered, but not like a ThatFixedIt server. Check the address." 1 }
      Show-Error $r; exit 1
    }
    $pending = [ordered]@{
      device_code = P $j 'device_code'; interval = (Or (P $j 'interval') 5)
      expires_at = (Now-Unix) + [int](P $j 'expires_in'); url = $script:Base; token_file = $script:TokenFile
    }
    Write-Secret $PendingFile (To-Json $pending)
    Say (P $j 'message'); Say ''
    Say "Approve here: $(P $j 'verification_url_complete')"
    Say "Code:         $(P $j 'user_code')   (expires in $([Math]::Floor([int](P $j 'expires_in') / 60)) minutes)"
    Say ''
    Say 'Then run: submit.ps1 --connect-wait'
  }

  '--connect-wait' {
    if (-not (Test-Path -LiteralPath $PendingFile)) { Fail 'error: nothing to wait for; run --connect first.' }
    $pend = From-Json (Read-Text $PendingFile)
    $url = P $pend 'url'
    if (-not $url) { Remove-Item -LiteralPath $PendingFile -Force; Fail "error: the pending request doesn't say which server it was for. Run --connect again." }
    # Finish against the server --connect was started on, whatever is the default now.
    Set-Site $url 'pending connect'
    $tf = P $pend 'token_file'
    if ($tf -and [IO.Path]::IsPathRooted($tf) -and (Test-Path -LiteralPath (Split-Path -Parent $tf))) { $script:TokenFile = $tf }
    $interval = [int](Or (P $pend 'interval') 5)
    $expires = [long](P $pend 'expires_at')
    Say "waiting for approval on $($script:Base) ..."
    while ((Now-Unix) -lt $expires) {
      Start-Sleep -Seconds $interval
      $r = Send POST '/connect/token' (To-Json @{ device_code = (P $pend 'device_code') })
      $j = From-Json $r.Text
      if (Ok $r) {
        $old = "$($script:TokenFile).old"
        if (Test-Path -LiteralPath $script:TokenFile) { Copy-Item -LiteralPath $script:TokenFile -Destination $old -Force }
        Write-Secret $script:TokenFile ((P $j 'api_key') + "`n")
        Remove-Item -LiteralPath $PendingFile -Force
        Write-Text $UrlFile "$($script:Base)`n"
        Say "Connected to $($script:Base) as $(P $j 'display_name') ($(P $j 'username')). Key `"$(P $j 'key_name')`" saved to $($script:TokenFile)."
        Say "API submissions are saved as: $(P $j 'default_status')"
        Say "$($script:Base) is now this machine's default server (saved in $UrlFile)."
        if (Test-Path -LiteralPath $old) { Say "The previous key was kept in $old; revoke it on the Account page if it's no longer used." }
        if ($env:THATFIXEDIT_API_KEY) { Say 'note: THATFIXEDIT_API_KEY is set and takes precedence over the saved key; unset it to use the new one.' }
        if ($env:THATFIXEDIT_URL -and (Normalize-Url $env:THATFIXEDIT_URL) -ne $script:Base) {
          Say "note: THATFIXEDIT_URL is set to another server and takes precedence; unset it to use $($script:Base)."
        }
        exit 0
      }
      switch (P $j 'code') {
        'authorization_pending' { }
        'slow_down' { $interval += 5 }
        'access_denied' { Remove-Item -LiteralPath $PendingFile -Force; Fail 'The request was denied on the site. Nothing was saved.' 1 }
        'expired_token' { Remove-Item -LiteralPath $PendingFile -Force; Fail 'The code expired or was already used. Run --connect again.' 1 }
        default { Show-Error $r; exit 1 }
      }
    }
    Remove-Item -LiteralPath $PendingFile -Force
    Fail 'The code expired before it was approved. Run --connect again.' 1
  }

  '--site' {
    $new = A 1
    if ($new) {
      $u = Normalize-Url $new
      if (-not (Test-Path -LiteralPath $ConfDir)) { New-Item -ItemType Directory -Force -Path $ConfDir | Out-Null }
      Write-Text $UrlFile "$u`n"
      Set-Site $u "saved in $UrlFile"
      if ($env:THATFIXEDIT_URL) { Say 'note: THATFIXEDIT_URL is set and takes precedence over the saved server.' }
    }
    if (-not $script:Base) {
      Say 'server:   none set (nothing will be contacted until you choose one)'
      Say '          Run: submit.ps1 --connect --url https://<your server>'
      exit 0
    }
    Say "server:   $($script:Base)"
    Say "from:     $($script:SiteFrom)"
    if ($env:THATFIXEDIT_API_KEY) { Say 'key:      from THATFIXEDIT_API_KEY' }
    elseif ($script:TokenFile -and (Test-Path -LiteralPath $script:TokenFile) -and (Get-Item -LiteralPath $script:TokenFile).Length -gt 0) { Say "key:      $($script:TokenFile)" }
    else { Say "key:      none yet. Run: submit.ps1 --connect --url $($script:Base)" }
  }

  '--search' {
    $q = A 1; if (-not $q) { Fail 'usage: submit.ps1 --search "<words>" [n]' }
    $n = Or (A 2) 5
    $j = Check-Response (Public-Get "/public/fixes?q=$([Uri]::EscapeDataString($q))&limit=$n")
    Say "$(P $j 'total') match(es)"
    foreach ($f in @(Or (P $j 'fixes') @())) {
      $rep = if (P $f 'superseded_by') { ", REPLACED by #$(P $f 'superseded_by')" } else { '' }
      $sum = ([string](P $f 'summary')) -replace '\s+', ' '
      if ($sum.Length -gt 200) { $sum = $sum.Substring(0, 200) }
      Say ''
      Say "#$(P $f 'id')  $(P $f 'title')"
      Say "    $(P $f 'kind'), $(Or (P $f 'ai_used') 'AI'), by $(P $f 'author'), worked for $(Or (P $f 'worked_count') 0)$rep"
      Say "    $(P $f 'url')"
      Say "    $sum"
    }
  }

  '--show' {
    Need-Id (A 1) 'fix id'
    $j = Check-Response (Public-Get "/public/fixes/$(A 1)")
    $tags = (@(Or (P $j 'tags') @()) | ForEach-Object { P $_ 'name' }) -join ', '
    Say "#$(P $j 'id')  $(P $j 'title')"
    Say "$(P $j 'kind'), $(Or (P $j 'ai_used') 'AI'), by $(P $j 'author'), worked for $(Or (P $j 'worked_count') 0), tags: $tags"
    Say (P $j 'url'); Say ''; Say 'Summary:'; Say (P $j 'summary')
    if (P $j 'superseded_by') { Say ''; Say "Replaced by #$(P $j 'superseded_by')" }
    $cm = @(Or (P $j 'comments') @())
    if ($cm.Count -gt 0) { Say ''; Say 'Comments:'; foreach ($c in $cm) { Say "- $(P $c 'author'): $(P $c 'body')" } }
  }

  '--check' {
    Load-Key
    Say "server: $($script:Base) ($($script:SiteFrom))"
    $r = Send GET '/me' -Auth
    if (-not (Ok $r)) { Show-Error $r; exit 1 }
    Say ((From-Json $r.Text) | ConvertTo-Json -Depth 20)
  }

  '--list' {
    Load-Key
    $n = Or (A 1) 10
    $j = Check-Response (Send GET "/fixes?limit=$n" -Auth)
    foreach ($f in @(Or (P $j 'fixes') @())) {
      Say "$(P $f 'id')`t$(P $f 'status')`t$(Or (P $f 'kind') 'chat')`t$(Str16 (P $f 'updated_at'))`t$(P $f 'title')"
      Say "`t$(P $f 'url')"
    }
  }

  '--messages' {
    Load-Key
    $n = Or (A 1) 10
    $j = Check-Response (Send GET "/messages?limit=$n" -Auth)
    Say "unread: $(P $j 'unread')"
    foreach ($m in @(Or (P $j 'messages') @())) {
      $unread = if (P $m 'read') { '' } else { ' (unread)' }
      Say ''
      Say "#$(P $m 'id') [$(Str16 (P $m 'created_at'))] $(([string](P $m 'kind')).ToUpperInvariant())${unread}: $(P $m 'subject')"
      Say (P $m 'body')
      if (P $m 'note') { Say "Admin note: $(P $m 'note')" }
      if (P $m 'fix_url') { Say (P $m 'fix_url') }
    }
  }

  '--mark-read' {
    Load-Key
    Need-Id (A 1) 'message id'
    $j = Check-Response (Send POST '/messages/read' "{`"up_to_id`": $(A 1)}" -Auth)
    Say "marked read: $(P $j 'marked'), still unread: $(P $j 'unread')"
  }

  '--worked' {
    Load-Key
    Need-Id (A 1) 'fix id'
    $b = if (A 2) { To-Json @{ note = (A 2) } } else { '{}' }
    $j = Check-Response (Send POST "/fixes/$(A 1)/worked" $b -Auth)
    Say "Marked fix #$(P $j 'fix_id') as working for you. It has now worked for $(P $j 'worked_count')."
  }

  '--unworked' {
    Load-Key
    Need-Id (A 1) 'fix id'
    $j = Check-Response (Send DELETE "/fixes/$(A 1)/worked" -Auth)
    Say "Removed your confirmation from fix #$(P $j 'fix_id'). Worked count: $(P $j 'worked_count')."
  }

  '--comment' {
    Load-Key
    Need-Id (A 1) 'fix id'
    $file = A 2; if (-not $file) { Fail 'usage: submit.ps1 --comment <id> <file.md> [--ack-sensitive]' }
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { Fail "error: cannot read $file" }
    $text = Read-Text $file
    if ($text.Length -gt 5000) { Fail 'error: comments are limited to 5,000 characters.' }
    $b = [ordered]@{ body = $text }
    if ((A 3) -eq '--ack-sensitive') { $b.ack_sensitive = $true }
    $j = Check-Response (Send POST "/fixes/$(A 1)/comments" (To-Json $b) -Auth)
    Say "Comment posted: $(Or (P $j 'url') '(no url returned)')"
  }

  '--update' {
    Load-Key
    Need-Id (A 1) 'fix id'
    $id = A 1
    $draft = A 2; if (-not $draft) { Fail 'usage: submit.ps1 --update <id> <draft.json>' }
    $d = Check-Draft $draft 'patch'
    # Read the current version so edits made on the site since then are not overwritten.
    $cur = Check-Response (Send GET "/fixes/$id" -Auth)
    Say "updating: $(P $cur 'title') ($(P $cur 'status'))"
    # Only fields present in the draft are sent; status is never sent, so the fix keeps it.
    $patch = [ordered]@{}
    foreach ($prop in $d.PSObject.Properties) {
      if (@('title', 'summary', 'tags', 'ai_used', 'messages', 'kind', 'script', 'article', 'superseded_by') -contains $prop.Name) {
        $patch[$prop.Name] = $prop.Value
      }
    }
    $patch['if_version'] = [string](P $cur 'version')
    $resp = Response-Path $draft '.update-response.json'
    $r = Send PATCH "/fixes/$id" (To-Json $patch) -Auth
    Write-Text $resp $r.Text
    if (-not (Ok $r)) { Show-Error $r; exit 1 }
    Show-Result (From-Json $r.Text)
    Say "saved:   $resp"
  }

  default {
    Load-Key
    $draft = $Cmd
    [void](Check-Draft $draft 'new')
    $bytes = [IO.File]::ReadAllBytes((Full-Path $draft))
    $sha = [Security.Cryptography.SHA256]::Create()
    $idem = 'tfi-skill-' + (($sha.ComputeHash($bytes) | ForEach-Object { $_.ToString('x2') }) -join '')
    $resp = Response-Path $draft '.response.json'
    $r = Send POST '/fixes' $bytes -Auth -Headers @{ 'Idempotency-Key' = $idem }
    Write-Text $resp $r.Text
    if (-not (Ok $r)) { Show-Error $r; exit 1 }
    if ($r.Replayed) { Say 'note:    this draft was already submitted; showing the original result (no duplicate made).' }
    Show-Result (From-Json $r.Text)
    Say "saved:   $resp"
  }
}
exit 0
