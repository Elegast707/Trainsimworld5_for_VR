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
    [switch]$SkipSteamVR,
    # Play in VR with hand tracking, but spawn no gloves (for when the gloves crash the game).
    [switch]$SafeMode
)

$ErrorActionPreference = "Stop"
$GameExe     = "TrainSimWorld"                 # TSW5 process name (WindowsNoEditor\TrainSimWorld.exe), confirmed by a user install
$TswAppId    = 2967990                         # Train Sim World 5 on Steam
$SteamVRId   = 250820                          # SteamVR on Steam
$ProfileDir  = Join-Path $env:APPDATA "UnrealVRMod\$GameExe"
$RepoRoot    = Split-Path -Parent $PSScriptRoot

# --- 0. Find the game on disk -------------------------------------------------
# Read Steam's library list to find where TSW5 is installed, then find the real
# "*-Shipping.exe" in it. Its name is the process UEVR must attach to, and the
# name of UEVR's profile folder.
function Find-TswInstall {
    $steam = $null
    foreach ($key in "HKCU:\Software\Valve\Steam", "HKLM:\SOFTWARE\WOW6432Node\Valve\Steam") {
        $v = Get-ItemProperty $key -ErrorAction SilentlyContinue
        if ($v -and $v.SteamPath)   { $steam = $v.SteamPath; break }
        if ($v -and $v.InstallPath) { $steam = $v.InstallPath; break }
    }
    if (-not $steam) { return $null }
    $libs = @($steam)
    $vdf = Join-Path $steam "steamapps\libraryfolders.vdf"
    if (Test-Path $vdf) {
        Select-String -Path $vdf -Pattern '"path"\s+"([^"]+)"' | ForEach-Object {
            $libs += $_.Matches[0].Groups[1].Value -replace '\\\\', '\'
        }
    }
    foreach ($lib in ($libs | Select-Object -Unique)) {
        $acf = Join-Path $lib "steamapps\appmanifest_$TswAppId.acf"
        if (Test-Path $acf) {
            $m = Select-String -Path $acf -Pattern '"installdir"\s+"([^"]+)"' | Select-Object -First 1
            if ($m) { return Join-Path $lib ("steamapps\common\" + $m.Matches[0].Groups[1].Value) }
        }
    }
    return $null
}

$GameDir = Find-TswInstall
if ($GameDir) {
    Write-Host "Found Train Sim World 5 in $GameDir"
    # Older UE games ship WindowsNoEditor\<Project>\Binaries\Win64\*-Shipping.exe
    # behind a small starter exe. TSW5 runs WindowsNoEditor\TrainSimWorld.exe.
    # Prefer a *-Shipping.exe if there is one, else TrainSimWorld.exe.
    $exe = Get-ChildItem $GameDir -Recurse -Filter "*-Shipping.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $exe) {
        $exe = Get-ChildItem $GameDir -Recurse -Filter "TrainSimWorld*.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
    }
    if ($exe) {
        $GameExe = $exe.BaseName
        $ProfileDir = Join-Path $env:APPDATA "UnrealVRMod\$GameExe"
        Write-Host "Game executable: $($exe.FullName)"
    } else {
        Write-Warning "No game exe found under $GameDir; assuming $GameExe.exe"
    }
} else {
    Write-Warning "Could not find TSW5 through Steam's library list; assuming $GameExe.exe"
}

# --- 1. UEVR ------------------------------------------------------------------
function Find-Injector {
    Get-ChildItem $UevrDir -Recurse -Filter "UEVRInjector.exe" -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
}
# Use exactly the UEVR build named in uevr\UEVR_VERSION. The bridge plugin is
# compiled for that build; a different UEVR version rejects it.
$UevrTag = (Get-Content (Join-Path $RepoRoot "uevr\UEVR_VERSION") | Where-Object { $_ -and -not $_.StartsWith('#') })[0].Trim()
$Marker  = Join-Path $UevrDir "tsw5vr_uevr_version.txt"
$Injector = Find-Injector
$have = if (Test-Path $Marker) { (Get-Content $Marker -Raw).Trim() } else { "" }
if (-not $Injector -or $have -ne $UevrTag) {
    if ($Injector) { Write-Host "Replacing UEVR ($have) with the tested build $UevrTag ..." }
    else           { Write-Host "Downloading UEVR $UevrTag from github.com/praydog/UEVR-nightly ..." }
    $url = "https://github.com/praydog/UEVR-nightly/releases/download/$UevrTag/UEVR.zip"
    $zip = Join-Path $env:TEMP "UEVR-$UevrTag.zip"
    Invoke-WebRequest $url -OutFile $zip
    if (Test-Path $UevrDir) { Remove-Item $UevrDir -Recurse -Force }
    New-Item -ItemType Directory -Force $UevrDir | Out-Null
    Expand-Archive $zip -DestinationPath $UevrDir -Force
    Set-Content $Marker $UevrTag
    $Injector = Find-Injector
    if (-not $Injector) { throw "UEVRInjector.exe not found after unpacking UEVR into $UevrDir." }
}
Write-Host "UEVR: $Injector"

# --- 2. Profile ---------------------------------------------------------------
New-Item -ItemType Directory -Force (Join-Path $ProfileDir "scripts") | Out-Null
New-Item -ItemType Directory -Force (Join-Path $ProfileDir "plugins") | Out-Null
Copy-Item (Join-Path $RepoRoot "uevr\scripts\*.lua") (Join-Path $ProfileDir "scripts") -Force
# Start each run with a fresh log; keep the previous one as tsw_hands_log.old.txt.
$logFile = Join-Path $ProfileDir "tsw_hands_log.txt"
if (Test-Path $logFile) { Move-Item $logFile (Join-Path $ProfileDir "tsw_hands_log.old.txt") -Force }
$installedScript = Join-Path $ProfileDir "scripts\tsw_hands.lua"
if ($SafeMode) {
    Write-Host "SAFE MODE: gloves are turned off."
    (Get-Content $installedScript -Raw) -replace 'gloves = true,', 'gloves = false,' | Set-Content $installedScript -NoNewline
}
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

# Self-check: show exactly what is installed where, and stop if the hand
# script is missing, since nothing would work without it.
Write-Host "UEVR profile folder: $ProfileDir"
$need = @("scripts\tsw_hands.lua", "plugins\tsw_bridge.dll")
foreach ($rel in $need) {
    $f = Join-Path $ProfileDir $rel
    if (Test-Path $f) {
        $item = Get-Item $f
        Write-Host ("  OK       {0}  ({1:N0} bytes, {2})" -f $rel, $item.Length, $item.LastWriteTime)
    } else {
        Write-Host "  MISSING  $rel"
    }
}
if (-not (Test-Path (Join-Path $ProfileDir "scripts\tsw_hands.lua"))) {
    throw "The hand script was not installed. Check that the mod folder contains uevr\scripts\tsw_hands.lua."
}

# --- 3. SteamVR, then the game ------------------------------------------------
if (-not $SkipSteamVR -and -not (Get-Process vrserver -ErrorAction SilentlyContinue)) {
    Start-Process "steam://rungameid/$SteamVRId"
    Start-Sleep -Seconds 10
}
# steam://run/<appid>//<args>/ passes launch arguments to the game.
Start-Process "steam://run/$TswAppId//-HTTPAPI/"

# --- 4. Wait and inject ------------------------------------------------------
# Match the game by its exe name first. Otherwise take, in this order: a
# *-Shipping process, a TrainSimWorld* process, or any process started from
# the TSW5 folder.
function Find-GameProcess {
    $p = Get-Process -Name $GameExe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($p) { return $p }
    $all = Get-Process -ErrorAction SilentlyContinue
    $inGameDir = { param($x) $GameDir -and $x.Path -and $x.Path.StartsWith($GameDir, [StringComparison]::OrdinalIgnoreCase) }
    $p = $all | Where-Object { $_.ProcessName -like "*-Shipping" -and ((& $inGameDir $_) -or $_.ProcessName -like "TS2Prototype*") } | Select-Object -First 1
    if ($p) { return $p }
    $p = $all | Where-Object { $_.ProcessName -like "TrainSimWorld*" } | Select-Object -First 1
    if ($p) { return $p }
    $all | Where-Object { & $inGameDir $_ } | Select-Object -First 1
}

function Show-Candidates {
    $c = Get-Process -ErrorAction SilentlyContinue |
        Where-Object { $_.ProcessName -match "Shipping|Train|TS2|TSW" } |
        Select-Object -ExpandProperty ProcessName -Unique
    if ($c) { Write-Host ("  Game-like processes running now: " + ($c -join ", ")) }
    else    { Write-Host "  No game-like processes found yet." }
}

Write-Host "Waiting for $GameExe ... (up to 3 minutes)"
$proc = $null
for ($i = 1; $i -le 180 -and -not $proc; $i++) {
    Start-Sleep -Seconds 1
    $proc = Find-GameProcess
    if (-not $proc -and $i % 15 -eq 0) {
        Write-Host "  Still waiting ($i s)."
        Show-Candidates
    }
}

if (-not $proc) {
    Write-Host ""
    Write-Warning "The launcher could not find the game process."
    Show-Candidates
    Write-Host "Opening UEVR so you can attach by hand: pick the game in the list, choose OpenVR, click Inject."
    Write-Host "Please send the line 'Game-like processes running now' above, so we can fix the name."
    Start-Process $Injector
    exit 1
}

if ($proc.ProcessName -ne $GameExe) {
    Write-Warning "Game runs as $($proc.ProcessName), not $GameExe. Copying the profile to that name too."
    $alt = Join-Path $env:APPDATA "UnrealVRMod\$($proc.ProcessName)"
    New-Item -ItemType Directory -Force $alt | Out-Null
    Copy-Item (Join-Path $ProfileDir "*") $alt -Recurse -Force
    $GameExe = $proc.ProcessName
}
Write-Host "Found $($proc.ProcessName) (process id $($proc.Id))."

# Let the game reach its main menu before injecting.
Write-Host "Waiting 20 seconds for the main menu ..."
Start-Sleep -Seconds 20

# TODO(confirm): UEVR's documented flow is the UEVRInjector window (pick
# process, pick OpenVR, Inject). We pass --attach in case this build supports
# it; if not, UEVR just opens its window and the user clicks Inject.
Start-Process $Injector -ArgumentList "--attach=$GameExe.exe"
Write-Host ""
Write-Host "UEVR is open. If the game is not in VR yet: pick $GameExe in UEVR's list, choose OpenVR, click Inject."
