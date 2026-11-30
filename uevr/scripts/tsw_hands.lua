--[[
  TSW5 VR Hands - UEVR Lua script (prototype skeleton, UNTESTED in game)

  Installed to:
    %APPDATA%\UnrealVRMod\TrainSimWorld\scripts\tsw_hands.lua
  UEVR auto-loads every *.lua in that folder (docs.uevr.io, "Lua scripting").

  What it does:
    1. Puts one invisible SceneComponent on the player pawn per hand and lets
       UEVR's UObjectHook drive it from the Quest 3 controller pose. That gives
       us each hand's position in game-world space every frame.
    2. Finds cab controls near a hand (classes listed in CONFIG.control_classes).
    3. Shows each hand as a simple black glove (pointing pose), built from
       engine primitive shapes until we have a real glove mesh.
    4. Grip (UEVR maps grips to LB/RB) near a lever = grab. The glove hides
       while holding. Hand movement along the lever's axis changes its value.
    5. Buttons and switches are pressed or flicked by the index fingertip
       touching them; no button press needed.
    6. Sends the new value to a "backend": either a direct reflection call on
       the control component, or the C++ bridge plugin, which forwards it to
       TSW's official HTTP API (game started with -HTTPAPI).

  Everything marked TODO(discover) depends on TSW class/function names that
  must be confirmed in game with UEVR's UObjectHook object explorer, or with
  the discovery dump below (left stick click while holding both grips).
]]

local api = uevr.api
local vr = uevr.params.vr
local callbacks = uevr.sdk.callbacks

-------------------------------------------------------------------------------
-- Config
-------------------------------------------------------------------------------
local CONFIG = {
    -- How close (cm, UE units) a hand must be to grab a control.
    grab_radius = 12.0,
    -- Fingertip touch distance (cm) for buttons/switches, and how far the
    -- fingertip must move away before the same control can be touched again.
    touch_radius = 2.5,
    touch_release = 4.0,

    -- Buttons and switches: pull the trigger with your index fingertip this
    -- close (cm) to the control. Releasing the trigger releases a button.
    press_radius = 6.0,

    -- Index fingertip position relative to the controller grip pose (cm).
    -- TODO(tune): measure on Quest 3 Touch Plus controllers in game.
    fingertip_offset = { x = 12.0, y = 0.0, z = -2.0 },

    -- Glove: black primitive pieces as offsets from the grip pose (cm, scale).
    -- TODO(art): replace with a real black glove mesh in a cooked .pak.
    glove_parts = {
        { mesh = "cube",   offset = { x = 2.0,  y = 0.0, z = -1.0 }, scale = { x = 0.09, y = 0.08, z = 0.03 } }, -- palm
        { mesh = "cube",   offset = { x = 8.5,  y = 0.0, z = -1.5 }, scale = { x = 0.07, y = 0.015, z = 0.015 } }, -- index finger (pointing)
        { mesh = "cube",   offset = { x = 4.0,  y = 3.0, z = -0.5 }, scale = { x = 0.04, y = 0.015, z = 0.015 } }, -- thumb
        { mesh = "sphere", offset = { x = 4.0,  y = 0.0, z = -3.0 }, scale = { x = 0.05, y = 0.07, z = 0.03 } }, -- curled fingers
    },

    -- How far (cm) the hand must travel to move a lever over its full range.
    lever_travel_cm = 25.0,

    -- Which backend applies values: "reflection" or "http_bridge".
    backend = "http_bridge",

    -- TODO(discover): TSW's cab control component classes. The HTTP API names
    -- controls like "Reverser(IrregularLever)" and "DRA(PushButton)", which
    -- suggests lever/button component types; the real UClass paths are not
    -- known yet. Patterns are matched against UClass:get_full_name().
    control_classes = {
        { pattern = "IrregularLever", kind = "lever" },
        { pattern = "Lever",          kind = "lever" },
        { pattern = "PushButton",     kind = "button" },
        { pattern = "Switch",         kind = "switch" },
        { pattern = "Rotary",         kind = "lever" },
    },

    -- TODO(discover): reflection function names on a control component.
    -- Each is tried with pcall; the first one that works is remembered.
    reflection_setters = { "SetInputValue", "SetValue", "SetTargetValue" },
    reflection_getters = { "GetInputValue", "GetValue", "GetCurrentValue" },

    -- Background scan for cab controls. Off until we know TSW's real control
    -- classes: it walks every scene component in the game, which is slow and
    -- may have caused the crash in the first test. The discovery dump (both
    -- grips + left stick click) still works.
    auto_scan = true,
    rescan_interval = 30.0,
    first_scan_delay = 10.0,   -- seconds after the hands are built on a pawn

    -- How often (seconds) to send a new value while a lever is held.
    send_interval = 1.0 / 30.0,

    debug = true,

    -- Safe mode switches. The launcher's -SafeMode sets gloves = false, so you
    -- can play in VR with hand tracking but without anything spawned.
    gloves = true,
    glove_material = true,
    trace_builds = true,   -- log each glove step on build, to find crashes

    -- HUD (all of the game's 2D UI, which UEVR draws on one panel). When
    -- follow_view is on, the panel stays in front of your eyes as you turn
    -- your head. Distance and size are in metres; UEVR's defaults are 2.0.
    -- These are UEVR's own settings (UI_FollowView, UI_Distance, UI_Size in
    -- src/mods/vr/OverlayComponent.hpp), applied once when the script loads.
    -- You can still change them afterwards in UEVR's menu.
    hud = {
        follow_view = true,
        distance = 1.6,
        size = 1.4,
        y_offset = -0.2,   -- a little below eye level so it doesn't block the track
    },
}

-- Tests (tests/smoke_test.lua) can override settings before loading the script.
if type(TSW_HANDS_TEST_CONFIG) == "table" then
    for k, v in pairs(TSW_HANDS_TEST_CONFIG) do CONFIG[k] = v end
end

-- XInput button bits (Microsoft XInput docs). UEVR's default mapping puts
-- the grips on LB/RB and the triggers on LT/RT (docs.uevr.io, "Input").
local XINPUT_LEFT_THUMB     = 0x0040
local XINPUT_LEFT_SHOULDER  = 0x0100
local XINPUT_RIGHT_SHOULDER = 0x0200

-- Lines go to UEVR's console via print() and, where Lua's io library is
-- available, also to tsw_hands_log.txt in the UEVR game folder, which is the
-- file we ask testers to send.
local LOG_PATH = nil
pcall(function()
    local appdata = os.getenv("APPDATA")
    if not appdata then return end
    -- UEVR's game folder is named after the game exe. TSW5 runs as
    -- TrainSimWorld.exe; the other name is kept for older installs.
    for _, exe in ipairs({ "TrainSimWorld", "TS2Prototype-Win64-Shipping" }) do
        local path = appdata .. "\\UnrealVRMod\\" .. exe .. "\\tsw_hands_log.txt"
        local f = io.open(path, "a")
        if f then f:close(); LOG_PATH = path; return end
    end
end)

-- The last lines we logged, shown in the status panel in UEVR's menu.
local recent_lines = {}
local status = { errors = 0, ticks = 0, pawn = "none", bridge_send_ok = nil }

local function write_line(line)
    print(line)
    table.insert(recent_lines, os.date and (os.date("%H:%M:%S ") .. line) or line)
    if #recent_lines > 12 then table.remove(recent_lines, 1) end
    -- Preferred: the bridge plugin writes the line to tsw_hands_log.txt and to
    -- UEVR's log.txt. Fallback: write the file ourselves if Lua has io.
    local sent = pcall(function() api:dispatch_custom_event("tsw_log", line) end)
    status.bridge_send_ok = sent
    if sent or LOG_PATH == nil then return end
    pcall(function()
        local f = io.open(LOG_PATH, "a")
        if f then f:write(os.date("%H:%M:%S "), line, "\n"); f:close() end
    end)
end

local function log(msg)
    if CONFIG.debug then write_line("[tsw_hands] " .. tostring(msg)) end
end

local logged_once = {}
local function log_once(key, msg)
    if logged_once[key] then return end
    logged_once[key] = true
    log(msg)
end

-- Run fn; if it fails, write the error to the log (each distinct error once)
-- instead of letting it break the callback for the rest of the session.
local function guarded(where, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        status.errors = status.errors + 1
        log_once(where .. tostring(err), "ERROR in " .. where .. ": " .. tostring(err))
    end
    return ok
end

-------------------------------------------------------------------------------
-- Small vector helpers (UE FVector structs come back with X/Y/Z fields)
-------------------------------------------------------------------------------
local function vec(v) return { x = v.X, y = v.Y, z = v.Z } end
local function sub(a, b) return { x = a.x - b.x, y = a.y - b.y, z = a.z - b.z } end
local function dot(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
local function len(a) return math.sqrt(dot(a, a)) end
local function clamp01(v) if v < 0 then return 0 elseif v > 1 then return 1 end return v end

-------------------------------------------------------------------------------
-- Hands: scene components driven by UObjectHook
-------------------------------------------------------------------------------
local SceneComponentClass = nil
local StaticMeshComponentClass = nil
local hands = {
    [0] = { name = "left",  comp = nil, tip = nil, glove = {}, grip = false, held = nil, touching = nil },
    [1] = { name = "right", comp = nil, tip = nil, glove = {}, grip = false, held = nil, touching = nil },
}
local hands_pawn = nil
local clock = 0.0
local last_build_attempt = nil

-- Adds a component to the pawn and lets UObjectHook drive it from a hand,
-- with a fixed offset from the grip pose.
local function add_tracked(pawn, class, hand, offset)
    local comp = api:add_component_by_class(pawn, class)
    if comp == nil then return nil end
    local state = UEVR_UObjectHook.get_or_add_motion_controller_state(comp)
    state:set_hand(hand)              -- 0 = left, 1 = right
    -- "Permanent" keeps UEVR from resetting the pose at the end of each tick.
    -- The docs spell it set_permanant; the build we use has neither spelling
    -- in some versions, so this is optional.
    if not pcall(function() state:set_permanent(true) end) then
        if not pcall(function() state:set_permanant(true) end) then
            log_once("noperm", "motion controller state has no set_permanent; continuing without it")
        end
    end
    if offset ~= nil then
        local x, y, z = offset.x, offset.y * (hand == 0 and -1 or 1), offset.z
        -- UEVR accepts several vector types here; try the ones its Lua exposes.
        local ok = pcall(function() state:set_location_offset(Vector3f.new(x, y, z)) end)
        if not ok then
            ok = pcall(function()
                local o = UEVR_Vector3f.new(); o.x, o.y, o.z = x, y, z
                state:set_location_offset(o)
            end)
        end
        if not ok then log_once("offset", "could not set a hand offset (no usable vector type)") end
    end
    return comp
end

-- Each glove part gets its own black material instance, owned by that part.
-- (Version 0.4 shared one instance across levels; after the map loaded it
-- pointed at a freed object, which is the most likely cause of the crash
-- when the cab loaded.)
local base_material = nil
local function make_black_material(comp)
    if not CONFIG.glove_material then return nil end
    if base_material == nil or not UEVR_UObjectHook.exists(base_material) then
        base_material = api:find_uobject("Material /Engine/BasicShapes/BasicShapeMaterial.BasicShapeMaterial")
        if base_material == nil then log_once("nomat", "BasicShapeMaterial not found; gloves keep their default colour") end
    end
    if base_material == nil then return nil end
    local ok, mid = pcall(function() return comp:CreateDynamicMaterialInstance(0, base_material, "None") end)
    if ok and mid ~= nil then
        pcall(function() mid:SetVectorParameterValue("Color", { R = 0.02, G = 0.02, B = 0.02, A = 1.0 }) end)
        return mid
    end
    return nil
end

-- Step-by-step trace for the first glove build on each pawn, so that if the
-- game crashes, the last line in tsw_hands_log.txt shows which step it was.
local tracing = false
local function trace(msg) if tracing then log("  step: " .. msg) end end

-- find_uobject only sees assets the game already loaded. Try the engine's
-- basic shapes, then any loaded static mesh whose name contains the hint.
local mesh_cache = {}
local function find_mesh(paths, hint)
    local cached = mesh_cache[hint]
    if cached == false then return nil end
    if cached ~= nil and UEVR_UObjectHook.exists(cached) then return cached end
    for _, path in ipairs(paths) do
        local m = api:find_uobject(path)
        if m ~= nil then
            log("glove mesh " .. hint .. ": " .. path)
            mesh_cache[hint] = m
            return m
        end
    end
    local found = nil
    pcall(function()
        local cls = api:find_uobject("Class /Script/Engine.StaticMesh")
        for _, m in ipairs(cls:get_objects_matching(false) or {}) do
            local n = m:get_full_name()
            if string.find(string.lower(n), hint, 1, true) then found = m; break end
        end
    end)
    if found ~= nil then log("glove mesh " .. hint .. " (fallback): " .. found:get_full_name()) end
    mesh_cache[hint] = found or false
    return found
end

local function build_glove(pawn, hand)
    if not CONFIG.gloves then log_once("safemode", "gloves are off (safe mode)"); return end
    StaticMeshComponentClass = StaticMeshComponentClass or api:find_uobject("Class /Script/Engine.StaticMeshComponent")
    if StaticMeshComponentClass == nil then return end
    local meshes = {
        cube = find_mesh({ "StaticMesh /Engine/BasicShapes/Cube.Cube", "StaticMesh /Engine/EngineMeshes/Cube.Cube" }, "cube"),
        sphere = find_mesh({ "StaticMesh /Engine/BasicShapes/Sphere.Sphere", "StaticMesh /Engine/EngineMeshes/Sphere.Sphere" }, "sphere"),
    }
    meshes.sphere = meshes.sphere or meshes.cube
    meshes.cube = meshes.cube or meshes.sphere
    if meshes.cube == nil then
        log_once("nomesh", "no usable mesh found for the gloves; hands are tracked but invisible")
    end
    for _, part in ipairs(CONFIG.glove_parts) do
        trace("add " .. part.mesh .. " component")
        local comp = add_tracked(pawn, StaticMeshComponentClass, hand, part.offset)
        if comp ~= nil and meshes[part.mesh] ~= nil then
            pcall(function()
                trace("SetStaticMesh"); comp:SetStaticMesh(meshes[part.mesh])
                trace("SetWorldScale3D"); comp:SetWorldScale3D({ X = part.scale.x, Y = part.scale.y, Z = part.scale.z })
                trace("SetCollisionEnabled"); comp:SetCollisionEnabled(0)   -- NoCollision: the glove must not push the train
                trace("SetCastShadow"); comp:SetCastShadow(false)
                trace("material")
                local mat = make_black_material(comp)
                if mat ~= nil then trace("SetMaterial"); comp:SetMaterial(0, mat) end
                trace("part done")
            end)
            table.insert(hands[hand].glove, comp)
        end
    end
end

local function set_glove_visible(hand, visible)
    for _, comp in ipairs(hands[hand].glove) do
        pcall(function() comp:SetVisibility(visible, false) end)
    end
end

local function ensure_hands()
    local pawn = api:get_local_pawn(0)
    if pawn == nil then log_once("nopawn", "waiting for a player pawn"); return false end
    -- Compare by address: two Lua wrappers of the same UObject need not be ==.
    local pawn_addr = pawn:get_address()
    if hands_pawn == pawn_addr then
        if hands[0].comp ~= nil and UEVR_UObjectHook.exists(hands[0].comp) then return true end
        -- Same pawn but the hands are gone or were never made: retry at most
        -- every 5 seconds. (The first in-game test retried every frame after
        -- an error, adding thousands of components until the game crashed.)
        if clock - (last_build_attempt or -1e9) < 5.0 then return false end
    end
    hands_pawn = pawn_addr
    last_build_attempt = clock

    SceneComponentClass = SceneComponentClass or api:find_uobject("Class /Script/Engine.SceneComponent")
    if SceneComponentClass == nil then log_once("noscene", "SceneComponent class not found"); return false end

    pcall(function() UEVR_UObjectHook.activate() end)
    status.pawn = tostring(pawn:get_full_name())
    log("attaching hands to pawn " .. status.pawn)
    tracing = CONFIG.trace_builds
    for hand = 0, 1 do
        hands[hand].comp = add_tracked(pawn, SceneComponentClass, hand, nil)
        hands[hand].tip = add_tracked(pawn, SceneComponentClass, hand, CONFIG.fingertip_offset)
        hands[hand].glove = {}
        build_glove(pawn, hand)
        log("created " .. hands[hand].name .. " hand (" .. #hands[hand].glove .. " glove parts)")
    end
    tracing = false
    return hands[0].comp ~= nil and hands[1].comp ~= nil
end

local function comp_location(comp)
    if comp == nil then return nil end
    local ok, loc = pcall(function() return comp:K2_GetComponentLocation() end)
    if ok and loc ~= nil then return vec(loc) end
    return nil
end

local function hand_location(hand) return comp_location(hands[hand].comp) end
local function fingertip_location(hand) return comp_location(hands[hand].tip) end

local function haptic(hand, strength)
    local src = (hand == 0) and vr.get_left_joystick_source() or vr.get_right_joystick_source()
    -- (seconds_from_now, duration, frequency, amplitude, source)
    vr.trigger_haptic_vibration(0.0, 0.03, 160.0, strength or 0.4, src)
end

-------------------------------------------------------------------------------
-- Control discovery
-------------------------------------------------------------------------------
local controls = {}        -- list of { comp=, kind=, name= }
local last_scan = -1e9

local function classify(comp)
    local cls = comp:get_class()
    if cls == nil then return nil end
    local cname = cls:get_full_name()
    for _, rule in ipairs(CONFIG.control_classes) do
        if string.find(cname, rule.pattern, 1, true) then return rule.kind end
    end
    return nil
end

-- TODO(discover): this scans every SceneComponent, which is slow. Once the
-- real control base class is known, scan that class only, or walk the
-- current drivable actor's components.
local function rescan_controls()
    local t0 = os.clock and os.clock() or 0
    controls = {}
    if SceneComponentClass == nil then return end
    local all = SceneComponentClass:get_objects_matching(false)
    local origin = hand_location(1) or hand_location(0)
    if origin == nil or all == nil then return end
    for _, comp in ipairs(all) do
        local kind = classify(comp)
        if kind ~= nil then
            local ok, loc = pcall(function() return comp:K2_GetComponentLocation() end)
            if ok and loc ~= nil and len(sub(vec(loc), origin)) < 400.0 then
                controls[#controls + 1] = { comp = comp, kind = kind, name = comp:get_fname():to_string() }
            end
        end
    end
    local ms = ((os.clock and os.clock() or 0) - t0) * 1000
    log(string.format("scan: %d of %d components look like cab controls (%.0f ms)", #controls, #all, ms))
end

-- Debug: print every component within 50 cm of the right hand, with its class,
-- so we can learn TSW's real control classes. Trigger: both grips + left stick click.
local function dump_nearby()
    local origin = fingertip_location(1) or hand_location(1)
    if origin == nil or SceneComponentClass == nil then return end
    local found = {}
    for _, comp in ipairs(SceneComponentClass:get_objects_matching(false) or {}) do
        local ok, loc = pcall(function() return comp:K2_GetComponentLocation() end)
        if ok and loc ~= nil then
            local d = len(sub(vec(loc), origin))
            if d < 40.0 then found[#found + 1] = { comp = comp, d = d } end
        end
    end
    table.sort(found, function(a, b) return a.d < b.d end)
    write_line(string.format("[tsw_hands] ---- %d components within 40cm of right fingertip (nearest first) ----", #found))
    for n, f in ipairs(found) do
        if n > 40 then break end
        local owner = "?"
        pcall(function() owner = f.comp:GetOwner():get_full_name() end)
        write_line(string.format("[tsw_hands] %5.1fcm  %s  |  class %s  |  owner %s",
            f.d, f.comp:get_full_name(), f.comp:get_class():get_full_name(), owner))
    end
    write_line("[tsw_hands] ---- end of list ----")
end

local function nearest_control(p, radius, kind_filter)
    if p == nil then return nil end
    local best, best_d = nil, radius
    for _, c in ipairs(controls) do
        if kind_filter == nil or kind_filter[c.kind] then
            local ok, loc = pcall(function() return c.comp:K2_GetComponentLocation() end)
            if ok and loc ~= nil then
                local d = len(sub(vec(loc), p))
                if d < best_d then best, best_d = c, d end
            end
        end
    end
    return best
end

-------------------------------------------------------------------------------
-- Backends
-------------------------------------------------------------------------------
local Backend = {}

function Backend.get(c)
    for _, fn in ipairs(CONFIG.reflection_getters) do
        local ok, v = pcall(function() return c.comp:call(fn) end)
        if ok and type(v) == "number" then return v end
    end
    return c.cached_value or 0.5
end

function Backend.set(c, value)
    c.cached_value = value
    if CONFIG.backend == "http_bridge" then
        -- Handled by bridge/ (C++ UEVR plugin) -> PATCH /set/CurrentDrivableActor/<name>.InputValue?Value=<v>
        -- TODO(discover): confirm the HTTP API node name equals the component's FName.
        api:dispatch_custom_event("tsw_set_input", c.name .. "=" .. string.format("%.4f", value))
        return
    end
    for _, fn in ipairs(CONFIG.reflection_setters) do
        local ok = pcall(function() c.comp:call(fn, value) end)
        if ok then return end
    end
    log("no working setter for " .. c.name)
end

function Backend.press(c, down)
    if CONFIG.backend == "http_bridge" then
        -- The HTTP API toggles buttons via "<name>.Interacting?Value=1" (community docs).
        api:dispatch_custom_event("tsw_set_interacting", c.name .. "=" .. (down and "1" or "0"))
        return
    end
    Backend.set(c, down and 1.0 or 0.0)
end

-------------------------------------------------------------------------------
-- Interaction state machine
-------------------------------------------------------------------------------
local LEVERS = { lever = true }
local TOUCHABLE = { button = true, switch = true }

local function lever_axis(c)
    -- TODO(discover): real lever axis. First guess: the component's forward vector.
    local ok, f = pcall(function() return c.comp:GetForwardVector() end)
    if ok and f ~= nil then return vec(f) end
    return { x = 1, y = 0, z = 0 }
end

local function update_hand(hand)
    local h = hands[hand]
    local p = hand_location(hand)
    if p == nil then return end

    -- Remember whether a lever is in reach, so the XInput hook can keep the
    -- grip from reaching the game on the very frame we grab.
    h.hover = (h.held == nil) and nearest_control(p, CONFIG.grab_radius, LEVERS) or nil

    -- Grab / release
    if h.grip and h.held == nil then
        local c = nearest_control(p, CONFIG.grab_radius, LEVERS)
        if c ~= nil then
            h.held = { control = c, start = p, start_value = Backend.get(c), axis = lever_axis(c), last_send = -1 }
            h.held.sent_value = h.held.start_value   -- nothing to send until the hand moves
            haptic(hand, 0.6)
            set_glove_visible(hand, false)   -- no grab animation: the glove just disappears
            log(h.name .. " grabbed " .. c.name)
        end
    elseif not h.grip and h.held ~= nil then
        log(h.name .. " released " .. h.held.control.name)
        h.held = nil
        set_glove_visible(hand, true)
        haptic(hand, 0.3)
    end

    -- Drag a held lever
    if h.held ~= nil then
        local g = h.held
        local delta = dot(sub(p, g.start), g.axis) / CONFIG.lever_travel_cm
        local value = clamp01(g.start_value + delta)
        if clock - g.last_send >= CONFIG.send_interval * 0.9 and value ~= g.sent_value then
            Backend.set(g.control, value)
            g.sent_value = value
            g.last_send = clock
        end
    end

    -- Buttons and switches: pull the trigger with the index fingertip near
    -- one. Trigger down = press (button) or flick (switch); trigger up
    -- releases a button. Not while that hand holds a lever.
    local tip = fingertip_location(hand)
    h.trigger_hover = (h.held == nil) and nearest_control(tip, CONFIG.press_radius, TOUCHABLE) or nil
    if h.trigger and not h.trigger_was and h.held == nil then
        local c = h.trigger_hover
        if c ~= nil then
            h.pressed = c
            if c.kind == "button" then
                Backend.press(c, true)
            else
                -- TODO(discover): 3-way switches; for now each pull toggles 0 <-> 1.
                Backend.set(c, (Backend.get(c) >= 0.5) and 0.0 or 1.0)
            end
            haptic(hand, 0.8)
            log(h.name .. " pressed " .. c.name)
        end
    elseif not h.trigger and h.trigger_was and h.pressed ~= nil then
        if h.pressed.kind == "button" then Backend.press(h.pressed, false) end
        h.pressed = nil
    end
    h.trigger_was = h.trigger
end

-------------------------------------------------------------------------------
-- UEVR callbacks
-------------------------------------------------------------------------------
local dump_requested = false

-- Read the grips from the XInput state UEVR builds from the controllers,
-- and hide them from the game while a hand is holding something so the game
-- does not also act on LB/RB.
local function on_xinput(retval, user_index, state)
    if state == nil then return end
    local gp = state.Gamepad
    hands[0].grip = (gp.wButtons & XINPUT_LEFT_SHOULDER) ~= 0
    hands[1].grip = (gp.wButtons & XINPUT_RIGHT_SHOULDER) ~= 0
    hands[0].trigger = gp.bLeftTrigger >= 128
    hands[1].trigger = gp.bRightTrigger >= 128

    if hands[0].grip and hands[1].grip and (gp.wButtons & XINPUT_LEFT_THUMB) ~= 0 then
        dump_requested = true
    end

    if hands[0].held ~= nil or hands[0].hover ~= nil then gp.wButtons = gp.wButtons & ~XINPUT_LEFT_SHOULDER end
    if hands[1].held ~= nil or hands[1].hover ~= nil then gp.wButtons = gp.wButtons & ~XINPUT_RIGHT_SHOULDER end
    -- Same for the triggers while the fingertip is at a button or switch.
    if hands[0].pressed ~= nil or hands[0].trigger_hover ~= nil then gp.bLeftTrigger = 0 end
    if hands[1].pressed ~= nil or hands[1].trigger_hover ~= nil then gp.bRightTrigger = 0 end
end
callbacks.on_xinput_get_state(function(retval, user_index, state)
    guarded("xinput", on_xinput, retval, user_index, state)
end)

local last_heartbeat = -1e9
local function heartbeat()
    if clock - last_heartbeat < 5.0 then return end
    last_heartbeat = clock
    local function fmt(p) return p and string.format("(%.0f, %.0f, %.0f)", p.x, p.y, p.z) or "none" end
    log(string.format("alive: left %s right %s, %d glove parts, %d controls nearby, grips %s/%s",
        fmt(hand_location(0)), fmt(hand_location(1)), #hands[0].glove + #hands[1].glove, #controls,
        tostring(hands[0].grip), tostring(hands[1].grip)))
end

local function on_tick(engine, delta)
    clock = clock + delta
    status.ticks = status.ticks + 1
    if not ensure_hands() then return end
    heartbeat()

    if CONFIG.auto_scan and clock - last_scan > CONFIG.rescan_interval
        and clock - (last_build_attempt or 0) > CONFIG.first_scan_delay then
        rescan_controls()
        last_scan = clock
    end

    if dump_requested then
        dump_requested = false
        dump_nearby()
    end

    update_hand(0)
    update_hand(1)
end
callbacks.on_pre_engine_tick(function(engine, delta)
    guarded("tick", on_tick, engine, delta)
end)

callbacks.on_script_reset(function()
    base_material = nil
    for hand = 0, 1 do
        hands[hand].comp, hands[hand].tip, hands[hand].glove = nil, nil, {}
        hands[hand].held, hands[hand].touching = nil, nil
    end
    mesh_cache = {}
    hands_pawn = nil
    controls = {}
end)

-------------------------------------------------------------------------------
-- HUD follows view
-------------------------------------------------------------------------------
local function apply_hud_settings()
    local h = CONFIG.hud
    if h == nil then return end
    local ok, err = pcall(function()
        vr.set_mod_value("UI_FollowView", h.follow_view and "true" or "false")
        vr.set_mod_value("UI_Distance", string.format("%.2f", h.distance))
        vr.set_mod_value("UI_Size", string.format("%.2f", h.size))
        vr.set_mod_value("UI_Y_Offset", string.format("%.2f", h.y_offset))
    end)
    log(ok and "HUD settings applied (follow view: " .. tostring(h.follow_view) .. ")" or ("HUD settings failed: " .. tostring(err)))
end

apply_hud_settings()

-------------------------------------------------------------------------------
-- Status panel in UEVR's own menu (Insert, or both thumbsticks), so testers
-- can see in the headset what the script is doing without opening log files.
-------------------------------------------------------------------------------
local SCRIPT_VERSION = "0.6"

local function draw_status()
    if imgui == nil then return end
    local function fmt(p) return p and string.format("%.0f, %.0f, %.0f", p.x, p.y, p.z) or "not tracked" end
    imgui.text("TSW5 VR Hands " .. SCRIPT_VERSION)
    imgui.text("Engine ticks seen: " .. status.ticks .. "   errors: " .. status.errors)
    imgui.text("Pawn: " .. status.pawn)
    imgui.text("Left hand: " .. fmt(hand_location(0)) .. "   grip " .. tostring(hands[0].grip))
    imgui.text("Right hand: " .. fmt(hand_location(1)) .. "   grip " .. tostring(hands[1].grip))
    imgui.text("Glove parts: " .. (#hands[0].glove + #hands[1].glove) .. "   controls found: " .. #controls)
    imgui.text("Bridge plugin reachable: " .. tostring(status.bridge_send_ok))
    if imgui.button("Rebuild hands") then
        hands_pawn = nil
        log("rebuild requested from the menu")
    end
    imgui.same_line()
    if imgui.button("List controls near right hand") then dump_requested = true end
    if imgui.button("List train controls (game API)") then
        log("asking the game's API for the train's controls ...")
        pcall(function() api:dispatch_custom_event("tsw_api_get", "/list/CurrentDrivableActor") end)
    end
    imgui.same_line()
    if imgui.button("Scan cab now") then last_scan = -1e9; last_build_attempt = -1e9 end
    imgui.text("Recent log:")
    for _, line in ipairs(recent_lines) do imgui.text("  " .. line) end
end

pcall(function()
    callbacks.on_draw_ui(function() guarded("ui", draw_status) end)
end)

log("loaded " .. SCRIPT_VERSION .. ", file fallback: " .. tostring(LOG_PATH))
