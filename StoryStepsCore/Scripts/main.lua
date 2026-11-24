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
