-- Offline tests for the Story Steps core. Run by tests/run_tests.py (Lua 5.4 through lupa).
-- CATALOGUE_TEXT is set by the runner to the generated StoryStepsCore/catalogue.tsv.
local util = require("storysteps.util")
local catalogue = require("storysteps.catalogue")
local handshake = require("storysteps.handshake")
local rules = require("storysteps.rules")
local jump = require("storysteps.jump")
local api = require("storysteps.api")
local fake = require("fake_game")

local results = {}
local function test(name, fn)
    local ok, err = pcall(fn)
    results[#results + 1] = (ok and "ok   " or "FAIL ") .. name .. (ok and "" or (": " .. tostring(err)))
end
local function eq(a, b, msg)
    if a ~= b then error(string.format("%s: expected %s, got %s", msg or "value", tostring(b), tostring(a)), 2) end
end

-- util ------------------------------------------------------------------------------------------------------------
test("versions compare numerically", function()
    eq(util.compare_versions("0.10.0", "0.9.9"), 1)
    eq(util.compare_versions("1.0", "1.0.0"), 0)
    eq(util.compare_versions("0.1.0", "0.2"), -1)
end)
test("split keeps empty fields", function()
    local p = util.split("a\t\tb\t", "\t")
    eq(#p, 4); eq(p[2], ""); eq(p[3], "b")
end)

-- catalogue -------------------------------------------------------------------------------------------------------
local cat = catalogue.parse(CATALOGUE_TEXT)
test("catalogue has 14 chapters and the probed step", function()
    local n = 0
    for _ in pairs(cat.chapters) do n = n + 1 end
    eq(n, 14, "chapters")
    local s = cat:get("Chapt_0002_030")
    eq(s.type, 1); eq(s.chapter, "Chapt_0002"); eq(s.chapter_no, 2); eq(s.sort, 2030)
    eq(s.target_point, "Start_Chapt_0002_030"); eq(s.in_start_area, true); eq(s.csp, "probe")
    eq(math.floor(s.x), 65692)
    assert(cat:get("Chapt_0002_120").note:find("main menu locked", 1, true), "120 carries its note")
end)
test("chapter 2 start-area offer excludes the whistle gap and dev rows", function()
    local names = {}
    for _, r in ipairs(cat:offered("Chapt_0002")) do names[#names + 1] = r.row end
    local list = table.concat(names, ",")
    eq(list:find("Chapt_0002_030", 1, true) ~= nil, true, "030 offered")
    eq(list:find("Chapt_0002_140", 1, true), nil, "140 not offered")
    eq(#cat:get("Chapt_0002_140").gap, 1, "140 gap")
    eq(cat:get("Chapt_0002_140").gap[1], "whistle")
end)
test("steps come in story order", function()
    local last = -1
    for _, r in ipairs(cat:steps_of("Chapt_0009")) do
        assert(r.sort >= last, "order"); last = r.sort
    end
end)
test("unloaded start points are unknown, not zero", function()
    local s = cat:get("Chapt_0005_020")
    eq(s.x, nil, "x"); eq(s.in_start_area, false)
end)

-- handshake -------------------------------------------------------------------------------------------------------
test("no marker allows everything", function()
    local m = handshake.parse(nil)
    eq(m.set, false); eq(handshake.allows(m, "csp_jump"), true); eq(handshake.live_value(m), "")
    eq(handshake.startup_action(m, true), "none")
end)
test("pending marker blocks and is left to its owner", function()
    local m = handshake.parse("format=1\nowner=BossRematch\nstate=pending\nreturn_dir=C:\\x\nreturn_slot=13\nsince=5\n")
    eq(m.set, true); eq(m.state, "pending"); eq(m.return_slot, 13)
    local ok, why = handshake.allows(m, "save"); eq(ok, false); eq(why, "return_pending")
    eq(handshake.startup_action(m, true), "owner"); eq(handshake.startup_action(m, false), "block")
end)
test("restored marker is cleared at start, CRLF and unknown keys accepted", function()
    local m = handshake.parse("format=1\r\nowner=BossRematch\r\nstate=restored\r\nnew_key=1\r\n")
    eq(m.state, "restored"); eq(handshake.startup_action(m, false), "clear")
end)
test("unreadable or newer markers block", function()
    local m = handshake.parse("garbage")
    eq(m.set, true); eq(m.state, "pending"); eq(handshake.startup_action(m, true), "block")
    m = handshake.parse("format=2\nowner=BossRematch\nstate=restored\n")
    eq(m.newer_format, true); eq(handshake.startup_action(m, true), "block")
end)

-- rules -----------------------------------------------------------------------------------------------------------
test("Hard only when Chapter Select is unlocked", function()
    eq(#rules.difficulties(function() return false end), 3)
    local d = rules.difficulties(function(f) return f == "stfComn_Release_ChapterSelect" end)
    eq(#d, 4); eq(d[4], "Hard")
end)
test("set-up comparison lists changes and honours ignores", function()
    local a = {members = {Cloud = {Level = 50}}, items = {gil = 6746, key_ChocoboWhistle = 0}}
    local b = {members = {Cloud = {Level = 15}}, items = {gil = 4000, key_ChocoboWhistle = 1}}
    local d = rules.compare_setup(a, b, {["items.key_ChocoboWhistle"] = true})
    eq(#d, 2); eq(d[1], "items.gil 6746 -> 4000"); eq(d[2], "members.Cloud.Level 50 -> 15")
    eq(#rules.compare_setup(a, a), 0)
end)

-- jump ------------------------------------------------------------------------------------------------------------
local TP = {}
for _, r in ipairs(cat.rows) do
    if r.target_point ~= "" and r.x then TP[r.target_point] = {x = r.x, y = r.y, z = r.z} end
end
local function ctx(g, over)
    g.state.catalogue = {by_tp = TP}
    local c = {catalogue = cat, game = g, marker = handshake.parse(nil), pak_installed = true}
    for k, v in pairs(over or {}) do c[k] = v end
    return c
end
local function run(g, c, row, opts)
    local out
    opts = opts or {}
    -- The catalogue's gather routes are confirmed in the game step by step; tests of other behaviour don't need one.
    if opts.allow_unverified_gather == nil then opts.allow_unverified_gather = true end
    jump.run(c, row, opts, function(r) out = r end)
    g.run()
    return out
end

test("jump: success path places the player and keeps the set-up", function()
    local g = fake.new({target_sort = 2030})
    local r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")")
    eq(g.calls[1], "change_chapter Chapt_0002_030")
    eq(g.calls[2]:match("^teleport") ~= nil, true, "teleported")
    eq(#r.setup_diffs, 0); eq(r.teleport_m, 73); eq(r.placed_by, "teleport")
    eq(r.open[1], "active_party_rejoins_on_first_move")
end)
test("jump: refusals change nothing", function()
    local cases = {
        {{}, {marker = handshake.parse("format=1\nstate=pending\n")}, "Chapt_0002_030", "return_pending"},
        {{}, {pak_installed = false}, "Chapt_0002_030", "pak_missing"},
        {{}, {}, "Chapt_9999_999", "unknown_step"},
        {{}, {}, "Chapt_0002", "not_a_step"},
        {{}, {}, "Chapt_0002_140", "known_gap"},
        {{}, {}, "Chapt_0005_020", "no_start_point"},
        {{paused = true}, {}, "Chapt_0002_030", "game_paused"},
        {{battle = true}, {}, "Chapt_0002_030", "in_battle"},
        {{stable = false}, {}, "Chapt_0002_030", "not_stable"},
        {{control = false}, {}, "Chapt_0002_030", "no_field_control"},
        {{progress = 2030}, {}, "Chapt_0002_030", "already_at_step"},
        {{progress = 12980}, {}, "Chapt_0002_030", "wrong_chapter"},
        {{unloaded_points = true}, {}, "Chapt_0002_030", "start_point_not_loaded"},
    }
    for _, c in ipairs(cases) do
        local g = fake.new(c[1])
        local r = run(g, ctx(g, c[2]), c[3])
        eq(r.ok, false, c[4]); eq(r.reason, c[4], c[3]); eq(#g.calls, 0, c[4] .. " calls")
    end
end)
test("jump: dev rows and gaps can be allowed explicitly", function()
    local g = fake.new({progress = 2000, target_sort = 2140})
    local _, why = jump.check(ctx(g), "Chapt_0002_140", {allow_gaps = true, check_level = false,
        allow_unverified_gather = true})
    eq(why, nil, "allowed")
end)
test("jump: the area is reported and the start point decides the level", function()
    for _, value in ipairs({"1110-KALMT", "", "None"}) do
        local g = fake.new({target_sort = 2030, location = value})
        local r = run(g, ctx(g), "Chapt_0002_030")
        eq(r.ok, true, "ok with area " .. value); eq(r.area, value)
        g = fake.new({location = value, unloaded_points = true})
        r = run(g, ctx(g), "Chapt_0002_030")
        eq(r.reason, "start_point_not_loaded"); eq(r.detail, "area=" .. value); eq(#g.calls, 0)
    end
end)
test("jump: when the game places the party itself, no teleport", function()
    local g = fake.new({target_sort = 3030, progress = 3000, location = "1230-MYTHM"})
    g.state.on_jump = function(s)
        s.pawn = nil -- the pawn is invalid while the party switches
        g.after(400, function() s.pawn = {x = 16485, y = 79046, z = -176} end)
    end
    local r = run(g, ctx(g), "Chapt_0003_030")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. ")"); eq(r.placed_by, "game")
    eq(#g.calls, 1, "only change_chapter"); eq(#r.open, 0)
end)
test("jump: no teleport until the game is ready (pawn settled, control back, 8 s)", function()
    local g = fake.new({target_sort = 2030})
    local teleported_at
    g.state.on_jump = function(s)
        s.pawn = nil; s.control = false -- the pawn is replaced and the controls are held
        g.after(2000, function() s.pawn = {x = 61209, y = -104023, z = 12369, id = "P2"}; s.control = true end)
    end
    g.state.on_teleport = function() teleported_at = g.t end
    local r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. ")"); eq(r.placed_by, "teleport")
    assert(teleported_at >= 300 + 8000, "teleported too early: " .. tostring(teleported_at))
end)
test("jump: the controls never coming back is not_ready, with no teleport", function()
    local g = fake.new({target_sort = 2030})
    g.state.on_jump = function(s) s.control = false end
    local r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.reason, "not_ready"); eq(#g.calls, 1)
end)
test("jump: the game moving the party after a teleport is accepted", function()
    local g = fake.new({target_sort = 3030, progress = 3000, location = "1230-MYTHM"})
    g.state.on_teleport = function(s)
        g.after(200, function() s.pawn = {x = 16485, y = 79046, z = -176, id = "P3"} end)
    end
    local r = run(g, ctx(g), "Chapt_0003_030")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. ")"); eq(r.placed_by, "game_after_teleport"); eq(r.start_m, 9)
end)
test("jump: the teleport goes to the live start point when the world frame has shifted", function()
    local g = fake.new({target_sort = 2030, frame = {x = 400000, y = 200000}})
    g.state.pawn = {x = 461209, y = 95977, z = 12369}
    local r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. ")")
    eq(g.calls[2], string.format("teleport %.0f %.0f %.0f", 65692.8 + 400000, -109835.8 + 200000, 13037.1 + 100))
    eq(r.teleport_m, 73); eq(r.start_m, 0)
end)
test("jump: ending far from the start point fails loudly", function()
    local g = fake.new({target_sort = 2030})
    g.state.on_teleport = function(s) g.after(100, function() s.pawn = {x = -1668150, y = 717230, z = 3126, id = "P9"} end) end
    local r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.ok, false); eq(r.reason, "placed_far_from_start")
end)
test("jump: a step that starts with the main menu locked is reported, not refused", function()
    local g = fake.new({target_sort = 2120, sorts = {Chapt_0002_100 = 2100}}) -- 120 goes through its gather step, 100
    g.state.on_jump = function(s) s.menu_locked = true end
    local r = run(g, ctx(g), "Chapt_0002_120")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. ")"); eq(r.main_menu, "locked")
    local found = false
    for _, v in ipairs(r.open) do found = found or v == "main_menu_locked" end
    eq(found, true, "open lists main_menu_locked")
    g = fake.new({target_sort = 2030})
    eq(run(g, ctx(g), "Chapt_0002_030").main_menu, "enabled")
    -- locked only for a moment after placement: reported enabled
    g = fake.new({target_sort = 2030})
    g.state.on_teleport = function(s) s.menu_locked = true; g.after(1500, function() s.menu_locked = false end) end
    eq(run(g, ctx(g), "Chapt_0002_030").main_menu, "enabled", "momentary lock")
end)
test("jump: a dead callback chain is reported by the watchdog", function()
    local g = fake.new({target_sort = 2030})
    g.state.on_jump = nil
    local orig = g.change_chapter
    g.change_chapter = function(row) local ok = orig(row); g.state.drop_callbacks = true; return ok end
    local r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.ok, false); eq(r.reason, "jump_stalled"); eq(r.detail, "stage=progress")
end)
test("jump: progress that never arrives times out without teleporting", function()
    local g = fake.new({progress_after_jump = false})
    local r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.reason, "progress_not_set"); eq(#g.calls, 1)
end)
test("jump: a refused teleport and a pawn that never settles are reported", function()
    local g = fake.new({target_sort = 2030, teleport_ok = false})
    eq(run(g, ctx(g), "Chapt_0002_030").reason, "teleport_failed")
    g = fake.new({target_sort = 2030, settle_after_ms = 60000})
    g.state.on_jump = function() end
    local r
    jump.run(ctx(g), "Chapt_0002_030", {settle_timeout_ms = 2000, allow_unverified_gather = true}, function(x) r = x end)
    -- make z keep changing so it never settles
    local function wobble() if g.state.pawn then g.state.pawn.z = g.state.pawn.z + 50 end; if g.t < 20000 then g.after(100, wobble) end end
    g.after(400, wobble)
    g.run(30000)
    eq(r.reason, "not_settled")
end)
test("jump: a changed set-up is reported loudly", function()
    local g = fake.new({target_sort = 2030})
    g.state.on_jump = function(s) s.snapshot.members.Cloud.Level = 15 end
    local r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.ok, false); eq(r.reason, "setup_changed"); eq(r.setup_diffs[1], "members.Cloud.Level 50 -> 15")
end)
test("jump: a change_chapter error stops before waiting", function()
    local g = fake.new({change_error = "boom"})
    local r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.reason, "change_chapter_failed"); eq(r.detail, "boom")
end)

-- The party left behind (docs/CORE.md): gather routes and the guard.
local function with_gather(row, value, fn)
    local rec = cat:get(row)
    local old = rec.gather
    rec.gather = value
    local ok, err = pcall(fn)
    rec.gather = old
    if not ok then error(err, 0) end
end
local KALM_PARTY = { -- the Chapter 2 opening spots, seen 2026-11-24
    {name = "Aerith", x = 67404, y = -100979, z = 12400}, {name = "Barret", x = 67144, y = -108654, z = 12400},
    {name = "Tifa", x = 64230, y = -105337, z = 12400}, {name = "RedXIII", x = 62510, y = -109030, z = 12400},
}
local function gather_party_on(row_that_gathers)
    return function(s, row)
        if row == row_that_gathers then
            s.party = {}
            for i, m in ipairs(KALM_PARTY) do s.party[i] = {name = m.name, x = s.pawn.x + 200 * i, y = s.pawn.y, z = s.pawn.z} end
        end
    end
end
-- Party members follow the player on a teleport once gathered (as in the game at step 100's set-up).
local function follow(s)
    if s.party_follows then for i, m in ipairs(s.party) do m.x, m.y = s.pawn.x + 150 * i, s.pawn.y end end
end

test("jump: a step with no confirmed gather route is refused before anything changes", function()
    with_gather("Chapt_0002_120", "", function()
        local g = fake.new({target_sort = 2120})
        local r = run(g, ctx(g), "Chapt_0002_120", {allow_unverified_gather = false})
        eq(r.reason, "no_gather_route"); eq(#g.calls, 0)
    end)
end)
test("jump: through the gather step, then the step itself; the party comes along", function()
    with_gather("Chapt_0002_120", "Chapt_0002_100", function()
        local g = fake.new({sorts = {Chapt_0002_100 = 2100, Chapt_0002_120 = 2120}, party = KALM_PARTY,
            on_jump = gather_party_on("Chapt_0002_100"), party_follows = true, on_teleport = follow})
        local r = run(g, ctx(g), "Chapt_0002_120", {allow_unverified_gather = false})
        eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")")
        eq(r.gather, "Chapt_0002_100")
        eq(g.calls[1], "change_chapter Chapt_0002_100"); eq(g.calls[2], "change_chapter Chapt_0002_120")
        eq(g.calls[3]:match("^teleport") ~= nil, true, "then the teleport")
    end)
end)
test("jump: a gather step that doesn't bring the party stops before the step", function()
    with_gather("Chapt_0002_120", "Chapt_0002_100", function()
        local g = fake.new({sorts = {Chapt_0002_100 = 2100, Chapt_0002_120 = 2120}, party = KALM_PARTY})
        local r = run(g, ctx(g), "Chapt_0002_120", {allow_unverified_gather = false})
        eq(r.ok, false); eq(r.reason, "gather_failed")
        assert(r.detail:find("Aerith=", 1, true), "names who is missing: " .. tostring(r.detail))
        eq(#g.calls, 1, "only the gather step's change_chapter")
    end)
end)
test("jump: vetting's gather=self overrides the catalogue's route (a plain jump)", function()
    with_gather("Chapt_0002_120", "Chapt_0002_100", function()
        local g = fake.new({sorts = {Chapt_0002_100 = 2100, Chapt_0002_120 = 2120}, party = KALM_PARTY})
        local r = run(g, ctx(g), "Chapt_0002_120", {allow_unverified_gather = true, gather = "self"})
        eq(g.calls[1], "change_chapter Chapt_0002_120", "no gather step"); eq(r.gather, nil)
        eq(r.reason, "party_left_behind", "and the guard catches the stranded party")
        local _, why = jump.check(ctx(g), "Chapt_0002_120", {gather = "self"})
        eq(why, "gather_override_needs_vetting", "an override outside vetting is refused")
    end)
end)
test("jump: already at the gather step, it is not applied again", function()
    with_gather("Chapt_0002_120", "Chapt_0002_100", function()
        local g = fake.new({progress = 2100, sorts = {Chapt_0002_120 = 2120}})
        local r = run(g, ctx(g), "Chapt_0002_120", {allow_unverified_gather = false})
        eq(r.ok, true, "ok (" .. tostring(r.reason) .. ")"); eq(g.calls[1], "change_chapter Chapt_0002_120")
        eq(r.gather, nil)
    end)
end)
test("jump: the party left 1 km behind fails the jump (party_left_behind)", function()
    with_gather("Chapt_0002_120", "self", function()
        local g = fake.new({target_sort = 2120, party = KALM_PARTY})
        local r = run(g, ctx(g), "Chapt_0002_120", {allow_unverified_gather = false})
        eq(r.ok, false); eq(r.reason, "party_left_behind")
        assert(r.detail:find("RedXIII=", 1, true), "names the members: " .. tostring(r.detail))
    end)
end)
test("jump: a party the guard can't read fails with why, not (unknown) (13_270, 2026-12-02)", function()
    with_gather("Chapt_0002_120", "self", function()
        local g = fake.new({target_sort = 2120})
        g.party = function() return nil end
        local r = run(g, ctx(g), "Chapt_0002_120", {allow_unverified_gather = false})
        eq(r.ok, false); eq(r.reason, "party_left_behind")
        assert(r.detail:find("party unreadable: no_party", 1, true), "says why: " .. tostring(r.detail))
        assert(r.party_reads and r.party_reads:find("unreadable (no_party)", 1, true), tostring(r.party_reads))
    end)
end)
test("jump: members last seen far are named even when the last reading fails", function()
    with_gather("Chapt_0002_120", "self", function()
        local g = fake.new({target_sort = 2120, party = KALM_PARTY})
        local real, n = g.party, 0
        g.party = function() n = n + 1; if n > 3 then return nil end return real() end
        local r = run(g, ctx(g), "Chapt_0002_120", {allow_unverified_gather = false})
        eq(r.ok, false); eq(r.reason, "party_left_behind")
        assert(r.detail:find("RedXIII=", 1, true) and r.detail:find("last reading: no_party", 1, true), tostring(r.detail))
    end)
end)
test("jump: members the story places elsewhere pass at their expected distance, nobody else", function()
    with_gather("Chapt_0002_030", "self", function()
        local function attempt(bx, opts)
            local g = fake.new({target_sort = 2030, party = {}})
            g.state.on_teleport = function(s)
                s.party = {{name = "Barret", x = s.pawn.x + bx, y = s.pawn.y, z = s.pawn.z},
                    {name = "Tifa", x = s.pawn.x + 300, y = s.pawn.y, z = s.pawn.z}}
            end
            opts.allow_unverified_gather, opts.party_wait_ms = false, 1000
            return run(g, ctx(g), "Chapt_0002_030", opts)
        end
        local r = attempt(52800, {elsewhere = "Barret=528"})
        eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")")
        eq(r.party_elsewhere[1], "Barret=528m")
        eq(attempt(90000, {elsewhere = "Barret=528"}).reason, "party_left_behind", "not where the story put him")
        eq(attempt(52800, {}).reason, "party_left_behind", "no allowance without the step's elsewhere")
    end)
end)
test("jump: party members catching up within party_wait_ms are fine", function()
    with_gather("Chapt_0002_030", "self", function()
        local g = fake.new({target_sort = 2030, party = {{name = "Tifa", x = 0, y = 0, z = 0}}})
        g.state.on_teleport = function(s)
            g.after(5000, function() s.party[1].x, s.party[1].y = s.pawn.x + 300, s.pawn.y end)
        end
        local r = run(g, ctx(g), "Chapt_0002_030", {allow_unverified_gather = false})
        eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")")
    end)
end)

-- The cover (storysteps/cover.lua): the world loading in is hidden ----------------------------------------------------
local function seen_at_teleport(g)
    local seen = {}
    local prev = g.state.on_teleport
    g.state.on_teleport = function(s) seen.ls, seen.black = s.ls_visible, s.black; if prev then prev(s) end end
    return seen
end
test("cover: the game's loading screen is up from before the jump until placed, then down", function()
    local g = fake.new({target_sort = 2030})
    local seen = seen_at_teleport(g)
    local r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. ")"); eq(r.cover, "loading_screen"); eq(r.cover_hidden_by, "placed")
    eq(seen.ls, true, "loading screen up at the teleport"); eq(g.state.ls_visible, false, "down at the end")
    assert(g.cover_log[1]:find("loading_screen true 0001-WORLD", 1, true), g.cover_log[1])
end)
test("cover: the sound categories are reset once, as the cover comes down (voices left silent, 2026-12-04)", function()
    local g = fake.new({target_sort = 2030})
    local r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. ")"); eq(r.sound_reset, true); eq(g.state.sound_resets, 1)
    local at_down, at_reset
    for i, l in ipairs(g.cover_log) do
        if l:find("loading_screen false", 1, true) then at_down = at_down or i end
        if l:find("sound_reset 0.5", 1, true) then at_reset = i end
    end
    assert(at_down and at_reset and at_reset > at_down, table.concat(g.cover_log, " | "))
end)
test("cover: a loading screen that pauses the game falls back to a camera fade", function()
    local g = fake.new({target_sort = 2030, ls_pauses = true})
    local seen = seen_at_teleport(g)
    local r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. ")"); eq(r.cover, "camera")
    eq(r.cover_fallback, "loading_screen_pauses_game"); eq(g.state.paused, false, "unpaused again")
    eq(seen.black, true, "black at the teleport"); eq(g.state.black, false, "faded back")
end)
test("cover: a loading screen that never shows falls back to a camera fade; 'none' shows nothing", function()
    local g = fake.new({target_sort = 2030, ls_broken = true})
    local r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.cover, "camera"); eq(r.cover_fallback, "loading_screen_not_shown"); eq(g.state.black, false)
    g = fake.new({target_sort = 2030})
    r = run(g, ctx(g), "Chapt_0002_030", {cover = "none"})
    eq(r.ok, true); eq(r.cover, nil); eq(#g.cover_log, 0)
    g = fake.new({target_sort = 2030, no_cover_api = true})
    r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.ok, true, "no cover api: still jumps"); eq(r.cover, nil)
end)
test("cover: the game taking its loading screen down mid-jump is undone (seen 2026-11-25)", function()
    local g = fake.new({target_sort = 2030})
    local prev = g.state.on_jump
    g.state.on_jump = function(s) s.ls_visible = false; if prev then prev(s) end end -- the game's own load finished
    local seen = seen_at_teleport(g)
    local r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. ")"); eq(r.cover, "loading_screen")
    eq(seen.ls, true, "up again at the teleport"); assert((r.cover_reshown or 0) >= 1, "cover_reshown counted")
    eq(g.state.ls_visible, false, "down at the end")
end)
test("cover: it stays up until the streaming levels settle (counts quiet for stream_quiet_ms)", function()
    local g = fake.new({target_sort = 2030})
    local settle_at, hidden_at
    local prev = g.state.on_teleport
    g.state.on_teleport = function(s) settle_at = g.t + 6000; if prev then prev(s) end end
    function g.streaming()
        if not settle_at or g.t < settle_at then return {sig = "s" .. g.t, should = 300, visible = 250} end
        return {sig = "done", should = 300, visible = 299}
    end
    local orig = g.loading_screen
    g.loading_screen = function(show, loc) if not show then hidden_at = hidden_at or g.t end; return orig(show, loc) end
    local r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. ")"); eq(r.cover_hidden_by, "placed")
    assert(hidden_at >= settle_at + 5000, string.format("hidden at %d, settled at %d", hidden_at, settle_at))
end)
test("cover: a failed jump takes it down", function()
    local g = fake.new({target_sort = 2030, teleport_ok = false})
    local r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.reason, "teleport_failed"); eq(r.cover_hidden_by, "finished"); eq(g.state.ls_visible, false)
end)
test("cover: a stall never leaves it up (cover_max_ms)", function()
    local g = fake.new({target_sort = 2030})
    g.state.on_jump = function(s) s.control = false end -- the ready-wait hangs until ready_timeout_ms
    local hidden_at
    local orig = g.loading_screen
    g.loading_screen = function(show, loc) if not show then hidden_at = g.t end; return orig(show, loc) end
    local r = run(g, ctx(g), "Chapt_0002_030", {cover_max_ms = 20000})
    eq(r.reason, "not_ready"); eq(r.cover_hidden_by, "no_field_control", "the ready-wait drops a cover the player has no control under (6 s), before cover_max_ms")
    assert(hidden_at and hidden_at <= 20000 + 1000, "hidden well before the timeout: " .. tostring(hidden_at))
    local found = false
    for _, v in ipairs(r.open) do found = found or v == "cover_dropped_no_field_control" end
    eq(found, true, "open lists cover_dropped_no_field_control")
end)
test("cover: it comes down only once the area has streamed in (IsStable held)", function()
    local g = fake.new({target_sort = 2030})
    local stable_at, hidden_at
    g.state.on_teleport = function(s)
        s.stable = false
        g.after(3000, function() s.stable = true; stable_at = g.t end)
    end
    local orig = g.loading_screen
    g.loading_screen = function(show, loc) if not show then hidden_at = g.t end; return orig(show, loc) end
    local r = run(g, ctx(g), "Chapt_0002_030")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. ")")
    assert(hidden_at >= stable_at + 1500, string.format("hidden %s, stable %s", hidden_at, stable_at))
end)

-- The location jump (storysteps/locjump.lua) ------------------------------------------------------------------------
local locjump = require("storysteps.locjump")
local function lj_game(row, over)
    local step = cat:get(row)
    local state = {cs_open = true, cs_rows = 388, target_sort = step.sort,
        lj_sorts = {[step.lj_index] = step.sort}, lj_point = {x = step.x or 0, y = step.y or 0, z = step.z or 0}}
    for k, v in pairs(over or {}) do state[k] = v end
    return fake.new(state), step
end
local function lj_run(g, c, row, opts)
    local out
    locjump.run(c, row, opts or {}, function(r) out = r end)
    g.run(900000)
    return out
end
test("location jump: presses the step's row, waits for the new world, applies the step, no teleport", function()
    local g, step = lj_game("Chapt_0002_120")
    g.state.on_jump = function(s, row) if row == "Chapt_0002_120" then s.flags = {[step.lj_flag] = true} end end
    local r = lj_run(g, ctx(g), "Chapt_0002_120")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")")
    eq(g.calls[1], "press 37"); eq(g.calls[2], "change_chapter Chapt_0002_120"); eq(#g.calls, 2, "no teleport")
    eq(r.placed_by, "location_jump"); eq(r.jump_seen_by, "pawn"); eq(r.step_state, "applied")
    eq(r.step_flag, true); eq(r.start_m, 0); eq(r.cover, "loading_screen"); eq(#r.open, 0)
    eq(g.state.ls_visible, false, "nothing left on screen")
end)
test("location jump: one continuous load: the cover goes up as soon as the game's own load ends", function()
    local g, step = lj_game("Chapt_0002_120")
    g.state.on_jump = function(s, row) if row == "Chapt_0002_120" then s.flags = {[step.lj_flag] = true} end end
    local shown_at
    local orig = g.loading_screen
    g.loading_screen = function(show, loc)
        if show and shown_at == nil then shown_at = g.state.ls_visible ~= true and (g.calls[2] == nil) end
        return orig(show, loc)
    end
    local r = lj_run(g, ctx(g), "Chapt_0002_120")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. ")")
    eq(shown_at, true, "the cover was up before the step's apply (ChangeChapter)")
    eq(g.state.ls_visible, false, "nothing left on screen")
end)
-- The game's own load for these tests: up after 2 s with no pawn; the player back (pawn, unpaused) after back_ms under
-- it, gone again after vanish_ms (a scene starting under the load); its loading screen gone after end_ms; then
-- scene_ms with no pawn (a scene) if given.
local function lj_load(g, t)
    local s = g.state
    s.on_press = function(_, index)
        g.after(2000, function()
            s.cs_open = false; s.game_ls = true; s.pawn = nil
            local pt = s.lj_point
            if t.back_ms then
                g.after(t.back_ms, function() s.pawn = {x = pt.x, y = pt.y, z = pt.z, id = "LJ"}; s.paused = false end)
            end
            if t.vanish_ms then g.after(t.vanish_ms, function() s.pawn = nil end) end
            g.after(t.end_ms, function()
                s.game_ls = false; t.game_down_at = g.t
                t.black_at_load_end = s.black_filter == true
                s.progress = (s.lj_sorts or {})[index] or s.progress
                if t.scene_ms then
                    s.pawn = nil
                    g.after(t.scene_ms, function() s.pawn = {x = pt.x, y = pt.y, z = pt.z, id = "LJ2"} end)
                elseif not t.back_ms then
                    s.pawn = {x = pt.x, y = pt.y, z = pt.z, id = "LJ"}
                end
            end)
        end)
    end
    local orig_ls, orig_cc, orig_black = g.loading_screen, g.change_chapter, g.black_filter
    g.loading_screen = function(show, loc)
        if show and not t.cover_at then t.cover_at = g.t end
        return orig_ls(show, loc)
    end
    g.black_filter = function(on, z)
        if on and not t.black_on_at then t.black_on_at = g.t end
        if not on and t.black_on_at and not t.black_off_at then t.black_off_at = g.t end
        return orig_black(on, z)
    end
    g.change_chapter = function(row) t.applied_at = t.applied_at or g.t; return orig_cc(row) end
end
test("location jump: a black filter holds under the game's load once the player is back, until the cover shows", function()
    -- 10_030 (2026-12-01): the area showed for 1.0 s between the game's loading screen and the cover.
    local g, step = lj_game("Chapt_0002_120")
    g.state.on_jump = function(s, row) if row == "Chapt_0002_120" then s.flags = {[step.lj_flag] = true} end end
    local t = {back_ms = 4000, end_ms = 7000}
    lj_load(g, t)
    local r = lj_run(g, ctx(g), "Chapt_0002_120")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")")
    assert(t.black_on_at and t.black_on_at < t.game_down_at, "black under the load")
    eq(t.black_at_load_end, true, "the black was up when the game's loading screen went")
    assert(t.cover_at and t.cover_at >= t.game_down_at, "the cover at the load's end")
    assert(t.black_off_at and t.black_off_at > t.cover_at, "the black comes down once the cover shows")
    assert(t.applied_at and t.applied_at > t.black_off_at, "the step applied under the cover")
    eq(g.state.black_filter, false); eq(g.state.ls_visible, false, "nothing left on screen")
end)
test("location jump: a step that arrives in a scene gets no black and no cover over its scene", function()
    -- 11_560 (2026-12-01, rc4): the cover raised at the load's end cut into the scene's first seconds (flicker).
    local g, step = lj_game("Chapt_0002_120")
    g.state.on_jump = function(s, row) if row == "Chapt_0002_120" then s.flags = {[step.lj_flag] = true} end end
    local t = {end_ms = 5000, scene_ms = 30000}
    lj_load(g, t)
    local r = lj_run(g, ctx(g), "Chapt_0002_120")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")")
    eq(t.black_on_at, nil, "no black")
    assert(t.cover_at and t.cover_at >= t.game_down_at + 30000, "no cover until the scene handed back the pawn")
    eq(g.state.ls_visible, false, "nothing left on screen")
end)
test("location jump: the player back under the load and gone again (a scene starting) takes the black down there", function()
    -- 11_560 (2026-12-01): a pawn under the load from 06:12:15, gone at 06:12:41, the load's end at 06:12:43.
    local g, step = lj_game("Chapt_0002_120")
    g.state.on_jump = function(s, row) if row == "Chapt_0002_120" then s.flags = {[step.lj_flag] = true} end end
    local t = {back_ms = 2000, vanish_ms = 6000, end_ms = 8000, scene_ms = 30000}
    lj_load(g, t)
    local r = lj_run(g, ctx(g), "Chapt_0002_120")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")")
    assert(t.black_on_at and t.black_off_at and t.black_off_at < t.game_down_at, "black up and down under the load")
    eq(t.black_at_load_end, false)
    assert(t.cover_at and t.cover_at >= t.game_down_at + 30000, "no cover over the scene")
    eq(g.state.black_filter, false); eq(g.state.ls_visible, false)
end)
test("location jump: a failed run never leaves the black up", function()
    local g, step = lj_game("Chapt_0002_120")
    g.state.on_jump = function(s, row) if row == "Chapt_0002_120" then s.flags = {[step.lj_flag] = true} end end
    local t = {back_ms = 1000, end_ms = 900000}
    lj_load(g, t)
    local r = lj_run(g, ctx(g), "Chapt_0002_120")
    eq(r.ok, false)
    eq(t.black_on_at ~= nil, true); eq(g.state.black_filter, false, "black down after " .. tostring(r.reason))
end)
test("location jump: checks the progress the game reports, not the sort (the Chapter 12 date partners)", function()
    -- The six versions of Chapter 12's colosseum step sort 12130-12135 but all report progress 12130 (2026-11-26:
    -- 130 and 133 were refused as wrong_row_jumped).
    local step = cat:get("Chapt_0012_133")
    eq(step.sort, 12133); eq(step.progress, 12130)
    local g = lj_game("Chapt_0012_133", {target_sort = 12130, lj_sorts = {[step.lj_index] = 12130}})
    g.state.flags = {stfStory2350_GOLDS_ch12_datePartner_isBarret = true} -- a partner rows needs one (requires_any)
    local r = lj_run(g, ctx(g), "Chapt_0012_133")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")")
    eq(r.step_state, "applied")
end)
test("location jump: post_flags are written after the applied step settles, rewritten once, lost fails", function()
    -- Chapter 6 0300/0411/0651 (2026-11-27): the level's own ChangeChapter resets the step's flags after ours.
    local c6 = cat:get("Chapt_0006_0300")
    eq(type(c6.post_flags), "table"); eq(#c6.post_flags > 10, true, "0300 has its list")
    local function run(clears)
        local g, step = lj_game("Chapt_0002_120")
        g.state.on_jump = function(s, row) if row == "Chapt_0002_120" then s.flags = {[step.lj_flag] = true} end end
        local old = step.post_flags
        step.post_flags = {{name = "stfA", value = true}, {name = "stfB", value = false}}
        local writes = 0
        g.state.on_set_flag = function(s, name)
            if name == "stfA" then
                writes = writes + 1
                if writes <= clears then g.after(1000, function() s.flags.stfA = false end) end
            end
        end
        local ok, r = pcall(lj_run, g, ctx(g), "Chapt_0002_120")
        step.post_flags = old
        assert(ok, r)
        return r, g
    end
    local r, g = run(0)
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")")
    eq(r.post_flags, "2/2"); eq(#r.open, 0)
    eq(g.calls[3], "set_flag stfA=true"); eq(g.calls[4], "set_flag stfB=false")
    r = run(1)
    eq(r.ok, true, "rewritten ok (" .. tostring(r.reason) .. ")"); eq(r.open[1], "post_flags_rewritten")
    r = run(2)
    eq(r.ok, false); eq(r.reason, "post_flags_lost"); eq(r.detail, "stfA")
    -- rows without a list never write
    local g2 = lj_game("Chapt_0002_120")
    lj_run(g2, ctx(g2), "Chapt_0002_120")
    for _, c in ipairs(g2.calls) do assert(not c:find("set_flag", 1, true), c) end
end)
test("location jump: reapply_on_flag gives an unset check flag one more apply (off by default)", function()
    -- 2026-11-27: Chapter 6 0300/0411/0651's levels run their own ChangeChapter to the step after ours, resetting the
    -- step's flags; the second apply is expected to stick.
    local g, step = lj_game("Chapt_0002_120")
    local applies = 0
    g.state.on_jump = function(s, row)
        if row == "Chapt_0002_120" then
            applies = applies + 1
            s.flags = {[step.lj_flag] = applies >= 2}
        end
    end
    local r = lj_run(g, ctx(g), "Chapt_0002_120", {reapply_on_flag = true})
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")")
    eq(r.applied, 2); eq(r.step_flag, true); eq(#r.open, 0)
    eq(g.calls[2], "change_chapter Chapt_0002_120"); eq(g.calls[3], "change_chapter Chapt_0002_120"); eq(#g.calls, 3)
    -- never more than twice: a flag that stays unset is reported, not retried again
    g, step = lj_game("Chapt_0002_120")
    g.state.on_jump = function(s) s.flags = {} end
    r = lj_run(g, ctx(g), "Chapt_0002_120", {reapply_on_flag = true})
    eq(r.ok, true); eq(r.applied, 2); eq(r.step_flag, false); eq(#g.calls, 3, "press + two applies")
    eq(r.open[1], "step_flag_not_set")
    -- the default keeps the single apply
    g = lj_game("Chapt_0002_120")
    g.state.on_jump = function(s) s.flags = {} end
    r = lj_run(g, ctx(g), "Chapt_0002_120")
    eq(r.applied, 1); eq(#g.calls, 2)
end)
test("location jump: a date-partner step needs a partner set and keeps it (owner 2026-11-27)", function()
    local step = cat:get("Chapt_0012_131")
    eq(type(step.requires_any), "table"); eq(#step.requires_any, 6)
    local g = lj_game("Chapt_0012_131", {target_sort = 12130, lj_sorts = {[step.lj_index] = 12130}})
    g.state.flags = {}
    local r = lj_run(g, ctx(g), "Chapt_0012_131")
    eq(r.reason, "requires_flag_unset"); eq(#g.calls, 0, "nothing pressed")
    g = lj_game("Chapt_0012_131", {target_sort = 12130, lj_sorts = {[step.lj_index] = 12130}})
    g.state.flags = {stfStory2350_GOLDS_ch12_datePartner_isTifa = true}
    r = lj_run(g, ctx(g), "Chapt_0012_131")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")")
end)
test("location jump: a step whose location row writes another progress (lj_progress) passes both checks", function()
    -- Chapter 5 020 (2026-11-27): the location jump lands at 5019 (the tournament ending), applying the row sets 5020.
    local step = cat:get("Chapt_0005_020")
    eq(step.lj_progress, 5019); eq(step.progress, 5020)
    local g = lj_game("Chapt_0005_020", {target_sort = 5020, lj_sorts = {[step.lj_index] = 5019}})
    local r = lj_run(g, ctx(g), "Chapt_0005_020")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")")
    eq(r.step_state, "applied")
    g = lj_game("Chapt_0005_020", {target_sort = 5020, lj_sorts = {[step.lj_index] = 5020}})
    eq(lj_run(g, ctx(g), "Chapt_0005_020").reason, "wrong_row_jumped", "the row's own value straight after the jump")
end)
test("location jump: a landing at the step's party set-up point is placed (Mythril Mine 050/060), elsewhere fails", function()
    local function attempt(setup_point, dx)
        local g, step = lj_game("Chapt_0002_120")
        g.state.lj_point = {x = (step.x or 0) + dx, y = step.y or 0, z = step.z or 0}
        g.state.catalogue, g.state.unknown_points_nil = {by_tp = TP}, true
        local old = step.setup_point
        step.setup_point = setup_point
        local ok, r = pcall(lj_run, g, ctx(g), "Chapt_0002_120")
        step.setup_point = old
        assert(ok, r)
        return r
    end
    local r = attempt("obl_Point_Bank@285", 28500)
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")")
    eq(r.placed_at, "party_setup_distance")
    local noted = false
    for _, x in ipairs(r.open) do if x == "placed_by_party_setup" then noted = true end end
    eq(noted, true, "noted in open")
    eq(attempt("obl_Point_Bank@100", 28500).reason, "placed_far_from_start", "not the set-up point's distance")
    eq(attempt("", 28500).reason, "placed_far_from_start", "no set-up point")
end)
test("location jump: an owner-confirmed landing (observed_<row>@m) is checked by distance, not looked up", function()
    -- The game answers an unknown point name with a location (Chapter 9 640, 2026-11-28): never look it up.
    local function attempt(setup_point, dx)
        local g, step = lj_game("Chapt_0002_120")
        g.state.lj_point = {x = (step.x or 0) + dx, y = step.y or 0, z = step.z or 0}
        g.state.catalogue, g.state.unknown_points_nil = {by_tp = TP}, false
        local looked = {}
        local tp = g.target_point
        g.target_point = function(n) looked[#looked + 1] = n; return tp(n) or {x = 0, y = 0, z = 0} end
        local old = step.setup_point
        step.setup_point = setup_point
        local ok, r = pcall(lj_run, g, ctx(g), "Chapt_0002_120")
        step.setup_point = old
        assert(ok, r)
        for _, n in ipairs(looked) do assert(not n:find("^observed_"), "looked up " .. n) end
        return r
    end
    local r = attempt("observed_Chapt_0002_120@54", 5400)
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")")
    eq(r.placed_at, "party_setup_distance")
    eq(attempt("observed_Chapt_0002_120@54", 12000).reason, "placed_far_from_start", "not its distance")
    local g2, step2 = lj_game("Chapt_0002_120")
    g2.state.lj_point = {x = (step2.x or 0) + 3100, y = step2.y or 0, z = step2.z or 0}
    local old_sp, old_el = step2.setup_point, step2.elsewhere
    step2.setup_point, step2.elsewhere = "observed_Chapt_0002_120@31", "Tifa=away"
    local r2 = lj_run(g2, ctx(g2), "Chapt_0002_120")
    step2.setup_point, step2.elsewhere = old_sp, old_el
    eq(r2.reason ~= "placed_far_from_start", true, "an observed landing holds with members elsewhere")
    r = attempt("act2400_SetPos_Barret_TifaRealize@54", 5400)
    eq(r.ok, true, "an action name is checked by distance too (" .. tostring(r.reason) .. ")")
end)
test("location jump: pressed=true (the player pressed the row) watches and applies without pressing", function()
    local g, step = lj_game("Chapt_0002_120")
    g.state.on_jump = function(s, row) if row == "Chapt_0002_120" then s.flags = {[step.lj_flag] = true} end end
    g.cs_press(step.lj_index); g.calls = {} -- the player's press, as the menu would make it
    local r = lj_run(g, ctx(g), "Chapt_0002_120", {pressed = true})
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")")
    eq(g.calls[1], "change_chapter Chapt_0002_120", "no press of its own"); eq(r.pressed_by, "player")
end)
test("location jump: any level, no gather route or loaded start point needed (Gold Saucer)", function()
    -- the Gold Saucer's own arrival writes 8545 (lj_progress, csp-deep-review Fable pass 2026-11-27)
    local s540 = cat:get("Chapt_0008_540")
    local g = lj_game("Chapt_0008_540", {progress = 2000, lj_sorts = {[s540.lj_index] = s540.lj_progress}})
    local r = lj_run(g, ctx(g), "Chapt_0008_540")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")"); eq(g.calls[1], "press 151")
end)
test("location jump: refusals change nothing", function()
    local cases = {
        {{}, {marker = handshake.parse("format=1\nstate=pending\n")}, "Chapt_0002_120", "return_pending"},
        {{}, {pak_installed = false}, "Chapt_0002_120", "pak_missing"},
        {{}, {}, "Chapt_0002", "not_a_step"},
        {{cs_open = false}, {}, "Chapt_0002_120", "chapter_select_closed"},
        {{cs_rows = 14}, {}, "Chapt_0002_120", "pak_without_location_rows"},
    }
    for _, c in ipairs(cases) do
        local g = lj_game("Chapt_0002_120", c[1])
        local r = lj_run(g, ctx(g, c[2]), c[3])
        eq(r.ok, false, c[4]); eq(r.reason, c[4], c[3]); eq(#g.calls, 0, c[4] .. " calls")
    end
    -- A gap that holds on the location path (lj_gap) is refused; the whistle doesn't hold there (its ChapterReset clone
    -- gives the whistle back), though the teleport path keeps it (gap).
    local w = cat:get("Chapt_0002_140")
    eq(w.gap[1], "whistle", "teleport path gap"); eq(#w.lj_gap, 0, "no location-path gap")
    local rec = cat:get("Chapt_0002_120")
    rec.lj_gap = {"test"}
    local gg = lj_game("Chapt_0002_120")
    local rg = lj_run(gg, ctx(gg), "Chapt_0002_120")
    rec.lj_gap = {}
    eq(rg.reason, "known_gap"); eq(#gg.calls, 0, "known_gap calls")
    local old = rec.lj_index
    rec.lj_index = nil
    local g = lj_game("Chapt_0002_030")
    local r = lj_run(g, ctx(g), "Chapt_0002_120")
    rec.lj_index = old
    eq(r.reason, "no_location_jump_row")
end)
test("location jump: rows the core hid before the list drew still count (StoryStepsCore.LocationRows)", function()
    local g = lj_game("Chapt_0002_120", {cs_rows = 14})
    local c = ctx(g)
    c.rows_total = nil
    local a = setmetatable({catalogue = cat, game = g, shared_get = function(name)
        return name == "StoryStepsCore.LocationRows" and 388 or nil end}, {__index = api})
    eq(a:shared_rows_total(), 388)
    a.shared_get = function() return nil end
    eq(a:shared_rows_total(), nil)
end)
test("location jump: rows hidden by the mod still count (rows_total from api:hide_location_rows)", function()
    local g = lj_game("Chapt_0002_120", {cs_rows = 14})
    local r = lj_run(g, ctx(g, {rows_total = 388}), "Chapt_0002_120")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. ")")
end)
test("location jump: the player backing out of the prompts is location_jump_cancelled", function()
    local g = lj_game("Chapt_0002_120")
    g.state.on_press = function(s) g.after(1500, function() s.cs_open = false end) end
    local r = lj_run(g, ctx(g), "Chapt_0002_120")
    eq(r.reason, "location_jump_cancelled"); eq(#g.calls, 1, "only the press")
    g = lj_game("Chapt_0002_120")
    g.state.on_press = function() end -- the menu stays open and nothing happens
    r = lj_run(g, ctx(g), "Chapt_0002_120", {start_timeout_ms = 20000})
    eq(r.reason, "location_jump_not_seen")
    -- the caller ends the wait (the player backed out to the menu); after the jump has begun, cancel does nothing
    g = lj_game("Chapt_0002_120")
    g.state.on_press = function() end
    local run_ = locjump.run(ctx(g), "Chapt_0002_120", {}, function(x) r = x end)
    g.after(3000, function() run_.cancel() end)
    g.run(900000)
    eq(r.reason, "location_jump_cancelled"); eq(r.detail, "by the caller")
    g = lj_game("Chapt_0002_120")
    run_ = locjump.run(ctx(g), "Chapt_0002_120", {}, function(x) r = x end)
    g.after(9000, function() run_.cancel() end) -- the default press has begun the jump by then
    g.run(900000)
    eq(r.ok, true, "a late cancel is ignored (" .. tostring(r.reason) .. ")")
end)
test("location jump: landing on another row's step is wrong_row_jumped, and nothing is applied", function()
    local g, step = lj_game("Chapt_0002_120")
    g.state.lj_sorts = {[step.lj_index] = 2130}
    local r = lj_run(g, ctx(g), "Chapt_0002_120")
    eq(r.reason, "wrong_row_jumped"); eq(#g.calls, 1, "no change_chapter")
end)
test("location jump: an unset check flag and changed key items are reported, not failures", function()
    local g = lj_game("Chapt_0002_120")
    g.state.on_jump = function(s) s.snapshot.items.key_ChocoboWhistle = 1 end
    local r = lj_run(g, ctx(g), "Chapt_0002_120")
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")"); eq(r.step_flag, false)
    local open = table.concat(r.open, ",")
    assert(open:find("step_flag_not_set", 1, true) and open:find("key_items_changed", 1, true), open)
    eq(r.key_item_changes[1], "items.key_ChocoboWhistle 0 -> 1")
end)
test("location jump: from Zack's segment to Cloud's world the records aren't compared (Chapter 14 050)", function()
    local g = lj_game("Chapt_0014_050", {location = "4000-MIDGR"})
    g.state.on_jump = function(s) s.snapshot.members.Cloud.Level = 50; s.location = "3120-CAPTL" end
    local r = lj_run(g, ctx(g), "Chapt_0014_050")
    eq(r.reason ~= "setup_changed", true, "not refused as setup_changed (" .. tostring(r.reason) .. ")")
    local noted = false
    for _, x in ipairs(r.open or {}) do if x == "setup_not_compared_record_switch" then noted = true end end
    eq(noted, true, "reported in open")
end)
test("location jump: a scene or a fight at the step's progress after the apply is done with a note (owner rule)", function()
    local g, step = lj_game("Chapt_0002_120")
    g.state.on_jump = function(s, row) if row == "Chapt_0002_120" then s.control = false end end -- a scene plays
    local r = lj_run(g, ctx(g), "Chapt_0002_120", {lj_ready_timeout_ms = 20000})
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. " " .. tostring(r.detail) .. ")")
    eq(r.open[#r.open], "arrived_in_scene")
    g = lj_game("Chapt_0002_120")
    g.state.on_jump = function(s, row) if row == "Chapt_0002_120" then s.control = false; s.battle = true end end
    r = lj_run(g, ctx(g), "Chapt_0002_120", {lj_ready_timeout_ms = 20000})
    eq(r.ok, true); eq(r.open[#r.open], "arrived_in_fight")
    -- paused with no control is no scene: still not_ready
    g = lj_game("Chapt_0002_120")
    g.state.on_jump = function(s, row) if row == "Chapt_0002_120" then s.control = false; s.paused = true end end
    r = lj_run(g, ctx(g), "Chapt_0002_120", {lj_ready_timeout_ms = 20000})
    eq(r.ok, false); eq(r.reason, "not_ready")
end)
test("location jump: levels changed by it still fail (setup_changed), party left behind too", function()
    local g = lj_game("Chapt_0002_120")
    g.state.on_jump = function(s) s.snapshot.members.Cloud.Level = 15 end
    eq(lj_run(g, ctx(g), "Chapt_0002_120").reason, "setup_changed")
    g = lj_game("Chapt_0002_120")
    g.state.on_jump = function(s) s.party = {{name = "Tifa", x = 0, y = 0, z = 0}} end
    eq(lj_run(g, ctx(g), "Chapt_0002_120").reason, "party_left_behind")
end)
test("location jump: apply_step=false places only (for the probe that compares)", function()
    local g = lj_game("Chapt_0002_120")
    local r = lj_run(g, ctx(g), "Chapt_0002_120", {apply_step = false})
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. ")"); eq(r.step_state, "skipped"); eq(#g.calls, 1)
end)
test("location jump: a refused press and a dead callback chain are reported", function()
    local g = lj_game("Chapt_0002_120", {press_error = "boom"})
    eq(lj_run(g, ctx(g), "Chapt_0002_120").reason, "press_failed")
    g = lj_game("Chapt_0002_120")
    g.state.on_press = function(s) s.drop_callbacks = true end
    local r = lj_run(g, ctx(g), "Chapt_0002_120")
    eq(r.reason, "jump_stalled"); eq(r.detail, "stage=prompts")
end)
test("api: show_cells (the steps page) remembers the total and the check still passes", function()
    local files = {["X\\catalogue.tsv"] = CATALOGUE_TEXT}
    local g = lj_game("Chapt_0002_120")
    g.state.catalogue = {by_tp = TP}
    local core = api.open{dir = "X\\", game = g, read_file = function(p) return files[p] end,
        file_exists = function(p) return p == api.pak_paths("X\\")[1] end}
    eq(core:show_cells(5), 5); eq(g.state.cs_rows, 5); eq(g.state.cs_redraws, 1)
    eq(g.state.cs_visible, 14, "the list keeps the 14 chapters' height; more cells scroll")
    local _, why = core:check_location("Chapt_0002_120")
    eq(why, nil, "the full count was recorded before the page showed 5 cells")
end)
test("rules: a fight's rewards (increases) are not a setup change; decreases still are", function()
    local kept, gains = rules.drop_gains({"items.gil 603698 -> 604418", "members.Cloud.Experience 10 -> 12",
        "members.Cloud.Level 70 -> 69", "items.key_ChocoboWhistle 1 -> nil"})
    eq(#gains, 2); eq(#kept, 2)
    eq(kept[1], "members.Cloud.Level 70 -> 69")
end)
test("api: a steps page longer than 14 cells doesn't become the menu's total (owner's test, 2026-11-30)", function()
    -- The core hid the rows before the list drew (shared 388); Chapter 4's page drew 18 cells; Back redrew 14. The
    -- 18 was recorded as the total and every later step failed pak_without_location_rows.
    local files = {["X\\catalogue.tsv"] = CATALOGUE_TEXT}
    local g = lj_game("Chapt_0002_120")
    g.state.catalogue = {by_tp = TP}
    g.state.cs_rows = 14
    local core = api.open{dir = "X\\", game = g, read_file = function(p) return files[p] end,
        file_exists = function(p) return p == api.pak_paths("X\\")[1] end}
    core.shared_get = function(name) return name == "StoryStepsCore.LocationRows" and 388 or nil end
    eq(core:show_cells(18, 0), 18)
    eq(core:show_cells(14, 3), 14)
    eq(core.rows_total, nil, "the page's 18 is not the menu's total")
    eq(core:full_rows(), 388)
    local _, why = core:check_location("Chapt_0002_120")
    eq(why, nil, "the step still passes after an 18-cell page")
end)
test("party guard: a member named away (elsewhere Name=away) passes at any distance past the guard's", function()
    local e = jump.parse_elsewhere("Aerith=away Barret=570 Tifa=away")
    eq(e.Aerith, "away"); eq(e.Barret, 570); eq(e.Tifa, "away")
    local g = {pawn = function() return {x = 0, y = 0, z = 0} end,
               party = function() return {{name = "Aerith", x = 40000, y = 0, z = 0}, {name = "Tifa", x = 57000, y = 0, z = 0},
                                          {name = "Barret", x = 41700, y = 0, z = 0}, {name = "RedXIII", x = 54600, y = 0, z = 0}} end}
    local allowed = {}
    local far = jump.party_far(g, 20000, e, 75, 15, allowed)
    eq(#allowed, 2, "Aerith and Tifa away")
    eq(#far, 2, "Barret 417 m is not his 570; Red XIII isn't named")
end)
test("api: hide_location_rows brings a highlight left on a hidden row back to the current chapter", function()
    -- 2026-11-29: after a location jump the menu kept row 81 highlighted; Down from there reached Zack's rows.
    local files = {["X\\catalogue.tsv"] = CATALOGUE_TEXT}
    local function run(sel, progress)
        local g = lj_game("Chapt_0002_120")
        g.state.catalogue = {by_tp = TP}
        g.state.cs_sel, g.state.progress = sel, progress
        local core = api.open{dir = "X\\", game = g, read_file = function(p) return files[p] end,
            file_exists = function(p) return p == api.pak_paths("X\\")[1] end}
        core:hide_location_rows()
        return g.state.cs_sel, g.state.cs_selects or 0
    end
    local sel, n = run(81, 5080); eq(sel, 4, "Chapter 5's row"); eq(n, 1)
    sel, n = run(81, 1); eq(sel, 0, "unknown chapter: the first row")
    sel, n = run(nil, 5080); eq(sel, nil, "an unread highlight is left alone"); eq(n, 0)
    sel, n = run(3, 5080); eq(sel, 3, "a chapter row is left alone"); eq(n, 0)
end)
test("api: hide_location_rows shows the 14 chapters and remembers the total for the check", function()
    local files = {["X\\catalogue.tsv"] = CATALOGUE_TEXT}
    local g = lj_game("Chapt_0002_120")
    g.state.catalogue = {by_tp = TP}
    local core = api.open{dir = "X\\", game = g, read_file = function(p) return files[p] end,
        file_exists = function(p) return p == api.pak_paths("X\\")[1] end}
    local total, shown = core:hide_location_rows()
    eq(total, 388); eq(shown, 14); eq(g.state.cs_rows, 14)
    local step, why = core:check_location("Chapt_0002_120")
    eq(why, nil, "check passes with the rows hidden"); eq(step.lj_index, 37)
    local r
    core:jump_via_location("Chapt_0002_120", nil, function(x) r = x end)
    g.run(900000)
    eq(r.ok, true, "ok (" .. tostring(r.reason) .. ")")
end)

-- api -------------------------------------------------------------------------------------------------------------
test("api: opens with an injected game and finds pak and marker", function()
    local files = {["X\\catalogue.tsv"] = CATALOGUE_TEXT}
    local g = fake.new({target_sort = 2030})
    local core = api.open{dir = "X\\", game = g, read_file = function(p) return files[p] end,
        file_exists = function(p) return p == api.pak_paths("X\\")[1] end}
    assert(core, "opened")
    eq(core:pak_installed(), true); eq(core:allows("csp_jump"), true)
    files["X\\return-pending.txt"] = "format=1\nstate=pending\n"
    eq(core:allows("csp_jump"), false)
    local _, why = core:check("Chapt_0002_030"); eq(why, "return_pending")
    eq(select(2, api.open{min_version = "9.0"}), "core_too_old")
end)
test("api: pak path climbs from ue4ss\\Mods\\StoryStepsCore to End\\Content", function()
    local p = api.pak_paths("G\\End\\Binaries\\Win64\\ue4ss\\Mods\\StoryStepsCore\\")[1]
    eq(p, "G\\End\\Binaries\\Win64\\ue4ss\\Mods\\StoryStepsCore\\..\\..\\..\\..\\..\\Content\\Paks\\~mods\\StoryStepsCore_P.utoc")
end)

return table.concat(results, "\n")
