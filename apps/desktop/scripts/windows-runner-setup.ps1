# Yorin desktop: makes this Windows PC a GitHub self-hosted runner (label "yorin-win") for desktop releases.
# Run in an ADMIN PowerShell from the folder with this file:
#   Set-ExecutionPolicy -Scope Process Bypass; .\windows-runner-setup.ps1
# You paste the registration token from GitHub when asked; it is never stored in the repo.

$ErrorActionPreference = "Stop"
# Windows PowerShell's download progress bar makes Invoke-WebRequest extremely slow.
$ProgressPreference = "SilentlyContinue"
$Dir = "C:\actions-runner-yorin"
$RepoUrl = "https://github.com/yorinapp/yorin"

function Install($id, $extra = "") {
  Write-Host "   - $id"
  if ($extra) { winget install --id $id -e --accept-source-agreements --accept-package-agreements --override $extra }
  else { winget install --id $id -e --accept-source-agreements --accept-package-agreements }
}

Write-Host "1/5  Installing the build tools (this takes a while)"
Install "Microsoft.VisualStudio.2022.BuildTools" "--quiet --wait --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"
Install "Rustlang.Rustup"
Install "OpenJS.NodeJS"
Install "Git.Git"
Install "7zip.7zip"
Install "NASM.NASM"           # aws-lc-sys (crypto) needs an assembler on Windows
$env:Path = [System.Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path", "User")
rustup default stable
rustup target add x86_64-pc-windows-msvc
corepack enable
# The release script unpacks libmpv with 7z: make sure the service can find it.
# Git's bash must come before System32's WSL bash.exe; 7-Zip and NASM must be on the service's PATH.
[System.Environment]::SetEnvironmentVariable("Path", "C:\Program Files\Git\bin;" + [System.Environment]::GetEnvironmentVariable("Path", "Machine") + ";C:\Program Files\7-Zip;C:\Program Files\NASM", "Machine")

Write-Host "2/5  Downloading the GitHub runner"
New-Item -ItemType Directory -Force -Path $Dir | Out-Null
Set-Location $Dir
if (-not (Test-Path ".\config.cmd")) {
  $ver = (Invoke-RestMethod "https://api.github.com/repos/actions/runner/releases/latest").tag_name.TrimStart("v")
  Invoke-WebRequest -Uri "https://github.com/actions/runner/releases/download/v$ver/actions-runner-win-x64-$ver.zip" -OutFile runner.zip
  Expand-Archive runner.zip -DestinationPath . -Force
  Remove-Item runner.zip
}

Write-Host "3/5  Registering it with GitHub"
Write-Host "     On GitHub: yorinapp/yorin > Settings > Actions > Runners > New self-hosted runner > Windows."
Write-Host "     Copy ONLY the token from the './config.cmd --url ... --token XXXX' line."
# A hidden prompt keeps only the first pasted character in Windows PowerShell, so this one is visible.
$token = (Read-Host "     Paste the token and press Enter").Trim()
if ($token.Length -lt 20) { Write-Host "That token looks too short ($($token.Length) characters). Copy the value after --token and run this again."; exit 1 }

Write-Host "4/5  Configuring it as a Windows service (runs without you logged in)"
.\config.cmd --unattended --url $RepoUrl --token $token --name "$env:COMPUTERNAME-yorin" --labels yorin-win --work _work --replace --runasservice
$code = $LASTEXITCODE
Remove-Variable token
if ($code -ne 0) { Write-Host "Registration failed (token wrong or expired). Get a fresh token and run this again."; exit 1 }

Write-Host "5/5  Done"
Write-Host "On GitHub (Settings > Actions > Runners) this PC should show as Idle with the label yorin-win."
Write-Host "If a build can't find cargo or node, restart the service once: Restart-Service 'actions.runner.*'"
