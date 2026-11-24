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
--   progress() paused() stable() in_battle() field_control() location() pawn() -> {x,y,z}|nil  pawn_id()
--   target_point(name) -> {x,y,z}|nil   change_chapter(row) -> ok, err   teleport(x,y,z) -> ok, err
--   snapshot() -> table   after(ms, fn)   now_ms()   watchdog(ms, done_fn, fire_fn)   log(msg)
--   party() -> {{name, x, y, z}, ...}|nil (members other than the controlled character)
local rules = require("storysteps.rules")

local jump = {}

jump.DEFAULTS = {
    progress_timeout_ms = 10000,  -- for GetChapterProgress to read the step's SortValue
    min_after_jump_ms = 8000,     -- never teleport sooner than this after the progress counter changed
    ready_stable_ms = 3000,       -- the pawn must stay the same object, with field control, this long
    ready_timeout_ms = 40000,     -- for the game to be ready after the jump (a scene may play first)
    game_moved_cm = 500,          -- a pawn move this large by then means the game placed the party itself
    menu_check_ms = 30000,        -- how long a locked main menu is re-checked before it is reported as locked
                                  -- (a teleport locks it for ~1 s; Chapt_0002_120's start point for up to ~20 s)
    placed_far_cm = 3000,         -- ending further than this from the live start point fails (placed_far_from_start)
    settle_timeout_ms = 10000,    -- for the pawn to stand still at its place
    stall_ms = 75000,             -- the whole jump; past this the watchdog reports jump_stalled
    poll_ms = 250,
    lift_cm = 100,                -- teleport this far above the point; the pawn settles onto the ground
    arrive_cm = 300,              -- 2D distance from the point that counts as arrived after a teleport
    settle_dz_cm = 5,             -- z change between two polls that counts as settled
    require_same_chapter = true,  -- the progress counter must already be in the step's chapter (after a chapter reset)
    allow_dev = false,
    allow_gaps = false,
    check_level = true,           -- the step's start point must resolve in the loaded world
    -- The party left behind (docs/CORE.md): a step whose party set-up doesn't run where the player is leaves the party
    -- at the chapter's opening spots; once that area unloads, the next save or Chapter Select crashes the game.
    allow_unverified_gather = false, -- jump a step with no confirmed gather route (vetting only, to find one)
    gather_cm = 3000,             -- after the gather step, every party member within this of the player
    gather_timeout_ms = 30000,    -- for the gather step's set-up to bring the party
    party_far_cm = 20000,         -- after placement, a party member further than this fails (party_left_behind)
    party_wait_ms = 20000,        -- party members still catching up after a teleport get this long
}

local function merged(opts)
    local o = {}
    for k, v in pairs(jump.DEFAULTS) do o[k] = v end
    for k, v in pairs(opts or {}) do o[k] = v end
    return o
end

local function dist2d(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end

-- Party members further than max_cm from the player: list of "Name=123m", or nil when the game can't say.
local function party_far(g, max_cm)
    if not g.party then return {} end
    local p, members = g.pawn(), g.party()
    if not p or not members then return nil end
    local far = {}
    for _, m in ipairs(members) do
        local d = dist2d(p, m)
        if d > max_cm then far[#far + 1] = string.format("%s=%dm", tostring(m.name), math.floor(d / 100 + 0.5)) end
    end
    return far
end
jump.party_far = party_far

-- The step's gather route: nil (none confirmed), "self", or the gather step's record. From the catalogue, or
-- opts.gather (vetting, to try a candidate route; with allow_unverified_gather).
local function gather_of(ctx, step, o)
    local gname = (o and o.gather) or step.gather
    if gname == nil or gname == "" then return nil end
    if gname == "self" or gname == step.row then return "self" end
    return ctx.catalogue:get(gname) or nil
end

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
    if o.gather and not o.allow_unverified_gather then return nil, "gather_override_needs_vetting", nil, info end
    info.gather = gather_of(ctx, step, o)
    if not info.gather and not o.allow_unverified_gather then return nil, "no_gather_route", nil, info end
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
--   {ok=bool, reason=, detail=, stage=, row=, area=, placed_by="teleport"|"game"|"game_after_teleport",
--    teleport_m=, start_m=, moved_m=, before=, after=,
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

    -- Wait until the pawn stands still (z stable between two polls), then compare the set-up.
    local live -- the start point in the game's current frame (the catalogue's coordinates are only for planning)
    local function settle()
        result.stage = "settle"
        local last_z
        wait_for(g, o, o.settle_timeout_ms, function()
            local p = g.pawn()
            if not p then last_z = nil; return false end
            local settled = last_z ~= nil and math.abs(p.z - last_z) <= o.settle_dz_cm
            last_z = p.z
            return settled
        end, function(settled)
            if finished then return end
            if not settled then return finish(false, "not_settled") end
            result.stage = "compare"
            local p = g.pawn()
            local target = live or g.target_point(step.target_point)
            if p and target then
                result.start_m = math.floor(dist2d(p, target) / 100 + 0.5)
                if from then result.moved_m = math.floor(dist2d(from, p) / 100 + 0.5) end
                -- After a teleport the game can still place the party itself (seen in the Mythril Mine).
                if result.placed_by == "teleport" and dist2d(p, target) > o.arrive_cm then
                    result.placed_by = "game_after_teleport"
                end
                -- A position far from the step's start point means the placement went wrong (seen 2026-11-24: a
                -- teleport to stale coordinates left the player in a black void 7.9 km away).
                if dist2d(p, target) > o.placed_far_cm then
                    return finish(false, "placed_far_from_start", tostring(result.start_m) .. " m")
                end
            end
            -- Some steps start inside a story "action limit" (forced walk, camera held on a point; ActionLimit rows with
            -- PlayerMoveType and an interest radius) or a segment in which the main menu can't be opened. The way out
            -- is to play on (start the fight, follow the story) or walk away from the point. Reported, not refused:
            -- the mod tells the player. Right after placement the menu reads locked for a moment, so it is
            -- re-checked for up to menu_check_ms.
            local function compare()
                result.after = g.snapshot()
                result.setup_diffs = rules.compare_setup(result.before, result.after, o.ignore_setup_keys)
                if result.placed_by == "teleport" then
                    result.open[#result.open + 1] = "active_party_rejoins_on_first_move"
                end
                if #result.setup_diffs > 0 then
                    return finish(false, "setup_changed", table.concat(result.setup_diffs, "; "))
                end
                -- The guard: the party must be with the player (members catching up after a teleport get
                -- party_wait_ms). A party left in the area the player came from crashes the next save or Chapter
                -- Select once that area unloads, so this is a failure, never a note.
                result.stage = "party"
                wait_for(g, o, o.party_wait_ms, function()
                    local f = party_far(g, o.party_far_cm)
                    return f ~= nil and #f == 0
                end, function(together)
                    if finished then return end
                    if not together then
                        result.party_far = party_far(g, o.party_far_cm) or {"unknown"}
                        return finish(false, "party_left_behind", table.concat(result.party_far, " "))
                    end
                    finish(true)
                end)
            end
            if not g.main_menu_enabled then return compare() end
            wait_for(g, o, o.menu_check_ms, function() return g.main_menu_enabled() end, function(enabled)
                if finished then return end
                result.main_menu = enabled and "enabled" or "locked"
                if not enabled then result.open[#result.open + 1] = "main_menu_locked" end
                compare()
            end)
        end)
    end

    -- The jump replaces the pawn and holds the controls while it applies the step. A teleport right after the
    -- progress counter changed made the next Chapter Select load crash (three times on 2026-11-24, CSP report §9);
    -- a teleport 15 s later did not. So wait until the game is ready: not paused, field control back, a valid pawn
    -- that has stayed the same object for ready_stable_ms, and at least min_after_jump_ms since the jump.
    local function wait_ready(done)
        result.stage = "ready"
        local jumped_at, last_id, same_since = g.now_ms(), nil, nil
        wait_for(g, o, o.ready_timeout_ms, function()
            local now = g.now_ms()
            local id = g.pawn_id()
            if id == nil or g.paused() or not g.field_control() then last_id = nil; return false end
            if id ~= last_id then last_id, same_since = id, now end
            return now - same_since >= o.ready_stable_ms and now - jumped_at >= o.min_after_jump_ms
        end, done)
    end

    local function jump_to_step()
    from = g.pawn()
    result.stage = "change_chapter"
    local ok, err = g.change_chapter(step.row)
    if not ok then return finish(false, "change_chapter_failed", err) end
    result.stage = "progress"
    wait_for(g, o, o.progress_timeout_ms, function() return g.progress() == step.sort end, function(set)
        if finished then return end
        if not set then return finish(false, "progress_not_set", tostring(g.progress())) end
        wait_ready(function(ready)
            if finished then return end
            if not ready then return finish(false, "not_ready") end
            -- Did the game place the party itself (a party switch)?
            local p = g.pawn()
            if p and from and dist2d(from, p) >= o.game_moved_cm then
                result.placed_by = "game"
                live = g.target_point(step.target_point)
                return settle()
            end
            result.placed_by = "teleport"
            result.stage = "teleport"
            -- The game shifts its world origin between regions, so the start point is resolved now, in the
            -- current frame. The catalogue's x/y/z are in the frame they were read in (2026-11-24, from Junon).
            live = g.target_point(step.target_point)
            if not live then return finish(false, "start_point_not_loaded", "at teleport") end
            local tok, terr = g.teleport(live.x, live.y, live.z + o.lift_cm)
            if not tok then return finish(false, "teleport_failed", terr) end
            result.teleport_m = from and math.floor(dist2d(from, live) / 100 + 0.5) or nil
            settle()
        end)
    end)
    end

    -- A step whose own party set-up doesn't bring the party (data/gather.tsv) goes through its gather step first:
    -- ChangeChapter to that step (no teleport), wait until the party is with the player, then the step itself.
    -- Seen 2026-11-24: Chapter 2's 110 and 120 through step 100, 0 crashes in 8 trials; without, about half crashed.
    local gather = info and info.gather
    if type(gather) ~= "table" or g.progress() == gather.sort then return jump_to_step() end
    result.gather = gather.row
    result.stage = "gather"
    local gok, gerr = g.change_chapter(gather.row)
    if not gok then return finish(false, "gather_failed", "change_chapter " .. tostring(gerr)) end
    wait_for(g, o, o.progress_timeout_ms, function() return g.progress() == gather.sort end, function(set)
        if finished then return end
        if not set then return finish(false, "gather_failed", "progress " .. tostring(g.progress())) end
        wait_ready(function(ready)
            if finished then return end
            if not ready then return finish(false, "gather_failed", "not ready") end
            result.stage = "gather_party"
            wait_for(g, o, o.gather_timeout_ms, function()
                local f = party_far(g, o.gather_cm)
                return f ~= nil and #f == 0
            end, function(gathered)
                if finished then return end
                if not gathered then
                    return finish(false, "gather_failed", table.concat(party_far(g, o.gather_cm) or {"unknown"}, " "))
                end
                jump_to_step()
            end)
        end)
    end)
end

return jump
