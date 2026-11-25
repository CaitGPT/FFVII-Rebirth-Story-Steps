-- Game-turn probe for the cover alone, in the field, no jump (development only; never shipped). Run by the
-- StoryStepsCoreTest driver: copy to <driver>\eval.lua, put the mode in <driver>\eval-args.txt
-- ("loading_screen" or "camera"), request "run". It puts the cover up, logs what the game reports 0.5 s later
-- (visible? paused? field control?), takes it down after 4 s and logs again. A watchdog takes it down after 15 s
-- whatever happens. Take a screenshot during the 4 s.
local env = ...
local core, log = env.core, env.log
if not core then return "core unavailable" end
local g = core.game
local here = (debug.getinfo(1, "S").source:match("^@(.*[\\/])")) or ""
local f = io.open(here .. "eval-args.txt", "r")
local mode = f and (f:read("*a"):match("%S+")) or "loading_screen"
if f then f:close() end
local function state(tag)
    log(string.format("COVER %s %s visible=%s paused=%s control=%s stable=%s menu=%s", mode, tag,
        tostring(g.loading_screen_visible()), tostring(g.paused()), tostring(g.field_control()), tostring(g.stable()),
        tostring(g.main_menu_enabled())))
end
local function down()
    if mode == "camera" then return g.camera_fade(false, 0.6) end
    return g.loading_screen(false)
end
local done = false
g.watchdog(15000, function() return done end, function() down(); log("COVER watchdog took it down") end)
state("before")
local ok, err
if mode == "camera" then ok, err = g.camera_fade(true, 0.4) else ok, err = g.loading_screen(true, tostring(g.location())) end
log("COVER up ok=" .. tostring(ok) .. " err=" .. tostring(err))
g.after(500, function() state("up+0.5s") end)
g.after(4000, function()
    local dok, derr = down()
    done = true
    log("COVER down ok=" .. tostring(dok) .. " err=" .. tostring(derr))
    g.after(1000, function() state("down+1s") end)
end)
return "COVER started " .. mode
