-- StoryStepsCore: the running part of the core, shipped inside Boss Rematch and Chapter Select Plus.
-- Start-up duties only: register the version (one copy runs), act on a return-pending marker left from a crash, and
-- publish the live flag. The mods use the library in Scripts\storysteps (see storysteps\api.lua).
--
-- Not built yet (needs the game, see docs/HANDSHAKE.md "Hooks"): blocking saves, the Load menu and the game's Chapter
-- Select while the marker is set.
local util = require("storysteps.util")
local handshake = require("storysteps.handshake")
local api = require("storysteps.api")

local DIR = util.module_dir(1):gsub("[Ss]cripts[\\/]$", "")
local function log(msg)
    local f = io.open(DIR .. "storysteps-log.txt", "a")
    if f then f:write(os.date("!%Y-%m-%dT%H:%M:%SZ "), msg, "\n"); f:close() end
    print("[StoryStepsCore] " .. msg .. "\n")
end

local function shared_get(name)
    local ok, v = pcall(function() return ModRef:GetSharedVariable(name) end)
    if ok then return v end
    return nil
end
local function shared_set(name, value)
    local ok, err = pcall(function() ModRef:SetSharedVariable(name, value) end)
    if not ok then log("shared variable " .. name .. " unavailable: " .. tostring(err)) end
    return ok
end

-- Only one copy runs: a copy that finds an equal or newer version already registered stays passive.
local running = shared_get("StoryStepsCore.Version")
if type(running) == "string" and running ~= "" and util.compare_versions(running, api.VERSION) >= 0 then
    log("version " .. api.VERSION .. " passive: " .. running .. " is already running")
    return
end
shared_set("StoryStepsCore.Version", api.VERSION)
log("version " .. api.VERSION .. " running from " .. DIR)

-- The marker at start.
local marker = handshake.parse(util.read_file(DIR .. handshake.FILE))
local owner_present = marker.owner and util.read_file(DIR .. "..\\" .. marker.owner .. "\\enabled.txt") ~= nil
local action = handshake.startup_action(marker, owner_present)
if action == "clear" then
    os.remove(DIR .. handshake.FILE)
    marker = handshake.parse(nil)
    log("marker was 'restored': cleared")
elseif action == "owner" then
    log("marker 'pending': left for " .. tostring(marker.owner) .. " to restore")
elseif action == "block" then
    log("marker set and its owner can't restore: everything stays blocked. Return folder: "
        .. tostring(marker.return_dir))
end
shared_set("StoryStepsCore.ReturnPending", handshake.live_value(marker))
local pak = false
for _, p in ipairs(api.pak_paths(DIR)) do pak = pak or util.read_file(p) ~= nil end
shared_set("StoryStepsCore.PakInstalled", pak)
if not pak then log("the shared pak " .. api.PAK .. " is not installed: step jumps are refused") end

-- The pak's location rows in the vanilla Chapter Select list, kept off the screen for every mod that ships the core
-- (Boss Rematch alone too). Owner-noticed 2026-11-27: the list drew all rows past the screen ("Chapter 10 ..."), and
-- Chapter Select Plus's own hide came 1 s late. Shrinking the count before the first draw can't hold: the menu's
-- NativeConstruct is the only code that sets the full count and no hookable event follows it (Epic 1.005, read in the
-- exe 2026-11-27; a hide in the window before the cells were built was undone). So:
-- 1. Before the menu exists (the System menu's left-menu press that opens it), the Blueprint's template list gets
--    DesiredCount 14. Each new menu copies it, so its list is 14 rows tall from the first frame and draws no other row.
-- 2. Once the list has settled (half a second after its first highlight, which comes after its cells are built), it
--    is shrunk to 14 cells, so the rows can't be scrolled into either. The full count is published for the location
--    jump's check (StoryStepsCore.LocationRows), since the list then reports 14.
if pak then
    local game = require("storysteps.game_ue4ss").new(log)
    local VANILLA, SETTLE_MS, STALE_S = 14, 500, 5
    local sized, last_ok, sized_at = false, nil, nil
    -- Logs a change between found and not found (not every press).
    local function size_template(where)
        local ok, was, how = pcall(game.cs_template_size, VANILLA)
        local found = ok and was ~= nil
        if found then
            if was ~= VANILLA then
                log("chapter select: list template DesiredCount " .. tostring(was) .. " -> 14 (" .. where .. ", by " ..
                    tostring(how) .. ")")
            end
            sized, sized_at = true, os.time()
        elseif last_ok ~= false then
            log("chapter select: list template not sized (" .. where .. "): " .. tostring(ok and how or was))
        end
        last_ok = found
        return found
    end
    local hooked, err = pcall(RegisterHook, "/Script/EndGame.EndMainSystemMenu:OnLeftMenuPressedItem", function()
        size_template("press")
    end)
    if not hooked then log("chapter select: no template sizing (hook failed: " .. tostring(err) .. ")") end
    -- The last moment before a new menu copies its list from the template: the menu object exists but its widget tree
    -- isn't made yet (CreateWidget makes the object, then Initialize copies the tree). Only when the press didn't
    -- size the template just before (a missed lookup), so normally nothing runs here.
    -- The settled hide below runs only for a menu not yet handled: each highlight move once did two FindAllOf and a
    -- name read of every scroll box, which made Chapter Select's Up / Down sticky (owner, 2026-11-30). A new menu arms
    -- it; the hide (or a list already short) disarms it.
    local armed = true
    hooked, err = pcall(NotifyOnNewObject, "/Script/EndGame.EndChapterSelectMenu", function(menu)
        armed = true
        if last_ok and sized_at and os.time() - sized_at < 30 then return end
        local okn, name = pcall(function() return menu:GetFullName() end)
        if not okn or type(name) ~= "string" or name:find("Default__", 1, true) then return end
        size_template("new menu")
    end)
    if not hooked then log("chapter select: no new-menu sizing (" .. tostring(err) .. ")") end

    local full, pending_at = 0, nil
    hooked, err = pcall(RegisterHook, "/Script/EndGame.EndChapterSelectMenu:OnChapterListSelectedIndexChanged", function()
        if not sized then size_template("highlight") end
        if not armed then return end
        if pending_at and os.time() - pending_at < STALE_S then return end
        local ok, count, desired = pcall(game.cs_menu_sizes)
        if not ok or type(count) ~= "number" then return end
        if count > full then
            full = count
            if full > VANILLA then shared_set("StoryStepsCore.LocationRows", full) end
        end
        -- Only the full list (not Chapter Select Plus's steps page, which shows fewer cells).
        if count <= VANILLA then armed = false; return end
        if count ~= full then return end
        pending_at = os.time()
        local first_desired = desired
        -- Through the core's one game-thread scheduler (storysteps/scheduler.lua), not ExecuteWithDelay +
        -- ExecuteInGameThread (the registry-ref race, 2026-12-02).
        game.after(SETTLE_MS, function()
            local okh, done, why = pcall(game.cs_menu_hide_settled, VANILLA, full)
            pending_at = nil
            if okh and done then
                armed = false
                log("chapter select: location rows hidden (" .. full .. " -> 14, DesiredCount " ..
                    tostring(first_desired) .. ")")
            elseif not okh then
                log("chapter select: settled hide failed: " .. tostring(done))
            end
        end)
    end)
    if not hooked then log("chapter select: no settled hide (hook failed: " .. tostring(err) .. ")") end
end
