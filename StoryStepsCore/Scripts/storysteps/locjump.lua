-- The game's own location jump to a step (docs/LOCATION-JUMP.md): vanilla Chapter Select's path, started on one of
-- the shared pak's per-step StoryJump rows. The world, the party and the level are rebuilt behind the game's own
-- loading screen, so no state is left in an unloaded area and any level (Midgar, the Gold Saucer, interiors) works.
--
-- How it starts (read in the disassembly of Epic 1.005, 2026-11-25; not yet seen in the game):
--   UEndChapterSelectMenu reads every StoryJump row name into a list when it opens and shows one cell per row.
--   OnChapterListPressedItem(i) opens the vanilla prompts (keep progress / reset, difficulty); the menu then fades
--   out and requests a location jump to row i's LocationId with its ChapterID and selectChapter set, without a
--   target point, so the player lands on the Chapter row's debugTargetPointName. The pak's `<step>_L` row is the
--   cleaned step row under another name (same sort and start point), with a ChapterReset clone of the chapter's
--   chain head: the jump is a vanilla chapter reset that lands on the step.
--   That path does not run the step row's debug actions (probe P1b), so afterwards the core applies the step's own
--   state with ChangeChapter(<step>, Debug=true) on the cleaned row, which moves nobody.
--
-- Preconditions: the vanilla Chapter Select menu is open (CSP's flow) and the pak has the location-jump rows. The
-- player answers the vanilla prompts; cancelling them is reported as `location_jump_cancelled`.
--
-- Adapter calls on top of storysteps/jump.lua's: cs_menu_open() -> bool, cs_menu_rows() -> n|nil (cells the menu's
-- list shows), cs_press(index) -> ok, err, loading_screen_visible() -> bool (optional).
local jump = require("storysteps.jump")

local locjump = {}

locjump.VANILLA_ROWS = 14 -- vanilla StoryJump rows; the pak's rows follow (catalogue column lj_index)

locjump.DEFAULTS = {
    start_timeout_ms = 300000, -- the player answers the vanilla prompts, then the load (Kalm took 74 s in a fast travel)
    cancel_ms = 30000,         -- menu closed, no loading screen, same pawn, same progress this long: cancelled
                               -- (generous: the menu's fade-out comes before the old world is torn down)
    menu_poll_ms = 2000,       -- ... the menu's open state read at most this often (a look-up by path, 26-49 ms)
    arrive_stable_ms = 3000,   -- the new pawn must stay the same object this long before field calls are made
    arrive_timeout_ms = 180000,-- from the jump starting to the new pawn standing in the new world
    lj_ready_timeout_ms = 120000, -- for field control after arrival (a chapter-start scene may play first)
    apply_step = true,         -- apply the step's own state afterwards (ChangeChapter(step, Debug=true))
    -- Apply once more when the step's check flag reads unset after the first apply. Off: it didn't help where it was
    -- meant to (Chapter 6 0300/0411/0651, 2026-11-27 Evidence-20261127c: two applies, step_flag still false).
    reapply_on_flag = false,
    post_flags_delay_ms = 4000, -- after the applied step is ready, before writing its post_flags (the level settles)
    post_flags_check_ms = 5000, -- then read them again; a cleared list is written once more
    key_items = "report",      -- Chapter Select's own reset may change key items: listed under open, not a failure
    stall_ms = 600000,         -- the whole run, prompts included
    party_wait_ms = 60000,     -- the party guard's wait: after a location jump from Chapter 12 (2026-11-25), the old
                               -- world's Yuffie actor stood visible 1.4 km off for 20-38 s after arrival, then went
}

local function defaults()
    local d = {}
    for k, v in pairs(jump.DEFAULTS) do d[k] = v end
    for k, v in pairs(locjump.DEFAULTS) do d[k] = v end
    return d
end

-- Everything that must hold before pressing. Returns step, nil, nil, info; or nil, reason, detail, info.
-- ctx: {catalogue=, game=, marker=, pak_installed=, rows_total=} (rows_total: the menu's row count before a mod hid
-- the pak's rows, see api:hide_location_rows).
function locjump.check(ctx, row, opts)
    local o = jump.merged(opts, defaults())
    local info = {}
    if ctx.marker and ctx.marker.set then return nil, "return_pending", nil, info end
    if not ctx.pak_installed then return nil, "pak_missing", nil, info end
    local step = ctx.catalogue:get(row)
    if not step then return nil, "unknown_step", nil, info end
    if step.type ~= 1 then return nil, "not_a_step", nil, info end
    if step.dev and not o.allow_dev then return nil, "dev_step", nil, info end
    -- The location jump's own gaps (lj_gap; an older catalogue without the column: gap). Its ChapterReset clone gives
    -- the chocobo whistle back, so that gap doesn't hold here.
    local gaps = step.lj_gap or step.gap
    if #gaps > 0 and not o.allow_gaps then return nil, "known_gap", table.concat(gaps, ","), info end
    if not step.lj_index or step.lj_row == "" then return nil, "no_location_jump_row", nil, info end
    local g = ctx.game
    -- requires_any (data/requires_flag.tsv): at least one of these story flags must be set (Chapter 12's date-partner
    -- steps keep the player's partner, owner 2026-11-27, and can't run with none).
    if type(step.requires_any) == "table" and #step.requires_any > 0 then
        local any = false
        for _, f in ipairs(step.requires_any) do
            if g.is_flag and g.is_flag(f) then any = true; break end
        end
        if not any then return nil, "requires_flag_unset", table.concat(step.requires_any, ","), info end
    end
    if not g.cs_menu_open or not g.cs_menu_open() then return nil, "chapter_select_closed", nil, info end
    -- The menu lists every StoryJump row: fewer rows than the step's index means the installed pak has no
    -- location-jump rows (an older core pak).
    local total = ctx.rows_total or (g.cs_menu_rows and g.cs_menu_rows())
    info.rows_total = total
    if total ~= nil and total <= step.lj_index then
        return nil, "pak_without_location_rows", tostring(total) .. " rows", info
    end
    info.progress = g.progress()
    if info.progress == nil then return nil, "progress_unknown", nil, info end
    return step, nil, nil, info
end

-- Run it. Returns the run (R.cancel() ends the wait for the prompts). on_done(result) exactly once; result as jump.run's, with placed_by = "location_jump", plus
-- progress_before, jump_seen_by ("pawn"|"progress"|"loading"), step_state ("applied"|"skipped"), step_flag
-- (true|false|nil) and the cover fields for the apply stage.
function locjump.run(ctx, row, opts, on_done)
    local o = jump.merged(opts, defaults())
    local g = ctx.game
    local step, reason, detail, info = locjump.check(ctx, row, o)
    local R = jump.new_run(ctx, row, o, on_done, info, "location jump")
    local result, finish = R.result, R.finish
    function R.cancel() end
    -- Owner, 2026-11-27: a step that arrives inside a story scene or a forced fight passes "if the scene starts
    -- correctly and play continues". When a ready-wait runs out while the game, at the step's progress, is plainly in
    -- a fight or a scene (not paused, no field control), the jump is reported done with a note instead of failing
    -- (Chapter 13 230: a scene after the apply; 250: a fight on arrival; 2026-11-27, Evidence-20261127k). The caller
    -- (the vet tool, or the player) sees play go on; a stuck game shows no fight and no scene ending.
    local function in_scene_or_fight()
        if not step then return nil end
        local p = g.progress()
        if p ~= step.progress and p ~= (step.lj_progress or step.progress) then return nil end
        if g.in_battle and g.in_battle() then return "arrived_in_fight" end
        if g.paused and not g.paused() and g.field_control and not g.field_control() then return "arrived_in_scene" end
        return nil
    end
    local function finish_in_scene(note, stage)
        result.placed_by = result.placed_by or "location_jump"
        result.step_state = result.step_state or stage
        result.open[#result.open + 1] = note
        return finish(true, nil, note)
    end
    if not step then finish(false, reason, detail); return R end
    R.step = step
    if g.watchdog then
        g.watchdog(o.stall_ms, function() return R.finished end,
            function() finish(false, "jump_stalled", "stage=" .. tostring(result.stage)) end)
    end

    result.stage = "snapshot"
    result.before = g.snapshot()
    -- Zack's segment (4000-MIDGR: the Zack rows and Chapter 14's own start) keeps its own party records: every Cloud
    -- party member reads level 1 there and gil 0 (2026-11-27, Evidence-20261127h). A jump between it and Cloud's world
    -- swaps the record set, so comparing them would be a false setup_changed; it is skipped and reported.
    local ok_loc, here = pcall(function() return g.location and g.location() end)
    result.before_location = ok_loc and here or nil
    local function zack(l) return type(l) == "string" and l:find("^4000%-") ~= nil end
    if result.before_location and zack(result.before_location) ~= zack(step.location) then
        R.skip_setup_compare = true
    end
    result.progress_before = info.progress
    local pawn0 = g.pawn_id()

    result.stage = "press"
    -- opts.pressed: the player already pressed the step's row in the menu (Chapter Select Plus's steps page draws
    -- the step rows in the vanilla list); the core only watches the jump and applies the step.
    if o.pressed then
        result.pressed_by = "player"
    else
        local ok, err = g.cs_press(step.lj_index)
        if not ok then finish(false, "press_failed", err); return R end
    end
    -- The caller may end the wait while the prompts are open (the player backed out to the menu): R.cancel().
    function R.cancel()
        if result.stage == "prompts" then finish(false, "location_jump_cancelled", "by the caller") end
    end

    -- 1. The prompts, then the jump. The jump has begun when the pawn is replaced (or gone), the loading screen is
    -- up, or the progress counter moves to the step. Only light reads here: the field manager is torn down and
    -- rebuilt during the jump, and some field calls read it without a null check (docs/CORE.md, start-up crash).
    result.stage = "prompts"
    local idle_since
    -- Whether the menu is open is a look-up by path (26-49 ms on the game thread, game_ue4ss.lua), so it is read at
    -- most every menu_poll_ms. It only starts the cancel_ms count, which can end that much later; the jump itself is
    -- seen by the reads above, every poll.
    local menu_open, menu_read_at = true, nil
    jump.wait_for(g, o, o.start_timeout_ms, function()
        local id = g.pawn_id()
        if id == nil or id ~= pawn0 then result.jump_seen_by = "pawn"; return true end
        if g.loading_screen_visible and g.loading_screen_visible() then result.jump_seen_by = "loading"; return true end
        local p = g.progress()
        if p ~= result.progress_before and p == step.progress then result.jump_seen_by = "progress"; return true end
        -- Cancelled: the menu has closed and nothing is happening.
        local t = g.now_ms()
        if menu_read_at == nil or t - menu_read_at >= o.menu_poll_ms then menu_open, menu_read_at = g.cs_menu_open(), t end
        if not menu_open then
            local now = g.now_ms()
            idle_since = idle_since or now
            if now - idle_since >= o.cancel_ms then result.cancelled = true; return true end
        else
            idle_since = nil
        end
        return false
    end, function(started)
        if R.finished then return end
        if result.cancelled then return finish(false, "location_jump_cancelled") end
        if not started then return finish(false, "location_jump_not_seen", "progress " .. tostring(g.progress())) end

        -- 2. Arrival: a new pawn that stays the same object, then the usual ready-wait (field control, unpaused).
        -- One continuous load (owner, 2026-11-30: the area showed in its old state between the game's load and
        -- ours): the cover goes up before the game's own loading screen goes (below) and stays through the ready-wait,
        -- the step's apply and the settle. From then the loading screen on show is ours, not the game's still
        -- loading. Where the cover leaves the player without field control (seen at 8_600), the ready-wait drops it
        -- (jump.wait_ready).
        -- The demo recordings (2026-11-30 and 2026-12-01, 10_030) still showed the area for 1.0 s between the two
        -- loads: the cover went up ~1 s after the game's own loading screen had gone (every game read here starts with
        -- an object search, 100-140 ms, so a poll takes ~0.6 s; the loading screen's visibility lags the picture too).
        -- With the cover off, the area showed from the game's load end until ours (2026-12-01, Evidence-20261201a).
        -- A second loading screen raised under the game's own is taken down by the game's HideLoadingScreen at the
        -- load's end (11 s of the area, same day). So under the load, once the player is back (pawn, unpaused), a
        -- black fade filter of the game's own (UEndMenuAPI.AddFadeFilter: not the loading screen's widget) goes up; at
        -- the load's end the cover goes up and the black comes down once the cover shows. A step that arrives in a
        -- scene (11_560: the pawn goes again under the load, or the load ends into a scene) gets the black down at
        -- once and no cover (as 0.3.2).
        result.stage = "arrive"
        local last_id, same_since
        local function ours() return R.cover_early and not R.cover.hidden end
        local function screens() -- loading screens on show, ours included
            if g.loading_screens_visible then return g.loading_screens_visible() end
            return (g.loading_screen_visible and g.loading_screen_visible()) and 1 or 0
        end
        local function cover_now()
            R.cover_early = true
            R.cover.show(step.location, function() R.cover.black_off("covered") end)
        end
        jump.wait_for(g, o, o.arrive_timeout_ms, function()
            local loading = screens() > (ours() and 1 or 0)
            local id, paused = g.pawn_id(), g.paused()
            local now = g.now_ms()
            if o.cover_from_jump and not R.cover_early and loading then
                if id ~= nil and not paused then R.cover.black_on() else R.cover.black_off("scene_under_load") end
            end
            if id == nil or paused or loading then
                if not loading then R.cover.black_off("arrived_in_scene") end
                last_id = nil; return false
            end
            -- A normal arrival: cover now (the black, if up, comes down once the cover shows).
            if o.cover_from_jump and not R.cover_early then cover_now() end
            if id ~= last_id then last_id, same_since = id, now end
            return now - same_since >= o.arrive_stable_ms
        end, function(arrived)
            if R.finished then return end
            if not arrived then
                local note = in_scene_or_fight()
                if note then return finish_in_scene(note, "not_applied") end
                return finish(false, "arrival_not_seen", "progress " .. tostring(g.progress()))
            end
            jump.wait_ready(R, function(ready)
                if R.finished then return end
                if not ready then
                    local note = in_scene_or_fight()
                    if note then return finish_in_scene(note, "not_applied") end
                    return finish(false, "not_ready", "after the location jump")
                end
                result.placed_by = "location_jump"
                local p = g.progress()
                local want = step.lj_progress or step.progress
                if p ~= want then
                    -- Another row was jumped to: the pak and the catalogue disagree on the menu index.
                    return finish(false, "wrong_row_jumped", "progress " .. tostring(p) .. ", expected " .. want)
                end
                R.from = g.pawn()
                R.live = g.target_point(step.target_point)

                -- 3. The step's own state (flags, party, objective): ChangeChapter on the cleaned row, under the
                -- cover, then the ready-wait again. No teleport: the location jump has placed the player.
                if not o.apply_step then
                    result.step_state = "skipped"
                    return jump.settle(R)
                end
                result.stage = "cover"
                R.cover.show(step.location, function()
                    if R.finished then return end
                    result.stage = "apply"
                    -- Some levels run their own ChangeChapter to the step on arrival (an assign state's Type 201
                    -- action, e.g. Chapter 6 0300/0411/0651's act2100_ChapterStart_COSTA_Ch06_NNN), after ours and
                    -- without the Debug arrays: the step's story flags are reset again and the arrival has no
                    -- objective (2026-11-27, Evidence-20261127c: step_flag false, objective_main_chapter_inactive).
                    -- With reapply_on_flag, an unset check flag gets one more apply (tried 2026-11-27: the level's
                    -- own ChangeChapter wiped the second apply's flags too, so it is off by default).
                    -- Rows with post_flags (catalogue; data/post_flags.json): the level's own ChangeChapter resets
                    -- the step's flags whatever we apply, so they are written directly once it has settled, read
                    -- back, and checked again a little later (written once more if cleared).
                    local function differ(list)
                        local bad = {}
                        for _, f in ipairs(list) do
                            if g.is_flag(f.name) ~= f.value then bad[#bad + 1] = f.name end
                        end
                        return bad
                    end
                    local function write(list)
                        for _, f in ipairs(list) do g.set_flag(f.name, f.value) end
                    end
                    local function post_flags(done)
                        local list = step.post_flags
                        if type(list) ~= "table" or #list == 0 then return done() end
                        if not g.set_flag then
                            result.open[#result.open + 1] = "post_flags_unwritable"
                            return done()
                        end
                        g.after(o.post_flags_delay_ms, function()
                            if R.finished then return end
                            write(list)
                            local bad = differ(list)
                            result.post_flags = (#list - #bad) .. "/" .. #list
                            if #bad > 0 then return finish(false, "post_flags_unset", table.concat(bad, " ")) end
                            g.after(o.post_flags_check_ms, function()
                                if R.finished then return end
                                if #differ(list) == 0 then return done() end
                                write(list)
                                result.open[#result.open + 1] = "post_flags_rewritten"
                                g.after(o.post_flags_check_ms, function()
                                    if R.finished then return end
                                    local lost = differ(list)
                                    if #lost > 0 then return finish(false, "post_flags_lost", table.concat(lost, " ")) end
                                    done()
                                end)
                            end)
                        end)
                    end
                    local function apply(n)
                        local cok, cerr = g.change_chapter(step.row)
                        if not cok then return finish(false, "apply_failed", cerr) end
                        jump.wait_ready(R, function(again)
                            if R.finished then return end
                            if not again then
                                local note = in_scene_or_fight()
                                if note then return finish_in_scene(note, "applied") end
                                return finish(false, "not_ready", "after applying the step")
                            end
                            result.step_state = "applied"
                            result.applied = n
                            post_flags(function()
                                if R.finished then return end
                                if step.lj_flag and step.lj_flag ~= "" and g.is_flag then
                                    result.step_flag = g.is_flag(step.lj_flag)
                                    if not result.step_flag and n == 1 and o.reapply_on_flag then return apply(2) end
                                    if not result.step_flag then result.open[#result.open + 1] = "step_flag_not_set" end
                                end
                                if g.progress() ~= step.progress then
                                    return finish(false, "progress_changed", "progress " .. tostring(g.progress()))
                                end
                                R.live = g.target_point(step.target_point) or R.live
                                jump.settle(R)
                            end)
                        end)
                    end
                    apply(1)
                end)
            end, o.lj_ready_timeout_ms)
        end)
    end)
    return R
end

return locjump
