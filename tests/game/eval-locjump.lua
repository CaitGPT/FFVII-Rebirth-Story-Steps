-- Game-turn probe for the location jump (development only; never shipped). Run by the StoryStepsCoreTest driver:
-- copy this file to <driver>\eval.lua, write the arguments to <driver>\eval-args.txt, then request "run".
--
-- eval-args.txt, one line, words:
--   rows                       report the open Chapter Select menu: open?, rows in its list (388 with the pak)
--   select <i>                 highlight cell i (0-based) and report the menu's reading
--   hide                       core:hide_location_rows() (shows the 14 chapters, remembers the total)
--   check <row>                core:check_location(row)
--   jump <row> [key=value ...] core:jump_via_location(row, opts); the result is logged when it comes (answer the
--                              vanilla prompts in between). Opts as the driver's "core" verb: apply_step=false,
--                              cover=none, ...
--   cancel                     core:cancel_location_jump() (the player backed out of the prompts to the menu)
local env = ...
local core, log, dump = env.core, env.log, env.dump
if not core then return "core unavailable" end
local here = (debug.getinfo(1, "S").source:match("^@(.*[\\/])")) or ""
local f = io.open(here .. "eval-args.txt", "r")
local text = f and f:read("*a") or "rows"
if f then f:close() end
local words = {}
for w in text:gmatch("%S+") do words[#words + 1] = w end
local verb, row = words[1], words[2]
local opts = {}
for i = 3, #words do
    local k, v = words[i]:match("^([%w_]+)=(.*)$")
    if k then
        if v == "true" then v = true elseif v == "false" then v = false elseif tonumber(v) then v = tonumber(v) end
        opts[k] = v
    end
end
local g = core.game
-- rows_total=<n>: the menu's full row count when another mod (Chapter Select Plus) already hid the location rows
-- before this probe could count them (development only).
if opts.rows_total then core.rows_total = opts.rows_total; opts.rows_total = nil end
if verb == "rows" then
    return string.format("LJ rows open=%s rows=%s progress=%s pawn_id=%s loading_screen=%s", tostring(g.cs_menu_open()),
        tostring(g.cs_menu_rows()), tostring(g.progress()), tostring(g.pawn_id()), tostring(g.loading_screen_visible()))
elseif verb == "sel" then
    local i, addr = g.cs_menu_selected()
    return string.format("LJ sel open=%s selected=%s menu=%s rows=%s", tostring(g.cs_menu_open()), tostring(i),
        addr and string.format("%X", addr) or "nil", tostring(g.cs_menu_rows()))
elseif verb == "select" then
    -- select <i>: highlight cell i (0-based) with the menu's own callback, then report what the menu reads.
    local i = tonumber(words[2] or "")
    local ok, err = g.cs_menu_select(i or -1)
    local now = g.cs_menu_selected()
    return string.format("LJ select %s ok=%s err=%s selected=%s", tostring(i), tostring(ok), tostring(err), tostring(now))
elseif verb == "hide" then
    local total, shown = core:hide_location_rows()
    return "LJ hide total=" .. tostring(total) .. " shown=" .. tostring(shown) .. " rows now=" .. tostring(g.cs_menu_rows())
elseif verb == "check" then
    local step, why, detail, info = core:check_location(row, opts)
    return string.format("LJ check %s -> %s %s %s %s lj_index=%s", tostring(row), step and "ok" or "refused",
        tostring(why), tostring(detail), dump(info), tostring(step and step.lj_index))
elseif verb == "jump" then
    local step, why = core:check_location(row, opts)
    if not step then return "LJ jump refused " .. tostring(why) end
    core:jump_via_location(row, opts, function(r) log("LJ result " .. dump(r)) end)
    return "LJ jump pressed row " .. tostring(step.lj_index) .. " for " .. row .. ": answer the prompts"
elseif verb == "flags" then
    -- flags <id> [<id> ...]: the story flags as the game has them (EndDataBaseAPI.IsStoryFlag)
    local db = StaticFindObject("/Script/EndGame.Default__EndDataBaseAPI")
    local out = {}
    for i = 2, #words do
        local okf, v = pcall(function() return db:IsStoryFlag(FName(words[i])) end)
        out[#out + 1] = words[i] .. "=" .. (okf and tostring(v) or "err")
    end
    return "LJ flags progress=" .. tostring(g.progress()) .. " " .. table.concat(out, " ")
elseif verb == "cancel" then
    core:cancel_location_jump()
    return "LJ cancel requested"
end
return "LJ unknown verb " .. tostring(verb)
