<#
  TSW5 VR launcher - prototype skeleton, UNTESTED.

  Goal: one double-click starts SteamVR, Train Sim World 5 and UEVR with the
  hand-control script, with nothing to set up by hand. This script is the
  first version of that; it will later be wrapped into a single .exe.

  Steps:
    1. Make sure UEVR is on disk. UEVR's license is "All rights reserved", so we
       do not ship it. On first run we download the official release from
       praydog's GitHub to the user's own PC instead.
    2. Copy our UEVR profile (config, Lua script, bridge plugin) into UEVR's
       per-game folder.
    3. Start SteamVR, then TSW5 with -HTTPAPI.
    4. Wait for the game process and inject UEVR.
#>

param(
    [string]$UevrDir = "$env:LOCALAPPDATA\TSW5VR\UEVR",
    [switch]$SkipSteamVR
)

$ErrorActionPreference = "Stop"
$GameExe     = "TS2Prototype-Win64-Shipping"   # TSW5 shipping process name
$TswAppId    = 2967990                         # Train Sim World 5 on Steam
$SteamVRId   = 250820                          # SteamVR on Steam
$ProfileDir  = Join-Path $env:APPDATA "UnrealVRMod\$GameExe"
$RepoRoot    = Split-Path -Parent $PSScriptRoot

# --- 1. UEVR ------------------------------------------------------------------
$Injector = Join-Path $UevrDir "UEVRInjector.exe"
if (-not (Test-Path $Injector)) {
    Write-Host "UEVR not found. Downloading the official release from github.com/praydog/UEVR ..."
    # TODO: pin a tested release instead of 'latest', and verify its hash.
    $rel   = Invoke-RestMethod "https://api.github.com/repos/praydog/UEVR/releases/latest"
    $asset = $rel.assets | Where-Object { $_.name -like "*.zip" } | Select-Object -First 1
    if (-not $asset) { throw "Could not find a UEVR release zip." }
    $zip = Join-Path $env:TEMP $asset.name
    Invoke-WebRequest $asset.browser_download_url -OutFile $zip
    New-Item -ItemType Directory -Force $UevrDir | Out-Null
    Expand-Archive $zip -DestinationPath $UevrDir -Force
}

# --- 2. Profile ---------------------------------------------------------------
New-Item -ItemType Directory -Force (Join-Path $ProfileDir "scripts") | Out-Null
New-Item -ItemType Directory -Force (Join-Path $ProfileDir "plugins") | Out-Null
Copy-Item (Join-Path $RepoRoot "uevr\scripts\*.lua") (Join-Path $ProfileDir "scripts") -Force
# The bridge DLL: either downloaded from the build page into bin\, or built locally.
$bridge = @(
    (Join-Path $RepoRoot "bin\tsw_bridge.dll"),
    (Join-Path $RepoRoot "bridge\build\Release\tsw_bridge.dll")
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($bridge) {
    Copy-Item $bridge (Join-Path $ProfileDir "plugins") -Force
} else {
    Write-Warning "tsw_bridge.dll not found in bin\. Hands will show, but levers and buttons will not move. See README step 3."
}
# TODO: ship a tested config.txt (OpenVR runtime, rendering method, UObjectHook
# "Enabled at Startup") once someone has tuned it in game.

# --- 3. SteamVR, then the game ------------------------------------------------
if (-not $SkipSteamVR -and -not (Get-Process vrserver -ErrorAction SilentlyContinue)) {
    Start-Process "steam://rungameid/$SteamVRId"
    Start-Sleep -Seconds 10
}
# steam://run/<appid>//<args>/ passes launch arguments to the game.
Start-Process "steam://run/$TswAppId//-HTTPAPI/"

# --- 4. Wait and inject ------------------------------------------------------
Write-Host "Waiting for $GameExe ..."
$proc = $null
for ($i = 0; $i -lt 180 -and -not $proc; $i++) {
    Start-Sleep -Seconds 1
    $proc = Get-Process $GameExe -ErrorAction SilentlyContinue | Select-Object -First 1
}
if (-not $proc) { throw "TSW5 did not start within 3 minutes." }

# Let the game reach its main menu before injecting.
Start-Sleep -Seconds 20

# TODO(confirm): UEVR's documented flow is the UEVRInjector GUI (pick process,
# pick OpenVR, Inject). Confirm in the injector source whether it accepts a
# command line to attach by process name. If not, replace this with our own
# small injector that loads the same DLLs in the same order as the frontend.
Start-Process $Injector -ArgumentList "--attach=$GameExe.exe"
Write-Host "Started UEVR. If it shows its window, pick $GameExe, choose OpenVR and press Inject."
