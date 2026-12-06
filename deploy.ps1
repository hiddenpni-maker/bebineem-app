# Bebineem v3.0.0 pre-release deployment.
# Windows PowerShell 5.1. Run from any directory.
$ErrorActionPreference = "Stop"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$Tag        = "v3.0.0"
$Branch     = "main"
$AppRoot    = "C:\Users\LENOVO\Downloads\bebineem-app-repo"
$ServerRoot = "C:\Users\LENOVO\Downloads\bebineem-server-repo"
$AppRepo    = "https://github.com/hiddenpni-maker/bebineem-app.git"
$ServerRepo = "https://github.com/hiddenpni-maker/bebineem.git"
$ServerUrl  = "https://bebineem-production.up.railway.app"

function Require-Cmd {
  param([string]$Name, [string]$Hint)
  if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
    throw "$Name not found. $Hint"
  }
}

# Native programs often write harmless progress to stderr. PowerShell 5.1 can
# turn that into a terminating error when ErrorActionPreference is Stop.
function Invoke-Native {
  param(
    [Parameter(Mandatory = $true)][string]$Exe,
    [string[]]$Arguments = @(),
    [switch]$AllowFail,
    [switch]$Quiet
  )

  $oldPreference = $ErrorActionPreference
  $ErrorActionPreference = "Continue"
  $code = 1
  try {
    if ($Quiet) {
      & $Exe @Arguments 2>&1 | Out-Null
    } else {
      & $Exe @Arguments 2>&1 |
        ForEach-Object { Write-Host ("  {0}" -f $_) }
    }
    $code = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $oldPreference
  }

  if (-not $AllowFail -and $code -ne 0) {
    throw "'$Exe $($Arguments -join ' ')' failed with exit code $code"
  }
  return $code
}

function Invoke-Git {
  param(
    [string[]]$Arguments,
    [switch]$AllowFail,
    [switch]$Quiet
  )
  return Invoke-Native `
    -Exe "git" `
    -Arguments $Arguments `
    -AllowFail:$AllowFail `
    -Quiet:$Quiet
}

function Ensure-Repository {
  param([string]$RemoteUrl)

  if (-not (Test-Path ".git")) {
    [void](Invoke-Git -Arguments @("init") -Quiet)
  }

  $originCode = Invoke-Git `
    -Arguments @("remote", "get-url", "origin") `
    -AllowFail `
    -Quiet

  if ($originCode -ne 0) {
    [void](Invoke-Git -Arguments @("remote", "add", "origin", $RemoteUrl) -Quiet)
  } else {
    [void](Invoke-Git -Arguments @("remote", "set-url", "origin", $RemoteUrl) -Quiet)
  }

  $remoteBranch = Invoke-Git `
    -Arguments @(
      "ls-remote",
      "--exit-code",
      "--heads",
      "origin",
      $Branch
    ) `
    -AllowFail `
    -Quiet

  if ($remoteBranch -eq 0) {
    [void](Invoke-Git -Arguments @("fetch", "origin", $Branch))
    [void](Invoke-Git -Arguments @("reset", "--mixed", "origin/$Branch") -Quiet)
  }

  [void](Invoke-Git -Arguments @("branch", "-M", $Branch) -Quiet)
}

function Commit-And-Push {
  param([string]$Message)

  # Never stage removal of an existing remote file.
  [void](Invoke-Git -Arguments @("add", "--ignore-removal", ".") -Quiet)

  $oldPreference = $ErrorActionPreference
  $ErrorActionPreference = "Continue"
  try {
    $pending = (& git status --porcelain 2>&1) -join "`n"
    $statusCode = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $oldPreference
  }
  if ($statusCode -ne 0) {
    throw "git status failed with exit code $statusCode"
  }

  if ([string]::IsNullOrWhiteSpace($pending)) {
    Write-Host "  Nothing new to commit." -ForegroundColor DarkGray
  } else {
    [void](Invoke-Git -Arguments @("commit", "-m", $Message))
  }

  [void](Invoke-Git -Arguments @("push", "-u", "origin", $Branch))
}

function Assert-Contains {
  param(
    [string]$Path,
    [string]$Pattern,
    [string]$Description
  )
  if (-not (Select-String -Path $Path -Pattern $Pattern -Quiet)) {
    throw "Dispose audit failed: $Description ($Path)"
  }
}

Write-Host "== 0/8 Checking paths and tools ==" -ForegroundColor Cyan
if (-not (Test-Path $ServerRoot)) {
  throw "Server folder not found: $ServerRoot"
}
if (-not (Test-Path $AppRoot)) {
  throw "App folder not found: $AppRoot"
}

Require-Cmd "git" "Install Git for Windows."
Require-Cmd "node" "Install Node.js 20."
Require-Cmd "npm" "npm is installed with Node.js."
Require-Cmd "npx" "npx is installed with Node.js."

if (-not (Test-Path (Join-Path $AppRoot "assets\app_icon.png"))) {
  throw "Missing assets\app_icon.png"
}
if (-not (Test-Path (Join-Path $AppRoot "assets\app_icon.ico"))) {
  throw "Missing assets\app_icon.ico"
}

Write-Host "== 1/8 TypeScript build ==" -ForegroundColor Cyan
Push-Location $ServerRoot
try {
  if (Test-Path "package-lock.json") {
    [void](Invoke-Native -Exe "npm" -Arguments @("ci"))
  } else {
    [void](Invoke-Native -Exe "npm" -Arguments @("install"))
  }
  [void](Invoke-Native -Exe "npm" -Arguments @("run", "build"))
  Write-Host "  TypeScript build: PASS" -ForegroundColor Green
} finally {
  Pop-Location
}

Write-Host "== 2/8 Web inline JavaScript syntax ==" -ForegroundColor Cyan
$DocsRoot = Join-Path $AppRoot "docs"
Push-Location $DocsRoot
try {
  $extractScript = @"
const fs=require('fs');
const h=fs.readFileSync('index.html','utf8');
const blocks=[...h.matchAll(/<script(?:\s[^>]*)?>([\s\S]*?)<\/script>/g)]
  .filter(x=>!/src=/.test(x[0]))
  .map(x=>x[1])
  .join('\n;\n');
fs.writeFileSync('_check.js',blocks);
"@
  [void](Invoke-Native -Exe "node" -Arguments @("-e", $extractScript))
  [void](Invoke-Native -Exe "node" -Arguments @("--check", "_check.js"))
  Write-Host "  node --check: PASS" -ForegroundColor Green
} finally {
  if (Test-Path "_check.js") {
    Remove-Item "_check.js" -Force
  }
  Pop-Location
}

Write-Host "== 3/8 Workflow YAML and signing-policy check ==" -ForegroundColor Cyan
$Workflow = Join-Path $AppRoot ".github\workflows\main.yml"
if (-not (Test-Path $Workflow)) {
  throw "Workflow not found: $Workflow"
}

$yamlCheck = @"
const fs=require('fs');
const YAML=require('yaml');
const text=fs.readFileSync(process.argv[1],'utf8');
YAML.parse(text);
console.log('YAML syntax: PASS');
"@
[void](Invoke-Native `
  -Exe "npx" `
  -Arguments @(
    "--yes",
    "-p",
    "yaml",
    "node",
    "-e",
    $yamlCheck,
    $Workflow
  ))

$badSecretIf = Select-String `
  -Path $Workflow `
  -Pattern '^\s+if:\s+.*secrets\.'
if ($badSecretIf) {
  throw "Workflow contains secrets.* in a step-level if expression."
}
Write-Host "  secrets.* in step-level if: 0" -ForegroundColor Green

Write-Host "== 4/8 Flutter analyze and tests ==" -ForegroundColor Cyan
if (Get-Command "flutter" -ErrorAction SilentlyContinue) {
  Push-Location (Join-Path $AppRoot "app")
  try {
    [void](Invoke-Native -Exe "flutter" -Arguments @("pub", "get"))
    [void](Invoke-Native `
      -Exe "flutter" `
      -Arguments @(
        "analyze",
        "--no-fatal-infos",
        "--no-fatal-warnings"
      ))
    [void](Invoke-Native -Exe "flutter" -Arguments @("test"))
    Write-Host "  Flutter analyze and tests: PASS" -ForegroundColor Green
  } finally {
    Pop-Location
  }
} else {
  Write-Host `
    "  Flutter is not installed locally; GitHub Actions will run analyze and tests." `
    -ForegroundColor Yellow
}

Write-Host "== 5/8 Resource-disposal audit ==" -ForegroundColor Cyan
$RoomFile = Join-Path $AppRoot "app\lib\screens\room_screen.dart"
$ChatFile = Join-Path $AppRoot "app\lib\widgets\chat_panel.dart"
$PlayerFile = Join-Path $AppRoot "app\lib\widgets\bebineem_player.dart"
$HomeFile = Join-Path $AppRoot "app\lib\screens\home_screen.dart"
$SocketFile = Join-Path $AppRoot "app\lib\core\socket_service.dart"

Assert-Contains $RoomFile '_stateSub\?\.cancel\(\)' "Room state subscription"
Assert-Contains $RoomFile '_chatSub\?\.cancel\(\)' "Room chat subscription"
Assert-Contains $RoomFile '_syncSub\?\.cancel\(\)' "Room sync subscription"
Assert-Contains $RoomFile '_eventSub\?\.cancel\(\)' "Room event subscription"
Assert-Contains $RoomFile '_pttSub\?\.cancel\(\)' "Room PTT subscription"
Assert-Contains $RoomFile '_micSub\?\.cancel\(\)' "Room microphone subscription"
Assert-Contains $RoomFile '_playingSub\?\.cancel\(\)' "Player playing subscription"
Assert-Contains $RoomFile '_bufferingSub\?\.cancel\(\)' "Buffering subscription"
Assert-Contains $RoomFile '_voiceDoneSub\?\.cancel\(\)' "Voice completion subscription"
Assert-Contains $RoomFile '_countdownTimer\?\.cancel\(\)' "Countdown timer"
Assert-Contains $RoomFile '_micClockTimer\?\.cancel\(\)' "Microphone clock timer"
Assert-Contains $RoomFile '_voiceRecorder\.dispose\(\)' "Room AudioRecorder"
Assert-Contains $RoomFile '_voicePlayer\.dispose\(\)' "Room voice Player"
Assert-Contains $RoomFile '_player\.dispose\(\)' "Room video Player"

Assert-Contains $ChatFile '_completedSub\?\.cancel\(\)' "Chat completion subscription"
Assert-Contains $ChatFile '_noteTimer\?\.cancel\(\)' "Chat voice-note timer"
Assert-Contains $ChatFile '_input\.dispose\(\)' "Chat TextEditingController"
Assert-Contains $ChatFile '_scroll\.dispose\(\)' "Chat ScrollController"
Assert-Contains $ChatFile '_voicePlayer\.dispose\(\)' "Chat Player"
Assert-Contains $ChatFile '_noteRecorder\.dispose\(\)' "Chat AudioRecorder"

Assert-Contains $PlayerFile '_posSub\?\.cancel\(\)' "Position subscription"
Assert-Contains $PlayerFile '_durSub\?\.cancel\(\)' "Duration subscription"
Assert-Contains $PlayerFile '_playSub\?\.cancel\(\)' "Playing subscription"
Assert-Contains $PlayerFile '_hideTimer\?\.cancel\(\)' "Controls timer"

Assert-Contains $HomeFile '_eventSub\?\.cancel\(\)' "Home event subscription"
Assert-Contains $HomeFile '_pendingTimer\?\.cancel\(\)' "Pending timer"
Assert-Contains $HomeFile '_nameCtrl\.dispose\(\)' "Name controller"
Assert-Contains $HomeFile '_codeCtrl\.dispose\(\)' "Code controller"
Assert-Contains $HomeFile '_socket\.dispose\(\)' "Socket service owner"

Assert-Contains $SocketFile '_calibrationTimer\?\.cancel\(\)' "Calibration timer"
Assert-Contains $SocketFile '_socket\?\.dispose\(\)' "Socket.IO client"
Assert-Contains $SocketFile '_state\.close\(\)' "State controller"
Assert-Contains $SocketFile '_chat\.close\(\)' "Chat controller"
Assert-Contains $SocketFile '_syncUpdate\.close\(\)' "Sync controller"
Assert-Contains $SocketFile '_events\.close\(\)' "Event controller"
Assert-Contains $SocketFile '_voicePtt\.close\(\)' "PTT controller"
Write-Host "  Dispose audit: PASS" -ForegroundColor Green

Write-Host "== 6/8 Push server repository ==" -ForegroundColor Cyan
Push-Location $ServerRoot
try {
  Ensure-Repository -RemoteUrl $ServerRepo
  Commit-And-Push -Message "Bebineem server $Tag"
} finally {
  Pop-Location
}

Write-Host "  Waiting 60 seconds for Railway..." -ForegroundColor Yellow
Start-Sleep -Seconds 60

try {
  $health = Invoke-RestMethod `
    -Uri "$ServerUrl/health" `
    -TimeoutSec 20
  if (-not $health.ok) {
    throw "Health response did not contain ok=true"
  }
  Write-Host `
    ("  Railway health: PASS; rooms={0}; uptime={1}s" -f `
      $health.rooms, $health.uptime) `
    -ForegroundColor Green
} catch {
  Write-Host `
    "  Railway health check failed. Inspect Railway logs before release." `
    -ForegroundColor Red
  $answer = Read-Host "  Continue anyway? Type YES to continue"
  if ($answer -ne "YES") {
    throw "Stopped before pushing the app release."
  }
}

Write-Host "== 7/8 Push app and web repository ==" -ForegroundColor Cyan
Push-Location $AppRoot
try {
  Ensure-Repository -RemoteUrl $AppRepo
  Commit-And-Push -Message "Bebineem $Tag pre-release"
} finally {
  Pop-Location
}

Write-Host "== 8/8 Create release tag ==" -ForegroundColor Cyan
Push-Location $AppRoot
try {
  $oldPreference = $ErrorActionPreference
  $ErrorActionPreference = "Continue"
  try {
    $localTag = (& git tag -l $Tag 2>&1) -join ""
    $localTagCode = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $oldPreference
  }
  if ($localTagCode -ne 0) {
    throw "Could not inspect local Git tags."
  }

  $remoteTagCode = Invoke-Git `
    -Arguments @(
      "ls-remote",
      "--exit-code",
      "--tags",
      "origin",
      "refs/tags/$Tag"
    ) `
    -AllowFail `
    -Quiet

  if (-not [string]::IsNullOrWhiteSpace($localTag)) {
    [void](Invoke-Git -Arguments @("tag", "-d", $Tag) -Quiet)
  }
  if ($remoteTagCode -eq 0) {
    [void](Invoke-Git `
      -Arguments @("push", "origin", ":refs/tags/$Tag") `
      -Quiet)
  }

  [void](Invoke-Git `
    -Arguments @("tag", "-a", $Tag, "-m", "Bebineem $Tag pre-release") `
    -Quiet)
  [void](Invoke-Git -Arguments @("push", "origin", $Tag))
} finally {
  Pop-Location
}

Write-Host ""
Write-Host "Deployment submitted successfully." -ForegroundColor Green
Write-Host "Actions: https://github.com/hiddenpni-maker/bebineem-app/actions"
Write-Host "Release: https://github.com/hiddenpni-maker/bebineem-app/releases/tag/$Tag"
Write-Host "Web:     https://hiddenpni-maker.github.io/bebineem-app/"
Write-Host ""
Write-Host `
  "After testing, open the GitHub release, click Edit, clear 'Set as a pre-release', and save." `
  -ForegroundColor Yellow