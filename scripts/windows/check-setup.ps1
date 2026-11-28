<#
.SYNOPSIS
  Checks that this Windows 11 PC can build and run CLAT Pacer, then optionally
  runs it.

.DESCRIPTION
  Building the Windows app needs four things beyond the repo itself:
    1. The Flutter SDK on PATH.
    2. Visual Studio 2022 (Community is fine) with the
       "Desktop development with C++" workload.
    3. The "C++ ATL for latest build tools" component. flutter_secure_storage
       (which keeps the Sarvam API key in Windows Credential Manager) includes
       <atlstr.h>, and the build fails with "Cannot open include file:
       'atlstr.h'" without it.
    4. Windows Developer Mode, so Flutter can create the symlinks it uses for
       plugins ("Building with plugins requires symlink support").

  Each check prints what to do if it fails. Nothing is installed or changed.

.PARAMETER Run
  After the checks pass, start the app with `flutter run -d windows`.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\windows\check-setup.ps1
  powershell -ExecutionPolicy Bypass -File scripts\windows\check-setup.ps1 -Run
#>
param([switch]$Run)

$ErrorActionPreference = 'Stop'
$ok = $true

function Pass($msg) { Write-Host "[ OK ] $msg" -ForegroundColor Green }
function Fail($msg, $fix) {
  Write-Host "[FAIL] $msg" -ForegroundColor Red
  Write-Host "       $fix" -ForegroundColor Yellow
  $script:ok = $false
}

# 1. Flutter
$flutter = Get-Command flutter -ErrorAction SilentlyContinue
if ($flutter) {
  $ver = (& flutter --version 2>&1 | Where-Object { "$_".Trim() } | Select-Object -First 1)
  Pass "Flutter found: $ver"
} else {
  Fail 'Flutter is not on PATH.' `
    'Install it from https://docs.flutter.dev/get-started/install/windows/desktop and reopen PowerShell.'
}

# 2 + 3. Visual Studio C++ workload and ATL
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (-not (Test-Path $vswhere)) {
  Fail 'Visual Studio 2022 is not installed.' `
    'Install Visual Studio 2022 Community with the "Desktop development with C++" workload and the "C++ ATL for latest build tools" component.'
} else {
  $cpp = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Workload.NativeDesktop -property displayName
  if ($cpp) { Pass "C++ desktop workload: $cpp" } else {
    Fail 'Visual Studio is missing the "Desktop development with C++" workload.' `
      'Open Visual Studio Installer > Modify > tick "Desktop development with C++".'
  }
  $atl = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.ATL -property displayName
  if ($atl) { Pass 'C++ ATL component installed' } else {
    Fail 'Visual Studio is missing the "C++ ATL for latest build tools" component (needed for atlstr.h).' `
      'Open Visual Studio Installer > Modify > Individual components > tick "C++ ATL for latest v143 build tools (x86 & x64)".'
  }
}

# 4. Developer Mode (symlinks for plugins)
$devKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
$dev = (Get-ItemProperty -Path $devKey -Name AllowDevelopmentWithoutDevLicense -ErrorAction SilentlyContinue).AllowDevelopmentWithoutDevLicense
if ($dev -eq 1) { Pass 'Developer Mode is on' } else {
  Fail 'Developer Mode is off, so Flutter cannot create plugin symlinks.' `
    'Run "start ms-settings:developers" and turn on Developer Mode.'
}

if (-not $ok) {
  Write-Host "`nFix the items above, then run this script again." -ForegroundColor Yellow
  exit 1
}

Write-Host "`nThis PC is ready to build CLAT Pacer for Windows." -ForegroundColor Green
if ($Run) {
  Set-Location (Join-Path $PSScriptRoot '..\..')
  flutter pub get
  flutter run -d windows
}
