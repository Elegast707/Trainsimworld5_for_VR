-- Minimal fake UEVR so tsw_hands.lua can run outside the game (logic smoke test only).
local M = { events = {}, cbs = {}, mod_values = {}, log = {} }
local function V(x,y,z) return {X=x,Y=y,Z=z} end
local function mkcomp(name, cls, pos, extra)
  local c = { _name=name, _cls=cls, pos=pos, visible=true, offset={x=0,y=0,z=0}, hand=nil }
  function c:get_class() return { get_full_name=function() return "Class /Script/TS2Prototype."..cls end } end
  function c:get_fname() return { to_string=function() return name end } end
  function c:get_full_name() return cls.." "..name end
  function c:K2_GetComponentLocation()
    if self.hand ~= nil then local h=M.hand_pos[self.hand]; return V(h.x+self.offset.x, h.y+self.offset.y, h.z+self.offset.z) end
    return V(self.pos.x,self.pos.y,self.pos.z) end
  function c:GetForwardVector() return V(1,0,0) end
  function c:SetVisibility(v) self.visible=v end
  for k,v in pairs(extra or {}) do c[k]=v end
  return c
end
M.hand_pos = { [0]={x=0,y=-20,z=0}, [1]={x=0,y=20,z=0} }
M.controls = {
  mkcomp("Throttle(Lever)","Lever",{x=0,y=20,z=0}),
  mkcomp("DRA(PushButton)","PushButton",{x=30,y=-20,z=0}),
}
local added = {}
local SceneClass = { get_objects_matching=function() local t={} for _,c in ipairs(M.controls) do t[#t+1]=c end for _,c in ipairs(added) do t[#t+1]=c end return t end }
M.added = added
local mkvec = function() return {x=0,y=0,z=0} end
UEVR_Vector3f = { new = mkvec }
UEVR_UObjectHook = {
  exists=function() return true end,
  get_or_add_motion_controller_state=function(c) return {
    set_hand=function(_,h) c.hand=h end, set_permanant=function() end,
    set_location_offset=function(_,o) c.offset={x=o.x,y=o.y,z=o.z} end } end }
uevr = {
  api = {
    get_local_pawn=function() return { get_address=function() return 0x1000 end, get_full_name=function() return "Pawn MockPawn" end } end,
    find_uobject=function(_,n) if n:find("SceneComponent") or n:find("StaticMeshComponent") then return SceneClass end return nil end,
    add_component_by_class=function(_,p,cls) local c=mkcomp("added"..#added,"Scene",{x=0,y=0,z=0}); added[#added+1]=c; return c end,
    dispatch_custom_event=function(_,n,d) if n=="tsw_log" then M.log[#M.log+1]=d; print(d) else M.events[#M.events+1]=n.." "..d end end,
  },
  params = { vr = { set_mod_value=function(k,v) M.mod_values[k]=v end, get_left_joystick_source=function() return 1 end, get_right_joystick_source=function() return 2 end, trigger_haptic_vibration=function() end } },
  sdk = { callbacks = {
    on_xinput_get_state=function(f) M.cbs.xinput=f end,
    on_pre_engine_tick=function(f) M.cbs.tick=f end,
    on_script_reset=function(f) M.cbs.reset=f end,
    on_draw_ui=function(f) M.cbs.ui=f end } },
}
M.ui_text = {}
imgui = { text=function(s) M.ui_text[#M.ui_text+1]=s end, button=function() return false end, same_line=function() end }
function M.tick(buttons)
  local st = { Gamepad = { wButtons = buttons or 0, bLeftTrigger=0, bRightTrigger=0 } }
  M.cbs.xinput(0,0,st); M.cbs.tick(nil, 1/30); return st
end
return M
