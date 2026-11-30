# Train Sim World 5 for VR

Play Train Sim World 5 in VR through SteamVR and work the cab with your hands:
grab levers, and press buttons or flick switches with your index finger. Your
hands show as black gloves.

It runs on any SteamVR headset. It is developed on a Quest 3 over Steam Link.
The first train we are making work is the NS ICMm "Koploper" from the
*Spoorlijn Zwolle - Groningen* add-on.

It is built on top of [UEVR](https://github.com/praydog/UEVR), which does the
VR rendering and head tracking. This project adds the hand controls and a
launcher that sets everything up.

> **Status: early prototype. Nothing has been tested in the game yet.** Expect
> things not to work on the first try. The most useful thing you can do now is
> step 7 (discovery), which tells us how the ICM's cab controls are built.

## Install guide

### What you need

- Windows 10 or 11 with Train Sim World 5 on Steam.
- The *Train Sim World 5: Spoorlijn Zwolle - Groningen* add-on, for the ICMm.
- SteamVR, installed from Steam.
- A SteamVR headset. For a Quest 3: the Steam Link app from the Meta Quest store.
- The .NET 6.0 runtime, which UEVR needs. If UEVR doesn't open in step 5,
  install the .NET 6.0 Desktop Runtime from Microsoft.

### 1. Connect your headset to SteamVR

1. On the PC, start Steam and SteamVR once so SteamVR finishes its setup.
2. Quest 3: open the Steam Link app on the headset and connect to your PC.
   Other headsets: connect them the way you normally do for SteamVR.
3. Check that you see the SteamVR home in the headset and both controllers are tracked.

### 2. Get this mod

1. Open https://github.com/Elegast707/Trainsimworld5_for_VR.
2. Click the green **Code** button, then **Download ZIP**.
3. Extract the ZIP to a simple folder, for example `C:\TSW5VR`.

### 3. Get the bridge plugin (`tsw_bridge.dll`)

This small plugin makes levers and buttons actually move the train. GitHub
builds it automatically.

1. On the GitHub page, open **Actions**, then the newest green **build** run.
2. Under **Artifacts**, download **tsw_bridge**. You get a ZIP.
3. Extract `tsw_bridge.dll` into the `bin` folder, for example `C:\TSW5VR\bin\tsw_bridge.dll`.

Without it the gloves still show, but nothing in the cab moves.

### 4. Start it

1. Make sure Steam is running and your headset is connected (step 1).
2. Double-click **`Start-TSW5VR.bat`** in the mod folder.
   If Windows SmartScreen warns you, choose **More info**, then **Run anyway**.
3. The first time, it downloads the tested UEVR build (named in `uevr\UEVR_VERSION`)
   from its official GitHub page into
   `%LOCALAPPDATA%\TSW5VR\UEVR`. That takes a minute.
4. It then starts SteamVR (if needed) and Train Sim World 5 with the
   `-HTTPAPI` option, which turns on the game's control interface.

Leave the black window open while you play. It closes when you press a key at the end.

### 5. Attach UEVR to the game

About 20 seconds after the game starts, the UEVR window opens. If it
doesn't attach by itself:

1. In the process list, pick `TrainSimWorld`.
2. Choose **OpenVR** as the runtime. This is the SteamVR one.
3. Click **Inject**.

The game should now show in your headset. UEVR's own menu opens at the
start; close or open it with **Insert** on the keyboard, or by clicking
**both thumbsticks** (L3+R3) on the controllers.

### 6. Drive the ICM

1. Load a service with the ICMm on Spoorlijn Zwolle - Groningen and sit in the cab.
2. **Levers:** put your hand on the lever, hold the grip button, and push or pull.
   Your glove disappears while you hold the lever and comes back when you let go.
3. **Buttons:** put your index fingertip on the button and pull the **trigger**.
   Releasing the trigger releases the button.
4. **Switches:** put your fingertip on the switch and pull the **trigger** to flick it.
5. **HUD:** the game's HUD (speed, signals, prompts) floats in front of you and
   follows your head, so it is always in view. To change its distance or size,
   open UEVR's menu and look for **UI Distance** and **UI Size**, or edit the
   `hud` section at the top of `uevr\scripts\tsw_hands.lua`.

### 7. Discovery: help us map the ICM cab

The mod doesn't yet know the exact internal names of TSW's cab controls. This
step collects them. It takes about five minutes.

1. Start the game with `Start-TSW5VR.bat`, load an ICMm service on
   Spoorlijn Zwolle - Groningen, and sit in the driver's seat.
2. Open UEVR's menu (**Insert**, or click **both thumbsticks**) and find the
   **TSW5 VR Hands** panel.
3. Click **List train controls (game API)** once. This asks the game itself
   for the names of all the ICM's controls.
4. Close the menu. Put your **right index fingertip** on a control and hold
   **both grips + click the left thumbstick** (or use **List controls near
   right hand** in the panel). Do this for, in this order:
   1. the throttle/brake lever (the combined power handle),
   2. the reverser,
   3. the horn,
   4. one push button on the desk,
   5. one switch on the desk.
   Wait two seconds between controls.
5. Close the game and send us `%APPDATA%\UnrealVRMod\TrainSimWorld\tsw_hands_log.txt`.

### If something goes wrong

First look at the **TSW5 VR Hands** panel in UEVR's menu (open it with
**Insert** or by clicking **both thumbsticks**). It shows whether the script
runs, whether your hands are tracked, how many glove parts exist, and the last
log lines. A screenshot or photo of that panel tells us a lot.

- **The launcher stays on "Waiting for ...":** it prints the game-like processes it can see every 15 seconds, and after 3 minutes opens UEVR so you can attach by hand. To attach by hand at any time: start `%LOCALAPPDATA%\TSW5VR\UEVR\UEVRInjector.exe` (it may be in a subfolder), wait for the TSW5 main menu, pick the game in UEVR's process list, choose **OpenVR**, click **Inject**. Please send us the "Game-like processes" line the launcher printed.
- **The UEVR window never shows the game:** start `Start-TSW5VR.bat` with right-click, **Run as administrator**.
- **Antivirus removed UEVR files:** add `%LOCALAPPDATA%\TSW5VR` to your antivirus exceptions and run the starter again.
- **The game crashes when the cab or a route loads:** start **`Start-TSW5VR-SafeMode.bat`** instead. It plays in VR with hand tracking but spawns no gloves. Send us `tsw_hands_log.txt` from the crashed run: its last `step:` line shows where it stopped.
- **No gloves and no hand controls:** open `%APPDATA%\UnrealVRMod\TrainSimWorld\tsw_hands_log.txt`. It should start with `[tsw_bridge] loaded`. If the file is missing, send us UEVR's `log.txt` from the same folder: a line like "Plugin tsw_bridge requires a newer minor version" means the bridge and UEVR versions don't match (run the starter again so it installs the tested UEVR build). Lines with `ERROR` tell us what failed in the script, and a line starting with `alive:` every 5 seconds means your hands are being tracked.
- **The image is in the headset but no gloves:** open the UEVR menu, find **UObjectHook**, and turn on **Enabled at Startup**. Then restart the game with the starter.
- **Gloves show but levers don't move:** check that `bin\tsw_bridge.dll` exists (step 3). Also check that the file `Documents\My Games\TrainSimWorld5\Saved\Config\CommAPIKey.txt` exists. The game creates it when started with `-HTTPAPI`.
- **HUD in the wrong place or too big:** in UEVR's menu, adjust **UI Distance**, **UI Size** or **UI Y Offset**. Turn off **UI Follow View** to leave the HUD fixed in place instead.
- **Uninstall:** delete the mod folder, `%LOCALAPPDATA%\TSW5VR`, and `%APPDATA%\UnrealVRMod\TrainSimWorld`.

## For developers

- `uevr/scripts/tsw_hands.lua`: UEVR Lua script for hand tracking, gloves, grabbing and fingertip presses
- `bridge/`: UEVR C++ plugin that forwards control values to TSW's HTTP API
- `launcher/Launch-TSW5VR.ps1`: gets UEVR, installs the profile, starts SteamVR and TSW5, injects
- `tests/`: smoke test of the Lua logic against a fake UEVR (`lua5.4 tests/smoke_test.lua`)
- `docs/DESIGN.md`: design, licensing, risks, sources

Build the bridge yourself on Windows with
`cmake -S bridge -B bridge/build -A x64 -DUEVR_DIR=<UEVR checkout>` and
`cmake --build bridge/build --config Release`.

UEVR is downloaded from its official release on your PC. It is not included in
this repo, because its license does not allow redistribution.
