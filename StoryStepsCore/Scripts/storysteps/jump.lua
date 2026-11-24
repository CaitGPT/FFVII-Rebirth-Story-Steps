-- Jump and place: move the story to a step and the player to the step's start point, keeping the player's records.
--
-- What was seen in the game (CSP report sections 6 and 8):
--   * ChangeChapter(<step>, Debug=true) on a cleaned row applies the step's progress, flags, party and objective and
--     keeps levels, EXP, stats and gil. It never moves the player (150 s watched, twice).
--   * A call with the step that is already current does nothing.
--   * A teleport (K2_TeleportTo) to the row's Start_ point works in a loaded town and 2.8 km across the open world;
--     the step plays from there.
--   * OPEN: the teleport moves only the controlled character. The other party members stay where they were
--     (5 minutes observed). Until that is solved, mods should offer only steps in their chapter's start area.
--
-- The game is reached only through the adapter `game` (storysteps/game_ue4ss.lua in the game; a fake in the tests):
--   progress() paused() stable() in_battle() field_control() location() pawn() -> {x,y,z}
--   target_point(name) -> {x,y,z}|nil   change_chapter(row) -> ok, err   teleport(x,y,z) -> ok, err
--   snapshot() -> table   after(ms, fn)   now_ms()   log(msg)
local rules = require("storysteps.rules")

local jump = {}

jump.DEFAULTS = {
    progress_timeout_ms = 10000,  -- for GetChapterProgress to read the step's SortValue
    settle_timeout_ms = 10000,    -- for the pawn to stand at the start point
    poll_ms = 250,
    lift_cm = 100,                -- teleport this far above the point; the pawn settles onto the ground
    arrive_cm = 300,              -- 2D distance from the point that counts as arrived
    settle_dz_cm = 5,             -- z change between two polls that counts as settled
    require_same_chapter = true,  -- the progress counter must already be in the step's chapter (after a chapter reset)
    allow_dev = false,
    allow_gaps = false,
    check_level = true,           -- the current location must be the step's level
}

local function merged(opts)
    local o = {}
    for k, v in pairs(jump.DEFAULTS) do o[k] = v end
    for k, v in pairs(opts or {}) do o[k] = v end
    return o
end

-- Everything that must hold before the jump. Returns step, nil on success; nil, reason, detail otherwise.
-- ctx: {catalogue=, game=, marker=, pak_installed=bool}
function jump.check(ctx, row, opts)
    local o = merged(opts)
    if ctx.marker and ctx.marker.set then return nil, "return_pending" end
    if not ctx.pak_installed then return nil, "pak_missing" end
    local step = ctx.catalogue:get(row)
    if not step then return nil, "unknown_step" end
    if step.type ~= 1 then return nil, "not_a_step" end
    if step.dev and not o.allow_dev then return nil, "dev_step" end
    if #step.gap > 0 and not o.allow_gaps then return nil, "known_gap", table.concat(step.gap, ",") end
    if not step.x then return nil, "no_start_point" end
    local g = ctx.game
    if g.paused() then return nil, "game_paused" end
    if g.in_battle() then return nil, "in_battle" end
    if not g.stable() then return nil, "not_stable" end
    if not g.field_control() then return nil, "no_field_control" end
    local progress = g.progress()
    if progress == nil then return nil, "progress_unknown" end
    if progress == step.sort then return nil, "already_at_step" end
    if o.require_same_chapter and math.floor(progress / 1000) ~= step.chapter_no then
        return nil, "wrong_chapter", tostring(progress)
    end
    local info = {}
    if o.check_level then
        -- GetCurrentLocation_End2 is untried in the game, so its value is always reported, and a value that doesn't
        -- look like a location ID ("0001-WORLD") falls back to the live test below instead of refusing everything.
        local here = g.location()
        info.level_value = tostring(here)
        if type(here) == "string" and here:match("^%d%d%d%d%-%u+$") then
            if here ~= step.location then return nil, "wrong_level", here, info end
        else
            info.level_check = "fallback_start_point"
            g.log("level value not a location ID (" .. info.level_value .. "): checking the start point instead")
        end
        -- The step's start point must resolve in the loaded world: the game answers (-400000, -200000, 0) for a point
        -- in a level that isn't loaded (seen 2026-11-24), which the adapter turns into nil.
        if not g.target_point(step.target_point) then
            return nil, "start_point_not_loaded", "location=" .. info.level_value, info
        end
    end
    if not g.pawn() then return nil, "no_pawn", nil, info end
    return step, nil, nil, info
end

-- Poll `test` every poll_ms until it returns true or timeout_ms passes; then call done(true|false).
local function wait_for(g, o, timeout_ms, test, done)
    local deadline = g.now_ms() + timeout_ms
    local function tick()
        if test() then return done(true) end
        if g.now_ms() >= deadline then return done(false) end
        g.after(o.poll_ms, tick)
    end
    tick()
end

-- Run the jump. on_done(result) is called once with
--   {ok=bool, reason=string|nil, detail=..., row=, before=, after=, setup_diffs={...}, open={...}}.
-- The checks run first; nothing is changed when they fail.
function jump.run(ctx, row, opts, on_done)
    local o = merged(opts)
    local g = ctx.game
    local step, reason, detail, info = jump.check(ctx, row, o)
    local result = {row = row, open = {}, level_value = info and info.level_value,
        level_check = info and info.level_check}
    local function finish(ok, why, extra)
        result.ok, result.reason, result.detail = ok, why, extra
        g.log(string.format("jump %s: %s%s", row, ok and "ok" or ("failed " .. tostring(why)),
            extra and (" (" .. tostring(extra) .. ")") or ""))
        on_done(result)
    end
    if not step then return finish(false, reason, detail) end

    result.before = g.snapshot()
    local from = g.pawn()
    local ok, err = g.change_chapter(step.row)
    if not ok then return finish(false, "change_chapter_failed", err) end

    wait_for(g, o, o.progress_timeout_ms, function() return g.progress() == step.sort end, function(set)
        if not set then return finish(false, "progress_not_set", tostring(g.progress())) end
        local tok, terr = g.teleport(step.x, step.y, step.z + o.lift_cm)
        if not tok then return finish(false, "teleport_failed", terr) end
        local last_z
        wait_for(g, o, o.settle_timeout_ms, function()
            local p = g.pawn()
            if not p then return false end
            local d = math.sqrt((p.x - step.x) ^ 2 + (p.y - step.y) ^ 2)
            local settled = last_z ~= nil and math.abs(p.z - last_z) <= o.settle_dz_cm
            last_z = p.z
            return d <= o.arrive_cm and settled
        end, function(settled)
            if not settled then return finish(false, "not_settled") end
            result.after = g.snapshot()
            result.setup_diffs = rules.compare_setup(result.before, result.after, o.ignore_setup_keys)
            if from then
                result.teleport_m = math.floor(math.sqrt((from.x - step.x) ^ 2 + (from.y - step.y) ^ 2) / 100 + 0.5)
            end
            result.open[#result.open + 1] = "party_members_not_moved"
            if #result.setup_diffs > 0 then
                return finish(false, "setup_changed", table.concat(result.setup_diffs, "; "))
            end
            finish(true)
        end)
    end)
end

return jump
