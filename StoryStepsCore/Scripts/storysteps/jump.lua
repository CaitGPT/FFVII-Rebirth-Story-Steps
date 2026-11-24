-- Jump and place: move the story to a step and the player to the step's start point, keeping the player's records.
--
-- What was seen in the game (CSP report sections 6 and 8, and the core's own game turn on 2026-11-24):
--   * ChangeChapter(<step>, Debug=true) on a cleaned row applies the step's progress, flags, party and objective and
--     keeps levels, EXP, stats and gil. A call with the step that is already current does nothing.
--   * When the step keeps the controlled character, the game doesn't move anyone (150 s watched, twice). A teleport
--     (K2_TeleportTo) to the row's Start_ point then places the player: in a town (73 m), across the open world
--     (1 km and 2.8 km), and the step plays from there. The active party members stay behind until the player first
--     moves, then catch up at once (seen once, Chapt_0002_120); reserve members stay where they were.
--   * When the step switches the controlled party (Chapt_0003_030), the game itself places the new party at the
--     step (as Boss Rematch saw at 3080), and the pawn is briefly invalid while it does.
--   * GetCurrentLocation_End2 returns the *area* ("1110-KALMT", "1230-MYTHM"), not the level ("0001-WORLD"), so the
--     level test is whether the step's start point resolves in the loaded world. The area is reported.
--
-- The game is reached only through the adapter `game` (storysteps/game_ue4ss.lua in the game; a fake in the tests):
--   progress() paused() stable() in_battle() field_control() location() pawn() -> {x,y,z}|nil
--   target_point(name) -> {x,y,z}|nil   change_chapter(row) -> ok, err   teleport(x,y,z) -> ok, err
--   snapshot() -> table   after(ms, fn)   now_ms()   watchdog(ms, done_fn, fire_fn)   log(msg)
local rules = require("storysteps.rules")

local jump = {}

jump.DEFAULTS = {
    progress_timeout_ms = 10000,  -- for GetChapterProgress to read the step's SortValue
    game_place_ms = 3000,         -- after that, how long to watch for the game placing the party itself
    game_moved_cm = 500,          -- a pawn move this large (or a new pawn) means the game placed the party
    settle_timeout_ms = 10000,    -- for the pawn to stand still at its place
    stall_ms = 45000,             -- the whole jump; past this the watchdog reports jump_stalled
    poll_ms = 250,
    lift_cm = 100,                -- teleport this far above the point; the pawn settles onto the ground
    arrive_cm = 300,              -- 2D distance from the point that counts as arrived after a teleport
    settle_dz_cm = 5,             -- z change between two polls that counts as settled
    require_same_chapter = true,  -- the progress counter must already be in the step's chapter (after a chapter reset)
    allow_dev = false,
    allow_gaps = false,
    check_level = true,           -- the step's start point must resolve in the loaded world
}

local function merged(opts)
    local o = {}
    for k, v in pairs(jump.DEFAULTS) do o[k] = v end
    for k, v in pairs(opts or {}) do o[k] = v end
    return o
end

local function dist2d(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end

-- Everything that must hold before the jump. Returns step, nil, nil, info on success; nil, reason, detail, info
-- otherwise. ctx: {catalogue=, game=, marker=, pak_installed=bool}
function jump.check(ctx, row, opts)
    local o = merged(opts)
    local info = {}
    if ctx.marker and ctx.marker.set then return nil, "return_pending", nil, info end
    if not ctx.pak_installed then return nil, "pak_missing", nil, info end
    local step = ctx.catalogue:get(row)
    if not step then return nil, "unknown_step", nil, info end
    if step.type ~= 1 then return nil, "not_a_step", nil, info end
    if step.dev and not o.allow_dev then return nil, "dev_step", nil, info end
    if #step.gap > 0 and not o.allow_gaps then return nil, "known_gap", table.concat(step.gap, ","), info end
    if not step.x then return nil, "no_start_point", nil, info end
    local g = ctx.game
    if g.paused() then return nil, "game_paused", nil, info end
    if g.in_battle() then return nil, "in_battle", nil, info end
    if not g.stable() then return nil, "not_stable", nil, info end
    if not g.field_control() then return nil, "no_field_control", nil, info end
    local progress = g.progress()
    if progress == nil then return nil, "progress_unknown", nil, info end
    if progress == step.sort then return nil, "already_at_step", nil, info end
    if o.require_same_chapter and math.floor(progress / 1000) ~= step.chapter_no then
        return nil, "wrong_chapter", tostring(progress), info
    end
    info.area = tostring(g.location())
    if o.check_level and not g.target_point(step.target_point) then
        -- The game answers (-400000, -200000, 0) for a point in a level that isn't loaded; the adapter makes it nil.
        return nil, "start_point_not_loaded", "area=" .. info.area, info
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

-- Run the jump. on_done(result) is called exactly once with
--   {ok=bool, reason=, detail=, stage=, row=, area=, placed_by="teleport"|"game", teleport_m=, before=, after=,
--    setup_diffs={...}, open={...}}.
-- The checks run first; nothing is changed when they fail. A watchdog reports jump_stalled if a step of the
-- sequence never calls back (a game error inside a callback can't be caught from Lua).
function jump.run(ctx, row, opts, on_done)
    local o = merged(opts)
    local g = ctx.game
    local step, reason, detail, info = jump.check(ctx, row, o)
    local result = {row = row, open = {}, area = info and info.area, stage = "check"}
    local finished = false
    local function finish(ok, why, extra)
        if finished then return end
        finished = true
        result.ok, result.reason, result.detail = ok, why, extra
        g.log(string.format("jump %s: %s%s", row, ok and "ok" or ("failed " .. tostring(why)),
            extra and (" (" .. tostring(extra) .. ")") or ""))
        on_done(result)
    end
    if not step then return finish(false, reason, detail) end
    if g.watchdog then
        g.watchdog(o.stall_ms, function() return finished end,
            function() finish(false, "jump_stalled", "stage=" .. tostring(result.stage)) end)
    end

    result.stage = "snapshot"
    result.before = g.snapshot()
    local from = g.pawn()
    result.stage = "change_chapter"
    local ok, err = g.change_chapter(step.row)
    if not ok then return finish(false, "change_chapter_failed", err) end

    local function settle(target)
        result.stage = "settle"
        local last_z
        wait_for(g, o, o.settle_timeout_ms, function()
            local p = g.pawn()
            if not p then last_z = nil; return false end
            local settled = last_z ~= nil and math.abs(p.z - last_z) <= o.settle_dz_cm
            last_z = p.z
            return settled and (target == nil or dist2d(p, target) <= o.arrive_cm)
        end, function(settled)
            if finished then return end
            if not settled then return finish(false, "not_settled") end
            result.stage = "compare"
            result.after = g.snapshot()
            result.setup_diffs = rules.compare_setup(result.before, result.after, o.ignore_setup_keys)
            local p = g.pawn()
            if from and p then result.moved_m = math.floor(dist2d(from, p) / 100 + 0.5) end
            if result.placed_by == "teleport" then
                result.open[#result.open + 1] = "active_party_rejoins_on_first_move"
            end
            if #result.setup_diffs > 0 then
                return finish(false, "setup_changed", table.concat(result.setup_diffs, "; "))
            end
            finish(true)
        end)
    end

    result.stage = "progress"
    wait_for(g, o, o.progress_timeout_ms, function() return g.progress() == step.sort end, function(set)
        if finished then return end
        if not set then return finish(false, "progress_not_set", tostring(g.progress())) end
        -- Does the game place the party itself (a party switch)? Watch for a short while before teleporting.
        result.stage = "game_place"
        wait_for(g, o, o.game_place_ms, function()
            local p = g.pawn()
            return p == nil or (from ~= nil and dist2d(from, p) >= o.game_moved_cm)
        end, function(moved)
            if finished then return end
            if moved then
                result.placed_by = "game"
                return settle(nil)
            end
            result.placed_by = "teleport"
            result.stage = "teleport"
            local tok, terr = g.teleport(step.x, step.y, step.z + o.lift_cm)
            if not tok then return finish(false, "teleport_failed", terr) end
            result.teleport_m = from and math.floor(dist2d(from, step) / 100 + 0.5) or nil
            settle(step)
        end)
    end)
end

return jump
