-- The return-pending marker (docs/HANDSHAKE.md): reading it and deciding what it allows. Pure Lua.
local util = require("storysteps.util")

local handshake = {}
handshake.FILE = "return-pending.txt"
handshake.FORMAT = 1

-- Read the marker's text (nil when there is no file).
-- Returns {set = bool, state = "none"|"pending"|"restored", ...fields}.
-- A file that won't parse counts as set and pending; a newer format counts as set and blocks everything.
function handshake.parse(text)
    if text == nil then return {set = false, state = "none"} end
    local fields = {}
    for _, line in ipairs(util.lines(text)) do
        local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if k then fields[k] = v end
    end
    local format = tonumber(fields.format)
    local m = {set = true, fields = fields, owner = fields.owner, return_dir = fields.return_dir,
        save_dir = fields.save_dir, return_slot = tonumber(fields.return_slot), since = tonumber(fields.since)}
    if not format or (fields.state ~= "pending" and fields.state ~= "restored") then
        m.state, m.unreadable = "pending", true
    elseif format > handshake.FORMAT then
        m.state, m.newer_format = "pending", true
    else
        m.state = fields.state
    end
    return m
end

-- What a marker allows. Actions: "save", "load", "chapter_select", "csp_jump", "csp_menu", "rematch".
-- While any marker is set, none of them is allowed (HANDSHAKE.md, "What each part blocks").
function handshake.allows(marker, action)
    if not marker.set then return true end
    return false, "return_pending"
end

-- What the core does at game start. owner_present: whether the mod that set the marker is installed.
--   "clear"  : the files are already the player's (state restored): delete the marker;
--   "owner"  : pending, and the owner restores before the title: leave it to the owner;
--   "block"  : pending with the owner missing (or unreadable/newer): keep it, block everything and tell the player;
--   "none"   : no marker.
function handshake.startup_action(marker, owner_present)
    if not marker.set then return "none" end
    if marker.state == "restored" and not marker.unreadable and not marker.newer_format then return "clear" end
    if owner_present and not marker.unreadable and not marker.newer_format then return "owner" end
    return "block"
end

-- The live flag's value for the shared variable StoryStepsCore.ReturnPending.
function handshake.live_value(marker)
    if not marker.set then return "" end
    return marker.state
end

return handshake
