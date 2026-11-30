-- Party and Hard rules (docs/RULES.md) and the "set-up unchanged" comparison. Pure Lua.
local rules = {}

rules.HARD_UNLOCK_FLAG = "stfComn_Release_ChapterSelect"
rules.DIFFICULTIES = {"Easy", "Normal", "Dynamic", "Hard"}

-- Hard is offered only when the player's save has finished the story (owner, 2026-11-23).
-- is_flag(name) -> bool reads a story flag of the player's own save.
function rules.hard_unlocked(is_flag)
    return is_flag(rules.HARD_UNLOCK_FLAG) == true
end

function rules.difficulties(is_flag)
    local out = {"Easy", "Normal", "Dynamic"}
    if rules.hard_unlocked(is_flag) then out[#out + 1] = "Hard" end
    return out
end

-- The party rule, as data for the mods' own checks: who is in the party follows the story; every member's records
-- (level, EXP, stats, gear, Materia, skills) stay the player's. The cleaned step rows apply the story's party through
-- the row's own SetParty actions (seen: Yuffie leaves at Chapt_0002_140).
rules.PARTY = {members_follow = "story", records_follow = "player"}

local function flatten(t, prefix, out)
    for k, v in pairs(t) do
        local key = prefix and (prefix .. "." .. tostring(k)) or tostring(k)
        if type(v) == "table" then flatten(v, key, out) else out[key] = v end
    end
    return out
end

-- Compare two snapshots of the player's records (any nested tables of numbers/strings), for example
-- {members = {Cloud = {Level = 50, ...}}, items = {gil = 6746, ...}}.
-- ignore: a set of flattened keys that may change (e.g. {["items.key_ChocoboWhistle"] = true}).
-- Returns a sorted list of differences "key before -> after"; empty when the set-up is unchanged.
function rules.compare_setup(before, after, ignore)
    ignore = ignore or {}
    local a, b = flatten(before or {}, nil, {}), flatten(after or {}, nil, {})
    local keys, seen = {}, {}
    for k in pairs(a) do if not seen[k] then seen[k] = true; keys[#keys + 1] = k end end
    for k in pairs(b) do if not seen[k] then seen[k] = true; keys[#keys + 1] = k end end
    table.sort(keys)
    local diffs = {}
    for _, k in ipairs(keys) do
        if not ignore[k] and a[k] ~= b[k] then
            diffs[#diffs + 1] = string.format("%s %s -> %s", k, tostring(a[k]), tostring(b[k]))
        end
    end
    return diffs
end

-- A fight between the snapshots (a step that starts in one: Chapter 13 250, the owner's test 2026-11-30) raises EXP,
-- levels, stats and gil: those increases are its rewards, not a change the jump made. Returns the differences that
-- aren't numeric increases, and the increases.
function rules.drop_gains(diffs)
    local kept, gains = {}, {}
    for _, d in ipairs(diffs) do
        local a, b = d:match(" (%-?[%d%.]+) %-> (%-?[%d%.]+)$")
        if a and b and tonumber(b) > tonumber(a) then gains[#gains + 1] = d else kept[#kept + 1] = d end
    end
    return kept, gains
end

return rules
