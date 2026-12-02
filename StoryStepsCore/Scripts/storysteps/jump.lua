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
-- The world loading in around the player is hidden by a cover (storysteps/cover.lua): the game's loading screen, or
-- a camera fade, up before the first ChangeChapter and down once the player is placed and the area has streamed in.
--
-- The game is reached only through the adapter `game` (storysteps/game_ue4ss.lua in the game; a fake in the tests):
--   progress() paused() stable() in_battle() field_control() location() pawn() -> {x,y,z}|nil  pawn_id()
--   target_point(name) -> {x,y,z}|nil   change_chapter(row) -> ok, err   teleport(x,y,z) -> ok, err
--   snapshot() -> table   after(ms, fn)   now_ms()   watchdog(ms, done_fn, fire_fn)   log(msg)
--   party() -> {{name, x, y, z}, ...}|nil (members other than the controlled character)
--   cover (optional): loading_screen(show, location)  loading_screen_visible()  camera_fade(on, seconds)
local rules = require("storysteps.rules")
local cover = require("storysteps.cover")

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
    -- Members the step's own set-up places elsewhere (catalogue column elsewhere, verified in the game: data/
    -- elsewhere.tsv) pass the guard at their expected distance from the start, within these.
    elsewhere_tol_m = 75,
    elsewhere_tol_pct = 15,
    -- A landing at the step's party set-up point (catalogue setup_point) counts as placed when the point resolves
    -- and the player is within placed_far_cm of it, or, unresolved, at its distance from the start within these.
    setup_tol_m = 30,
    setup_tol_pct = 15,
    -- The cover (storysteps/cover.lua) adds: cover = "auto" | "loading_screen" | "camera" | "none", and its timings.
}
for k, v in pairs(cover.DEFAULTS) do jump.DEFAULTS[k] = v end

local function merged(opts, defaults)
    local o = {}
    for k, v in pairs(defaults or jump.DEFAULTS) do o[k] = v end
    for k, v in pairs(opts or {}) do o[k] = v end
    return o
end
jump.merged = merged

local function dist2d(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
jump.dist2d = dist2d

-- The members a step's own set-up places away from its start (the story splits the party): {Name = metres from the
-- start}, from text "Barret=528 RedXIII=528" (the catalogue's elsewhere column, or opts.elsewhere when vetting).
-- "Name=away": the story puts the member somewhere not fixed, only away from the player (2026-11-29, Chapter 8 540:
-- Cloud alone in the race waiting room, owner; the others stand where they were, 408-570 m, a different one at each
-- spot from run to run). Any distance past the guard's passes for such a member.
local function parse_elsewhere(text)
    local out = {}
    for name, m in tostring(text or ""):gmatch("([%w_]+)=(%w+)") do
        if m == "away" then out[name] = "away" elseif tonumber(m) then out[name] = tonumber(m) end
    end
    return out
end
jump.parse_elsewhere = parse_elsewhere

-- Party members further than max_cm from the player: list of "Name=123m", or nil when the game can't say. A member
-- named in elsewhere ({Name = metres}) is allowed far when standing where the story put them: their distance within
-- tol_m or tol_pct of the expected one. Allowed members are added to allowed (a list of "Name=123m") when given.
-- Returns the list of far members ({} when together), or nil and why the party couldn't be read ("no_pawn": the
-- player's pawn unreadable; "no_party": the member list unreadable).
local function party_far(g, max_cm, elsewhere, tol_m, tol_pct, allowed)
    if not g.party then return {} end
    local p, members = g.pawn(), g.party()
    if not p then return nil, "no_pawn" end
    if not members then return nil, "no_party" end
    local far = {}
    for _, m in ipairs(members) do
        local d = dist2d(p, m)
        if d > max_cm then
            local text = string.format("%s=%dm", tostring(m.name), math.floor(d / 100 + 0.5))
            local want = elsewhere and elsewhere[tostring(m.name)]
            local away = want == "away"
            local tol = want and not away and math.max(tol_m or 0, want * (tol_pct or 0) / 100)
            if away or (want and math.abs(d / 100 - want) <= tol) then
                if allowed then allowed[#allowed + 1] = text end
            else
                far[#far + 1] = text
            end
        end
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
    if progress == step.progress then return nil, "already_at_step", nil, info end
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
jump.wait_for = wait_for

-- The game is ready after a jump: not paused, field control back, a valid pawn that has stayed the same object for
-- ready_stable_ms, and at least min_after_jump_ms since the call. A teleport right after the progress counter changed
-- made the next Chapter Select load crash (three times on 2026-11-24, CSP report §9); a teleport 15 s later did not.
-- R: the run. done(ready).
local function wait_ready(R, done, timeout_ms)
    local g, o = R.g, R.o
    if R.result.stage ~= "gather" then R.result.stage = "ready" end
    local jumped_at, last_id, same_since = g.now_ms(), nil, nil
    local stuck_id, stuck_since
    wait_for(g, o, timeout_ms or o.ready_timeout_ms, function()
        local now = g.now_ms()
        if g.in_battle and g.in_battle() then R.result.fought = true end
        local id = g.pawn_id()
        -- Under the cover, a pawn that stays put without field control (not paused) may be the cover's doing: after
        -- cover_control_ms the cover comes down and the wait goes on as without it.
        if id ~= nil and not g.paused() and not g.field_control() and R.cover and not R.cover.hidden then
            if id ~= stuck_id then stuck_id, stuck_since = id, now end
            if now - stuck_since >= (o.cover_control_ms or 6000) then
                R.result.open[#R.result.open + 1] = "cover_dropped_no_field_control"
                R.cover.hide("no_field_control")
            end
        else
            stuck_id = nil
        end
        if id == nil or g.paused() or not g.field_control() then last_id = nil; return false end
        if id ~= last_id then last_id, same_since = id, now end
        return now - same_since >= o.ready_stable_ms and now - jumped_at >= o.min_after_jump_ms
    end, done)
end
jump.wait_ready = wait_ready

-- A run: the shared state of one jump. R.finish() takes the cover down and reports exactly once with
--   {ok=bool, reason=, detail=, stage=, row=, area=, placed_by=, teleport_m=, start_m=, moved_m=, before=, after=,
--    setup_diffs={...}, open={...}, cover=, cover_fallback=, cover_hidden_by=, ...}.
function jump.new_run(ctx, row, o, on_done, info, kind)
    local g = ctx.game
    local R = {g = g, o = o, ctx = ctx, finished = false}
    R.result = {row = row, open = {}, area = info and info.area, stage = "check"}
    R.cover = cover.new(g, o, R.result)
    function R.finish(ok, why, extra)
        if R.finished then return end
        R.finished = true
        R.cover.hide("finished")
        local result = R.result
        result.ok, result.reason, result.detail = ok, why, extra
        g.log(string.format("%s %s: %s%s", kind or "jump", row, ok and "ok" or ("failed " .. tostring(why)),
            extra and (" (" .. tostring(extra) .. ")") or ""))
        on_done(result)
    end
    return R
end

-- The placement tail shared by the teleport jump and the location jump: wait until the pawn stands still, check the
-- live start point, let the area stream in and take the cover down, then compare the set-up, check the party and the
-- main menu. Uses R.step, R.from (the pawn before), R.live (the start point in the current frame, or nil).
-- o.key_items = "report" lists key-item differences under open instead of failing (the location jump: Chapter
-- Select's own reset may change them).
function jump.settle(R)
    local g, o, step, result, finish = R.g, R.o, R.step, R.result, R.finish
    result.stage = "settle"
    local last_z
    wait_for(g, o, o.settle_timeout_ms, function()
        local p = g.pawn()
        if not p then last_z = nil; return false end
        local settled = last_z ~= nil and math.abs(p.z - last_z) <= o.settle_dz_cm
        last_z = p.z
        return settled
    end, function(settled)
        if R.finished then return end
        if not settled then return finish(false, "not_settled") end
        result.stage = "compare"
        local p = g.pawn()
        local target = R.live or g.target_point(step.target_point)
        if p and target then
            result.start_m = math.floor(dist2d(p, target) / 100 + 0.5)
            if R.from then result.moved_m = math.floor(dist2d(R.from, p) / 100 + 0.5) end
            -- After a teleport the game can still place the party itself (seen in the Mythril Mine).
            if result.placed_by == "teleport" and dist2d(p, target) > o.arrive_cm then
                result.placed_by = "game_after_teleport"
            end
            -- A position far from the step's start point means the placement went wrong (seen 2026-11-24: a
            -- teleport to stale coordinates left the player in a black void 7.9 km away).
            -- Unless the step's own party set-up put the party at its point (catalogue setup_point, "point@metres"):
            -- the game starts such steps there (2026-11-26, Chapter 3 050 at the Cave points, 060 at the Bank).
            -- Not for steps whose set-up point is where members wait apart (elsewhere): that isn't the player's.
            if dist2d(p, target) > o.placed_far_cm then
                local point, metres = tostring(step.setup_point or ""):match("^([%w_]+)@(%d+)$")
                local accepted = false
                -- An owner-confirmed landing (observed_<row>) is the player's own spot, so it holds with members
                -- elsewhere too (Chapter 12 100: the arrival 31 m out, the others away; owner 2026-11-29).
                if point and ((step.elsewhere or "") == "" or point:find("^observed_")) then
                    -- An owner-confirmed landing (data/setup_points.tsv, "observed_<row>@metres") has no point to
                    -- look up: the game answers a name it doesn't know with a location, not "not loaded" (Chapter 9
                    -- 640 failed placed_far_from_start 53 m that way, 2026-11-28). Checked by distance only.
                    -- So does an action name (act..._SetPos_...: Chapter 9 610/620, 2026-11-29, where Tifa landed at
                    -- the TifaRealize spots' 524/291 m but the name "resolved" elsewhere): only point names are looked up.
                    local lookup = not point:find("^observed_") and not point:find("^act")
                    local live = lookup and g.target_point(point) or nil
                    if live and dist2d(p, live) <= o.placed_far_cm then
                        accepted, result.placed_at = true, "party_setup_point"
                    elseif not live and math.abs(result.start_m - tonumber(metres))
                        <= math.max(o.setup_tol_m, tonumber(metres) * o.setup_tol_pct / 100) then
                        accepted, result.placed_at = true, "party_setup_distance"
                    end
                end
                if not accepted then
                    return finish(false, "placed_far_from_start", tostring(result.start_m) .. " m")
                end
                result.open[#result.open + 1] = "placed_by_party_setup"
            end
        end
        -- The area around the start point has streamed in (IsStable held): the cover comes down.
        result.stage = "reveal"
        R.cover.reveal(function()
            if R.finished then return end
            -- Some steps start inside a story "action limit" (forced walk, camera held on a point; ActionLimit rows
            -- with PlayerMoveType and an interest radius) or a segment in which the main menu can't be opened. The
            -- way out is to play on (start the fight, follow the story) or walk away from the point. Reported, not
            -- refused: the mod tells the player. Right after placement the menu reads locked for a moment, so it is
            -- re-checked for up to menu_check_ms.
            local function compare()
                result.stage = "compare"
                result.after = g.snapshot()
                local diffs = rules.compare_setup(result.before, result.after, o.ignore_setup_keys)
                if result.fought then
                    local gains
                    diffs, gains = rules.drop_gains(diffs)
                    if #gains > 0 then result.open[#result.open + 1] = "battle_rewards_not_compared" end
                end
                if R.skip_setup_compare then
                    -- A jump between Zack's segment and Cloud's world (locjump.lua): another record set.
                    diffs = {}
                    result.open[#result.open + 1] = "setup_not_compared_record_switch"
                end
                if o.key_items == "report" then
                    local kept, keys = {}, {}
                    for _, d in ipairs(diffs) do
                        if d:match("^items%.key_") then keys[#keys + 1] = d else kept[#kept + 1] = d end
                    end
                    diffs = kept
                    if #keys > 0 then
                        result.key_item_changes = keys
                        result.open[#result.open + 1] = "key_items_changed"
                    end
                end
                result.setup_diffs = diffs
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
                local elsewhere = parse_elsewhere(o.elsewhere or (step and step.elsewhere))
                -- Every reading is counted, so a failure says what the guard saw (13_270, 2026-12-02: "(unknown)", the
                -- party unreadable at the last reading, 2 of 3 runs over a normal arrival).
                local reads = {polls = 0, unread = 0, why = nil, last_far = nil}
                wait_for(g, o, o.party_wait_ms, function()
                    local f, why = party_far(g, o.party_far_cm, elsewhere, o.elsewhere_tol_m, o.elsewhere_tol_pct)
                    reads.polls = reads.polls + 1
                    if f == nil then
                        reads.unread, reads.why = reads.unread + 1, why
                    else
                        reads.last_far = f
                    end
                    return f ~= nil and #f == 0
                end, function(together)
                    if R.finished then return end
                    local allowed = {}
                    local f, why = party_far(g, o.party_far_cm, elsewhere, o.elsewhere_tol_m, o.elsewhere_tol_pct,
                        allowed)
                    if #allowed > 0 then
                        result.party_elsewhere = allowed
                        result.open[#result.open + 1] = "party_placed_elsewhere_by_story"
                    end
                    result.party_reads = string.format("%d polls, %d unreadable%s", reads.polls, reads.unread,
                        reads.why and (" (" .. reads.why .. ")") or "")
                    if not together then
                        -- The members last seen far, by name; or why the party couldn't be read at all.
                        local far = f or reads.last_far
                        if far == nil or #far == 0 then
                            far = {"party unreadable: " .. tostring(why or reads.why) .. ", " .. result.party_reads}
                        elseif f == nil then
                            far[#far + 1] = "(last reading: " .. tostring(why) .. ")"
                        end
                        result.party_far = far
                        return finish(false, "party_left_behind", table.concat(result.party_far, " "))
                    end
                    finish(true)
                end)
            end
            if not g.main_menu_enabled then return compare() end
            result.stage = "menu"
            wait_for(g, o, o.menu_check_ms, function() return g.main_menu_enabled() end, function(enabled)
                if R.finished then return end
                result.main_menu = enabled and "enabled" or "locked"
                if not enabled then result.open[#result.open + 1] = "main_menu_locked" end
                compare()
            end)
        end)
    end)
end

-- Run the jump. on_done(result) is called exactly once (see jump.new_run). The checks run first; nothing is changed
-- when they fail. A watchdog reports jump_stalled if a step of the sequence never calls back (a game error inside a
-- callback can't be caught from Lua).
function jump.run(ctx, row, opts, on_done)
    local o = merged(opts)
    local g = ctx.game
    local step, reason, detail, info = jump.check(ctx, row, o)
    local R = jump.new_run(ctx, row, o, on_done, info)
    local result, finish = R.result, R.finish
    if not step then return finish(false, reason, detail) end
    R.step = step
    if g.watchdog then
        g.watchdog(o.stall_ms, function() return R.finished end,
            function() finish(false, "jump_stalled", "stage=" .. tostring(result.stage)) end)
    end

    result.stage = "snapshot"
    result.before = g.snapshot()
    R.from = g.pawn()

    local function jump_to_step()
        R.from = g.pawn()
        result.stage = "change_chapter"
        local ok, err = g.change_chapter(step.row)
        if not ok then return finish(false, "change_chapter_failed", err) end
        result.stage = "progress"
        wait_for(g, o, o.progress_timeout_ms, function() return g.progress() == step.progress end, function(set)
            if R.finished then return end
            if not set then return finish(false, "progress_not_set", tostring(g.progress())) end
            wait_ready(R, function(ready)
                if R.finished then return end
                if not ready then return finish(false, "not_ready") end
                -- Did the game place the party itself (a party switch)?
                local p, from = g.pawn(), R.from
                if p and from and dist2d(from, p) >= o.game_moved_cm then
                    result.placed_by = "game"
                    R.live = g.target_point(step.target_point)
                    return jump.settle(R)
                end
                result.placed_by = "teleport"
                result.stage = "teleport"
                -- The game shifts its world origin between regions, so the start point is resolved now, in the
                -- current frame. The catalogue's x/y/z are in the frame they were read in (2026-11-24, from Junon).
                R.live = g.target_point(step.target_point)
                if not R.live then return finish(false, "start_point_not_loaded", "at teleport") end
                local tok, terr = g.teleport(R.live.x, R.live.y, R.live.z + o.lift_cm)
                if not tok then return finish(false, "teleport_failed", terr) end
                result.teleport_m = from and math.floor(dist2d(from, R.live) / 100 + 0.5) or nil
                jump.settle(R)
            end)
        end)
    end

    -- A step whose own party set-up doesn't bring the party (data/gather.tsv) goes through its gather step first:
    -- ChangeChapter to that step (no teleport), wait until the party is with the player, then the step itself.
    -- Seen 2026-11-24: Chapter 2's 110 and 120 through step 100, 0 crashes in 8 trials; without, about half crashed.
    local function start()
        local gather = info and info.gather
        if type(gather) ~= "table" or g.progress() == gather.progress then return jump_to_step() end
        result.gather = gather.row
        result.stage = "gather"
        local gok, gerr = g.change_chapter(gather.row)
        if not gok then return finish(false, "gather_failed", "change_chapter " .. tostring(gerr)) end
        wait_for(g, o, o.progress_timeout_ms, function() return g.progress() == gather.progress end, function(set)
            if R.finished then return end
            if not set then return finish(false, "gather_failed", "progress " .. tostring(g.progress())) end
            wait_ready(R, function(ready)
                if R.finished then return end
                if not ready then return finish(false, "gather_failed", "not ready") end
                result.stage = "gather_party"
                wait_for(g, o, o.gather_timeout_ms, function()
                    local f = party_far(g, o.gather_cm)
                    return f ~= nil and #f == 0
                end, function(gathered)
                    if R.finished then return end
                    if not gathered then
                        return finish(false, "gather_failed",
                            table.concat(party_far(g, o.gather_cm) or {"unknown"}, " "))
                    end
                    jump_to_step()
                end)
            end)
        end)
    end

    -- The cover goes up before anything changes and comes down once the player is placed and the area has streamed
    -- in (jump.settle), or when the run finishes, whichever is first.
    result.stage = "cover"
    R.cover.show(step.location, function()
        if R.finished then return end
        start()
    end)
end

return jump
