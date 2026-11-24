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
    local _, why = jump.check(ctx(g), "Chapt_0002_140", {allow_gaps = true, check_level = false})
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
    local g = fake.new({target_sort = 2120})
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
    jump.run(ctx(g), "Chapt_0002_030", {settle_timeout_ms = 2000}, function(x) r = x end)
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
