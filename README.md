# Train Sim World 5 for VR

Play Train Sim World 5 in VR through SteamVR (built for Quest 3) and work the
cab with your hands: grab levers, flick switches, press buttons.

It is built on top of [UEVR](https://github.com/praydog/UEVR), which does the
VR rendering and head tracking. This project adds the hand interaction layer
and a launcher that sets everything up.

**Status: early prototype. Nothing has been tested in the game yet.**
See [docs/DESIGN.md](docs/DESIGN.md) for how it works and what is still unknown.

## Layout

- `uevr/scripts/tsw_hands.lua`: UEVR Lua script for hand tracking, grabbing and pressing
- `bridge/`: UEVR C++ plugin that forwards control values to TSW's HTTP API
- `launcher/Launch-TSW5VR.ps1`: gets UEVR, installs the profile, starts SteamVR and TSW5, injects
- `docs/DESIGN.md`: design, licensing, risks, sources

## Trying it (developers)

1. Install SteamVR and connect the Quest 3 (Link, Air Link, Steam Link or Virtual Desktop).
2. Build the bridge on Windows: `cmake -S bridge -B bridge/build -DUEVR_DIR=<UEVR checkout>` then `cmake --build bridge/build --config Release`.
3. Run `powershell -ExecutionPolicy Bypass -File launcher\Launch-TSW5VR.ps1`.
4. In the cab, hold both grips and click the left stick to dump nearby control classes to the UEVR log.

UEVR is downloaded from its official release on your PC. It is not included in this repo.
