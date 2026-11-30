-- Run: lua5.4 tests/smoke_test.lua   (from the repo root)
package.path = "./tests/?.lua;" .. package.path
local M = require("mock_uevr")
TSW_HANDS_TEST_CONFIG = { auto_scan = true, rescan_interval = 0, first_scan_delay = 0 }
dofile("uevr/scripts/tsw_hands.lua")
assert(M.mod_values["UI_FollowView"] == "true", "HUD should follow view")
local RB = 0x0200
M.tick(0); M.tick(0)                         -- create hands, scan
-- Regression: the real UEVR build has no set_permanant; hands must be built
-- once, not again every frame.
local n = #M.added
for _ = 1, 30 do M.tick(0) end
assert(#M.added == n, "components must not be re-created every frame (" .. n .. " -> " .. #M.added .. ")")
local st = M.tick(RB)                        -- grip right hand on the throttle
assert(st.Gamepad.wButtons & RB == 0, "grip should be hidden from game while holding")
M.hand_pos[1].x = 12.5                       -- push forward half the travel
M.tick(RB)
local last = M.events[#M.events]
assert(last:find("tsw_set_input Throttle%(Lever%)=1") or last:find("Throttle%(Lever%)=0.99") or last:find("Throttle%(Lever%)=1.0"), "expected throttle ~1.0, got " .. tostring(last))
M.tick(0)                                    -- release
-- left fingertip next to the button (fingertip offset x=12 -> hand at x=18)
M.hand_pos[0] = { x = 18, y = -20, z = 2 }
local before = #M.events
M.tick(0)
assert(#M.events == before, "touching alone must not press any more; the trigger does")
st = M.tick(0, 255, 0)                       -- pull the left trigger
assert(M.events[#M.events] == "tsw_set_interacting DRA(PushButton)=1", "button press, got " .. M.events[#M.events])
assert(st.Gamepad.bLeftTrigger == 0, "trigger should be hidden from the game at a button")
M.tick(0, 255, 0)
M.tick(0, 0, 0)                              -- release the trigger
assert(M.events[#M.events] == "tsw_set_interacting DRA(PushButton)=0", "button release")
-- trigger far from any control goes to the game
M.hand_pos[0] = { x = -100, y = -20, z = 0 }
M.tick(0)                                    -- (hover is updated once per frame)
st = M.tick(0, 255, 0)
assert(st.Gamepad.bLeftTrigger == 255, "trigger away from controls must reach the game")
for _, e in ipairs(M.events) do print(e) end
M.cbs.ui()
assert(M.ui_text[1]:find("TSW5 VR Hands"), "status panel should draw")
assert(#M.log > 0, "log lines should go through the bridge")
print("smoke test OK")
