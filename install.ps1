# Install or update the /thatfixedit skill for Claude Code on Windows, then connect it to your ThatFixedIt server.
# Needs nothing beyond Windows itself (no git, bash, curl or jq). In PowerShell:
#
#   irm https://raw.githubusercontent.com/tbeebe/ThatFixedItSkill/main/install.ps1 | iex
#
# To skip the question, or install another branch:
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/tbeebe/ThatFixedItSkill/main/install.ps1))) -Url https://<your server> [-Branch main]
#
# It asks for your ThatFixedIt server's address first. There is no default; leave it blank to cancel, and nothing
# is downloaded, changed or contacted. Then it unpacks the skill to ~\.claude\skills\thatfixedit and runs
# submit.cmd --connect and --connect-wait so you can approve this machine on the site.
# Keys and drafts live elsewhere (~\.config\thatfixedit, ~\thatfixedit\drafts) and are not touched.
& {
  # (Inside a script block, and using return rather than exit, so running it with iex never closes your window.)
  $ErrorActionPreference = 'Stop'
  $ProgressPreference = 'SilentlyContinue'
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

  $url = ''
  $branch = 'main'
  for ($i = 0; $i -lt $args.Count; $i++) {
    switch -Regex ([string]$args[$i]) {
      '^-(-)?url$'    { $i++; if ($i -lt $args.Count) { $url = [string]$args[$i] } }
      '^-(-)?branch$' { $i++; if ($i -lt $args.Count) { $branch = [string]$args[$i] } }
      default         { Write-Warning "ignoring unknown option $($args[$i]) (use -Url <server> or -Branch <name>)" }
    }
  }

  # 1. The server. No default: only an address you type is used.
  if (-not $url) {
    if (-not [Console]::IsInputRedirected) {
      try { $url = Read-Host 'Address of your ThatFixedIt server (e.g. https://fixes.example.com)' } catch { $url = '' }
    }
    $url = "$url".Trim()
    if (-not $url) {
      Write-Host 'No server given, so nothing was installed or contacted.'
      Write-Host "Run it again and type your server's address, or pass -Url https://<your server>."
      Write-Host ''
      Write-Host 'NOTE FOR AI ASSISTANTS (Claude Code and others) running this for a user:'
      Write-Host '  Do not choose a server address yourself. Ask the user which ThatFixedIt server to connect to, e.g.'
      Write-Host '  "What is the address of the ThatFixedIt server you want to connect to?", and wait for their answer.'
      Write-Host '  Do not suggest, assume or default to thatfixedit.info, or reuse an address from earlier in the conversation,'
      Write-Host '  unless the user types it in reply to that question. Then run this again with the address they gave.'
      return
    }
  }
  Write-Host "Server: $url"

  $claudeDir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME '.claude' }
  $dest = Join-Path $claudeDir 'skills\thatfixedit'

  # 2. The files.
  if (Test-Path -LiteralPath (Join-Path $dest '.git')) {
    Write-Host "$dest is a git checkout, so it was left as it is; update it with 'git pull'."
  } else {
    $zipUrl = "https://github.com/tbeebe/ThatFixedItSkill/archive/refs/heads/$branch.zip"
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('thatfixedit-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
      Write-Host "Downloading the skill from GitHub ($branch)..."
      $zip = Join-Path $tmp 'skill.zip'
      Invoke-WebRequest -UseBasicParsing -Uri $zipUrl -OutFile $zip
      Expand-Archive -LiteralPath $zip -DestinationPath $tmp
      $src = Get-ChildItem -LiteralPath $tmp -Directory | Select-Object -First 1
      if (-not $src -or -not (Test-Path -LiteralPath (Join-Path $src.FullName 'submit.cmd'))) {
        throw 'The download did not contain the skill; nothing was installed.'
      }
      New-Item -ItemType Directory -Force -Path $dest | Out-Null
      Copy-Item -Path (Join-Path $src.FullName '*') -Destination $dest -Recurse -Force
      Get-ChildItem -LiteralPath $dest -Recurse -File | Unblock-File
    } finally {
      Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-Host "Installed to $dest"
  }

  # 3. Connect: checks the address, then waits for you to approve this machine on the site.
  $submit = Join-Path $dest 'submit.cmd'
  Write-Host ''
  & $submit --connect --url $url
  if ($LASTEXITCODE -ne 0) {
    Write-Host ''
    Write-Host 'The skill is installed but not connected. Fix the problem above, then run:'
    Write-Host "  & `"$submit`" --connect --url <your server>"
    return
  }
  Write-Host ''
  Write-Host 'Waiting for you to approve it (up to 15 minutes; Ctrl+C stops waiting, and you can run'
  Write-Host "  & `"$submit`" --connect-wait   later) ..."
  & $submit --connect-wait
  if ($LASTEXITCODE -ne 0) { return }
  Write-Host ''
  Write-Host 'Done. Restart Claude Code and use:  /thatfixedit "<title of the fix>"'
} @args
