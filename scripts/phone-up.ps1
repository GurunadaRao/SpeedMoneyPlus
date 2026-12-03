# Run after every USB (re)connect: restores the port forwards the apps need.
# Optional: .\scripts\phone-up.ps1 -Install   (also installs the three built debug APKs)
param([switch]$Install)
$root = Split-Path $PSScriptRoot -Parent
adb devices
if (-not (adb devices | Select-String "`tdevice$")) { Write-Host "No phone: check cable, USB debugging, accept the prompt." -ForegroundColor Red; exit 1 }
foreach ($p in 8860, 9199, 8180) { adb reverse "tcp:$p" "tcp:$p" | Out-Null }
adb reverse --list
if ($Install) {
  foreach ($a in 'customer', 'agent', 'admin') { adb install -r "$root\$a\build\app\outputs\flutter-apk\app-debug.apk" }
}
Write-Host "Ports forwarded. Open the apps on the phone." -ForegroundColor Green
