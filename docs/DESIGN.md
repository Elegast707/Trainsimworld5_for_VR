# TSW5 VR Hands: design

Status: first draft, nothing here has been run in the game yet.

## Goal

First target train: NS ICMm "Koploper" from the *Spoorlijn Zwolle - Groningen*
add-on (released 25 March 2025). Developed on a Quest 3 over Steam Link, but it
must work with any SteamVR headset and controllers. It only relies on UEVR's
generic controller mapping (grips, thumbsticks) and on controller poses, so
nothing is Quest-specific. The fingertip offset may need a per-controller
value (Touch, Index, Vive wands).

One package for Windows that starts Train Sim World 5 in VR through SteamVR
(Quest 3 over Link/Air Link/Steam Link or Virtual Desktop into SteamVR), where
you physically grab levers, flick switches and press buttons in the cab with
the motion controllers.

## Building blocks

| Part | What it does | Who makes it |
|---|---|---|
| UEVR | Injects into the game and gives stereo rendering, head tracking and controller poses over OpenVR (SteamVR) or OpenXR | praydog (not ours, not bundled, see Licensing) |
| `uevr/scripts/tsw_hands.lua` | Tracks the hands in game space, finds nearby cab controls, turns grabs and pushes into control values | this repo |
| `bridge/` (C++ UEVR plugin) | Sends those values to TSW's own HTTP API, which Lua cannot call | this repo |
| `launcher/` | Downloads UEVR on first run, installs our profile, starts SteamVR and TSW5 with `-HTTPAPI`, injects UEVR | this repo |

```
 Quest 3 ──SteamVR──▶ UEVR (OpenVR) ──▶ controller poses
                                          │
                     tsw_hands.lua ◀──────┘   (UObjectHook drives two SceneComponents = hands)
                       │  find control near hand, grip = grab, move = value
                       │
          ┌────────────┴─────────────┐
          ▼                          ▼
  reflection backend          http_bridge backend
  (call a UFunction on        dispatch_custom_event ──▶ tsw_bridge.dll
   the control component)       ──▶ PATCH 127.0.0.1:31270/set/CurrentDrivableActor/<Control>.InputValue
```

## How each part works

### Hands in world space

UEVR's UObjectHook can drive any scene component from a controller pose. The
script adds one `SceneComponent` per hand to the player pawn and calls
`UEVR_UObjectHook.get_or_add_motion_controller_state(comp)`, then
`state:set_hand(0|1)` and `state:set_permanant(true)`. After that,
`comp:K2_GetComponentLocation()` is the hand's position in game units (cm).
This avoids doing our own VR-space to world-space maths.

### Hands you can see

Each hand shows as a black glove in a pointing pose (index finger out). There
is no grab animation: while a hand holds a lever, its glove is hidden, and it
comes back on release.

For the prototype the glove is built from the engine's basic shapes (a palm
box, a finger, a thumb and a curled-fingers lump) with a near-black material,
each driven by UObjectHook with a fixed offset from the grip pose. A proper
glove needs a real mesh. Getting our own mesh into the game means cooking it
into a `.pak` with the same Unreal version TSW5 uses, which is a later step.

### HUD that follows your view

UEVR draws all of the game's 2D UI, the HUD included, on one panel. It
already has a setting to keep that panel in front of your eyes: `UI_FollowView`
(off by default), with `UI_Distance`, `UI_Size` and `UI_X/Y_Offset` to place
it. The script turns it on when it loads through `vr.set_mod_value`, using the
values in `CONFIG.hud`. No extra code is needed for this, and the user can
still change it in UEVR's menu.

### Input

UEVR exposes the controllers to the game as an Xbox pad: by default grips are
LB/RB and triggers are LT/RT. The script reads those in
`on_xinput_get_state`, and clears them while a hand is holding a control so the
game does not also react. Haptics use `vr.trigger_haptic_vibration`.

### Finding cab controls

This is the biggest unknown. TSW's HTTP API names controls like
`Reverser(IrregularLever)` and `DRA(PushButton)`, which suggests that each
control is a component of a known type (lever, irregular lever, push button,
and so on). The real Unreal class names are not documented publicly, so the
script ships with guessed name patterns plus a discovery dump: hold both grips
and click the left stick, and it prints the class of every component within
50 cm of your right hand to the UEVR log. One evening in the cab with that dump
and UEVR's object explorer should give us the real classes.

### Moving a control

- Lever: on grab, store the hand position and the control's current value.
  While held, project hand movement onto the lever's axis and map
  `lever_travel_cm` of travel to the full 0..1 range. The axis is a guess
  (component forward vector) until we see real cabs. Notched levers keep
  working because TSW snaps the value itself.
- Button: the index fingertip touching it presses it, and moving the finger
  away releases it. No controller button is needed.
- Switch: the fingertip touching it flicks it to the other position. The
  fingertip has to move away before it can flick the same switch again.
  Three-way switches will need the flick direction from fingertip movement.
- The fingertip is an invisible point at a fixed offset from the grip pose
  (`fingertip_offset`), to be tuned for Quest 3 controllers.

### Applying values: two backends

1. HTTP bridge (default). TSW has an official External Interface API. Start the
   game with `-HTTPAPI`, read the key from
   `Documents\My Games\TrainSimWorld5\Saved\Config\CommAPIKey.txt`, send it as
   header `DTGCommKey`, and `PATCH /set/CurrentDrivableActor/<Control>.InputValue?Value=<0..1>`.
   Buttons use `<Control>.Interacting?Value=1`. This is the stable, supported
   path and survives game updates. Lua cannot make HTTP calls, so the script
   calls `uevr.api:dispatch_custom_event(...)` and `tsw_bridge.dll` (a UEVR
   C++ plugin) receives it in `on_custom_event` and sends the request on a
   worker thread, keeping only the newest value per control.
2. Reflection. Call a setter UFunction directly on the control component.
   Lower latency, but the function names are unknown and may change with
   updates. Kept as an option for later.

Open question for the HTTP path: whether the API's control names match the
component names we find by position. If they do not, the bridge needs a
mapping step using `GET /list/CurrentDrivableActor`.

## Packaging and launch

The user wants everything in one package. Plan:

1. One installer/launcher exe (the PowerShell script in `launcher/` is the
   prototype of its logic).
2. On first run it downloads one pinned UEVR nightly build (`uevr/UEVR_VERSION`), and CI builds the bridge against UEVR's source at that same commit, because UEVR rejects a plugin built for a newer plugin API. It downloads the official UEVR release from praydog's GitHub to
   the user's PC, because we may not redistribute it (see Licensing).
3. It copies our profile into `%APPDATA%\UnrealVRMod\TrainSimWorld\`
   (UEVR's per-game folder): `scripts\tsw_hands.lua`, `plugins\tsw_bridge.dll`,
   and later a tuned `config.txt` with UObjectHook "Enabled at Startup" on.
4. It starts SteamVR, then TSW5 through `steam://run/2967990//-HTTPAPI/`,
   waits for the game process, and injects UEVR with the OpenVR runtime.

Injection is the part to confirm. UEVR's documented flow is the
UEVRInjector window (pick process, pick runtime, Inject). The next step is to
read the injector source to see whether it accepts command-line arguments to
attach automatically. If not, the launcher gets a small injector of its own
that loads UEVR's DLLs the same way the frontend does.

## Testing without the game

`tests/smoke_test.lua` runs the script against a fake UEVR (`tests/mock_uevr.lua`)
and checks the logic: grabbing a lever, pushing it to full, and pressing a
button with the fingertip. It says nothing about whether the real UEVR and TSW
calls work.

## Licensing

- UEVR's LICENSE file says only "Copyright (c) 2022-2025 praydog. All rights
  reserved." That grants no right to redistribute it. So we do not put UEVR
  binaries or source in this repo or the package. The launcher downloads it
  from the official release on the user's machine. If we want true bundling,
  we need written permission from praydog.
- The bridge compiles against UEVR's public plugin headers from a separate
  checkout (`-DUEVR_DIR=...`), and we do not copy them here. Their license
  terms still need checking before we ship a built DLL.
- This repo is GPL-3.0.
- TSW5 itself is not modified; we only read and set controls through its own
  API and through UEVR.

## Risks and effort

- Basic grab of throttle, brake and reverser on one loco: weeks, mostly spent
  discovering class names and lever axes in game.
- Every cab is different (lever axes, button sizes, which controls the API
  exposes), so each loco needs a small profile. Full coverage takes months.
- Game updates can rename classes. The HTTP path is less likely to break than
  reflection.
- HTTP latency while dragging a lever is unknown; we cap sends at 30 per
  second per control.

## Next steps

1. In game: run the discovery dump in one cab, and record class names, lever
   axes and how API names relate to component names.
2. Confirm UEVR injector command-line support, and finish the launcher's
   inject step.
3. Build the bridge DLL on Windows and test one lever end to end.
4. Add per-loco profiles (axis, travel, which controls to expose).
5. Wrap the launcher in a single exe.

## Sources

- Spoorlijn Zwolle - Groningen on Steam (ICMm Koploper, SNG): https://store.steampowered.com/app/2971270
- UEVR overlay settings (UI_FollowView, UI_Distance, UI_Size): https://github.com/praydog/UEVR/blob/master/src/mods/vr/OverlayComponent.hpp
- UEVR menu key (Insert, L3+R3): https://docs.uevr.io/usage/overview.html

- UEVR repository and README: https://github.com/praydog/UEVR
- UEVR license file: https://github.com/praydog/UEVR/blob/master/LICENSE
- UEVR docs (Lua API, callbacks, plugins, config folders, OpenVR vs OpenXR): https://docs.uevr.io/print.html
- UEVR Lua `uevr.params.vr` functions: https://docs.uevr.io/plugins/lua/cwrappers/UEVR_VRData.html
- UEVR UObjectHook and MotionControllerState: https://docs.uevr.io/plugins/lua/types/UObjectHook.html, https://docs.uevr.io/plugins/lua/types/MotionControllerState.html
- UEVR UObject calls and properties: https://docs.uevr.io/plugins/lua/types/UObject.html
- TSW5 unofficial API documentation (ThirdRails): https://thirdrails.org/Downloads/TSW_API_Unofficial_Documentation.pdf
- Using the TSW API with Stream Deck (control path examples, Reverser values): https://steamcommunity.com/sharedfiles/filedetails/?id=3666549231
- TSW WebSocket API mod (UE4SS-based, game folder layout `TS2Prototype\Binaries\Win64`): https://trainsimcommunity.com/mods/c3-train-sim-world/c109-other/i5723-tsw-web-socket-api
- Community UEVR + TSW thread (could not be read; the forum now redirects): https://forums.dovetailgames.com/threads/uevr-train-sim-world-vr.60428/
- TSW5 Steam store id 2967990: https://steamcommunity.com/app/2967990/discussions/0/6660355377992874362/
