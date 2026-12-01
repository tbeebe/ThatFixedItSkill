# Install the /thatfixedit skill for Claude Code on Windows, then connect it to your ThatFixedIt server.
# Needs only the PowerShell that comes with Windows: no git, jq, curl or bash.
#
# From a copy of this repository:
#   powershell -NoProfile -ExecutionPolicy Bypass -File install.ps1 [-Url https://<your server>] [-Branch main]
# Or without one, in PowerShell:
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/tbeebe/ThatFixedItSkill/main/install.ps1)))
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/tbeebe/ThatFixedItSkill/main/install.ps1))) -Url https://<your server>
#
# It asks for your server's address first (there is no default; leave it blank to cancel), copies the skill to
# ~\.claude\skills\thatfixedit, then runs submit.ps1 --connect and --connect-wait so you can approve this machine
# on the site. Nothing is changed and no ThatFixedIt server is contacted until you give an address.
param(
  [string]$Url = '',
  [string]$Branch = 'main'
)
$ErrorActionPreference = 'Stop'
# Uses return, not exit, so running it through the one-line command never closes your PowerShell window.
$Repo = 'tbeebe/ThatFixedItSkill'
$Dest = Join-Path $HOME '.claude\skills\thatfixedit'
$Files = @('SKILL.md', 'README.md', 'submit.sh', 'mcp-headers.sh', 'submit.ps1', 'mcp-headers.ps1')
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

# 1. Ask for the server. No default: only an address you type is used.
if (-not $Url) {
  if (-not [Console]::IsInputRedirected) {
    $Url = Read-Host 'Address of your ThatFixedIt server (e.g. https://fixes.example.com)'
  }
  if (-not $Url) {
    [Console]::Error.WriteLine('No server given, so nothing was installed or contacted.')
    [Console]::Error.WriteLine('Run it again and type your server''s address, or pass -Url https://<your server>.')
    return
  }
}

# 2. Get the files: from this copy of the repository if that's where we're running, else from GitHub.
$src = $null
$tmp = $null
if ($PSCommandPath) {
  $here = Split-Path -Parent $PSCommandPath
  if ((Test-Path (Join-Path $here 'submit.ps1')) -and (Test-Path (Join-Path $here 'SKILL.md'))) { $src = $here }
}
try {
  if (-not $src) {
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('thatfixedit-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    $zip = Join-Path $tmp 'skill.zip'
    Write-Host "downloading the skill ($Repo, branch $Branch) ..."
    Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/$Repo/archive/refs/heads/$Branch.zip" -OutFile $zip
    Expand-Archive -Path $zip -DestinationPath $tmp -Force
    $src = (Get-ChildItem -Path $tmp -Directory | Select-Object -First 1).FullName
    if (-not $src -or -not (Test-Path (Join-Path $src 'submit.ps1'))) { throw "the download doesn't contain the skill" }
  }

  # 3. Install it.
  New-Item -ItemType Directory -Force -Path $Dest | Out-Null
  $same = (Resolve-Path $Dest).ProviderPath.TrimEnd('\') -eq (Resolve-Path $src).ProviderPath.TrimEnd('\')
  if ($same) {
    Write-Host "the skill is already in $Dest (running from there)"
  } elseif (Test-Path (Join-Path $Dest '.git')) {
    if (Get-Command git -ErrorAction SilentlyContinue) {
      Write-Host "$Dest is a git checkout; updating it with git pull instead of copying over it"
      & git -C $Dest pull --ff-only
      if ($LASTEXITCODE -ne 0) { throw 'git pull failed' }
    } else {
      throw "$Dest is a git checkout but git isn't installed; update it with git, or delete the folder and run this again"
    }
  } else {
    foreach ($f in $Files) {
      $from = Join-Path $src $f
      if (Test-Path $from) { Copy-Item -LiteralPath $from -Destination (Join-Path $Dest $f) -Force }
    }
    Write-Host "installed the skill in $Dest"
  }
  # Files downloaded from the internet are marked as such and PowerShell may refuse to run them.
  Get-ChildItem -Path $Dest -File | Unblock-File -ErrorAction SilentlyContinue
} finally {
  if ($tmp -and (Test-Path $tmp)) { Remove-Item -Recurse -Force $tmp }
}

# 4. Connect to the server (checks the address, then waits for you to approve this machine on the site).
$submit = Join-Path $Dest 'submit.ps1'
$ps = (Get-Process -Id $PID).Path   # the same PowerShell that's running this
& $ps -NoProfile -ExecutionPolicy Bypass -File $submit --connect --url $Url
if ($LASTEXITCODE -ne 0) { return }
Write-Host ''
Write-Host "Waiting for you to approve it (up to 15 minutes; Ctrl+C to stop and run '$submit --connect-wait' later) ..."
& $ps -NoProfile -ExecutionPolicy Bypass -File $submit --connect-wait
if ($LASTEXITCODE -ne 0) { return }
Write-Host ''
Write-Host 'Done. Start a new Claude Code session and use /thatfixedit.'
