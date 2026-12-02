# Install or update the ThatFixedIt skill for Claude Code on Windows. Needs nothing beyond Windows itself
# (no git). Run it in PowerShell:
#
#   irm https://raw.githubusercontent.com/tbeebe/ThatFixedItSkill/main/install.ps1 | iex
#
# It downloads the repository as a zip and unpacks it to ~\.claude\skills\thatfixedit.
# Keys and drafts live elsewhere (~\.config\thatfixedit, ~\thatfixedit\drafts) and are not touched.
& {
  $ErrorActionPreference = 'Stop'
  $ProgressPreference = 'SilentlyContinue'
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

  $zipUrl = 'https://github.com/tbeebe/ThatFixedItSkill/archive/refs/heads/main.zip'
  $claudeDir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME '.claude' }
  $dest = Join-Path $claudeDir 'skills\thatfixedit'

  if (Test-Path -LiteralPath (Join-Path $dest '.git')) {
    Write-Host "$dest is a git checkout; update it with 'git pull' instead. Nothing was changed."
    return
  }

  $tmp = Join-Path ([IO.Path]::GetTempPath()) ('thatfixedit-' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $tmp | Out-Null
  try {
    Write-Host 'Downloading the skill from GitHub...'
    $zip = Join-Path $tmp 'skill.zip'
    Invoke-WebRequest -UseBasicParsing -Uri $zipUrl -OutFile $zip
    Expand-Archive -LiteralPath $zip -DestinationPath $tmp
    $src = Get-ChildItem -LiteralPath $tmp -Directory | Select-Object -First 1
    if (-not $src -or -not (Test-Path -LiteralPath (Join-Path $src.FullName 'SKILL.md'))) {
      throw 'The download did not contain SKILL.md; nothing was installed.'
    }
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    Copy-Item -Path (Join-Path $src.FullName '*') -Destination $dest -Recurse -Force
    Get-ChildItem -LiteralPath $dest -Recurse -File | Unblock-File
  } finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
  }

  Write-Host ''
  Write-Host "Installed to $dest"
  Write-Host ''
  Write-Host 'Next, connect it to your thatfixedit.info account (prints a link and a code to approve):'
  Write-Host ''
  Write-Host "  & `"$dest\submit.cmd`" --connect"
  Write-Host "  & `"$dest\submit.cmd`" --connect-wait"
  Write-Host ''
  Write-Host 'Then restart Claude Code and use:  /thatfixedit "<title of the fix>"'
}
