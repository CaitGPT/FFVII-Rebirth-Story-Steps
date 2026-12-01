-- Offline checks of the UE4SS adapter (storysteps/game_ue4ss.lua) with stand-ins for UE4SS's globals: how many
-- object searches a jump's polls make. Each FindFirstOf / FindAllOf / StaticFindObject walks the game's whole object
-- table on the game thread (100-400 ms, or ~25 ms by path, Epic 1.005), so a poll must not make them every time.
local results = {}
local function test(name, fn)
    local ok, err = pcall(fn)
    results[#results + 1] = (ok and "ok   " or "FAIL ") .. "adapter: " .. name .. (ok and "" or (": " .. tostring(err)))
end
local function eq(a, b, msg)
    if a ~= b then error(string.format("%s: expected %s, got %s", msg or "value", tostring(b), tostring(a)), 2) end
end

local saved = {}
for _, k in ipairs({"FindFirstOf", "FindAllOf", "StaticFindObject", "NotifyOnNewObject", "RegisterHook", "FName"}) do
    saved[k] = _G[k]
end

-- A fake object: IsValid until dead; GetFullName from full; IsVisible from visible.
local function obj(o)
    o = o or {}
    function o.IsValid(self) return not self.dead end
    function o.GetFullName(self) return self.full or "Object /Fake.Object" end
    function o.IsVisible(self) return self.visible == true end
    function o.GetAddress(self) return self.addr or 1 end
    return o
end

local function world(opts)
    opts = opts or {}
    local w = {calls = {first = {}, all = {}, path = {}}, by_path = {}, all = {}, notify = {}}
    w.pawn = obj{addr = 0x100, full = "BP_PC0000_C /Game/Map.Map:PersistentLevel.Cloud",
        K2_GetActorLocation = function() return {X = 1, Y = 2, Z = 3} end}
    w.pc = obj{Pawn = w.pawn, full = "EndPlayerControllerBP_C /Game/Map.Map:PersistentLevel.PC_0"}
    local statics = obj{full = "GameplayStatics /Script/Engine.Default__GameplayStatics",
        GetPlayerController = function(_, ctx, i) if ctx == w.viewport and i == 0 then return w.pc end end,
        IsGamePaused = function() return false end}
    w.viewport = obj{full = "GameViewportClient /Engine/Transient.GameEngine_0:GameViewportClient_0"}
    w.engine = obj{GameViewport = w.viewport, full = "GameEngine /Engine/Transient.GameEngine_0"}
    local field = obj{IsStable = function() return true end, IsEnableFieldControler = function() return true end,
        IsDuringBattle = function() return false end, IsEnableFieldFullScreenMainMenu = function() return true end}
    local db = obj{GetChapterProgress = function() return 1000 end}
    w.by_path["/Script/Engine.Default__GameplayStatics"] = statics
    w.by_path["/Script/EndGame.Default__EndFieldAPI"] = field
    w.by_path["/Script/EndDataBase.Default__EndDataBaseDataBaseAPI"] = db
    _G.FindFirstOf = function(class)
        w.calls.first[class] = (w.calls.first[class] or 0) + 1
        if class == "GameEngine" then return w.engine end
        if class == "PlayerController" then return w.pc end
        return nil
    end
    _G.FindAllOf = function(class)
        w.calls.all[class] = (w.calls.all[class] or 0) + 1
        return w.all[class]
    end
    _G.StaticFindObject = function(path)
        w.calls.path[path] = (w.calls.path[path] or 0) + 1
        local o = w.by_path[path]
        if o and not o.dead then return o end
        return obj{dead = true} -- UE4SS hands back an invalid wrapper
    end
    if opts.no_notify then
        _G.NotifyOnNewObject = nil
    else
        _G.NotifyOnNewObject = function(class, fn) w.notify[class] = fn end
    end
    _G.RegisterHook = function() end
    _G.FName = function(s) return s end
    -- The game making a loading screen: it is constructed (NotifyOnNewObject), then shown.
    -- earlier: made before the adapter was (no notice).
    function w.new_screen(name, earlier)
        local s = obj{full = "Loca_Loading_C /Engine/Transient.BP_EndGameInstance_C_0." .. name, visible = false}
        w.by_path["/Engine/Transient.BP_EndGameInstance_C_0." .. name] = s
        w.all.EndLoadingScreen = w.all.EndLoadingScreen or {}
        table.insert(w.all.EndLoadingScreen, s)
        local fn = w.notify["/Script/EndGame.EndLoadingScreen"]
        if fn and not earlier then fn(s) end
        return s
    end
    package.loaded["storysteps.game_ue4ss"] = nil
    w.g = require("storysteps.game_ue4ss").new()
    return w
end

local function total(t) local n = 0; for _, v in pairs(t) do n = n + v end; return n end

test("pawn reads find the engine once and never search for the controller", function()
    local w = world()
    for _ = 1, 20 do
        assert(w.g.pawn(), "pawn")
        w.g.pawn_id(); w.g.paused(); w.g.stable(); w.g.field_control(); w.g.progress()
    end
    eq(w.calls.first.GameEngine, 1, "GameEngine searches")
    eq(w.calls.first.PlayerController, nil, "PlayerController searches")
    eq(w.calls.path["/Script/Engine.Default__GameplayStatics"], 1, "GameplayStatics look-ups")
    eq(w.calls.path["/Script/EndGame.Default__EndFieldAPI"], 1, "EndFieldAPI look-ups")
end)

test("a controller and pawn replaced by a load are read afresh (nothing kept)", function()
    local w = world()
    eq(w.g.pawn_id(), "100", "first pawn")
    w.pawn.dead = true
    w.pawn = obj{addr = 0x200}
    w.pc = obj{Pawn = w.pawn}
    eq(w.g.pawn_id(), "200", "new pawn")
    w.pc = nil
    eq(w.g.pawn_id(), nil, "no controller")
    eq(w.calls.first.GameEngine, 1, "GameEngine searches")
end)

test("loading screens: read from the live widgets, even ones StaticFindObject can't find by path", function()
    -- Live 2026-12-01 (Chapter Select Plus): the game's Loca_Loading_C under /Engine/Transient is not found by path, so a
    -- path-kept list read every loading screen as collected and the jump cover came down at once (5 of 5 jumps).
    local w = world()
    local old = w.new_screen("Loca_Loading_C_0", true) -- an earlier load's, hidden
    eq(w.g.loading_screens_visible(), 0, "none on show")
    local s = w.new_screen("Loca_Loading_C_1")
    w.by_path["/Engine/Transient.BP_EndGameInstance_C_0.Loca_Loading_C_1"] = nil -- not findable by path
    s.visible = true
    for _ = 1, 3 do eq(w.g.loading_screens_visible(), 1, "the game's loading screen, though not findable by path") end
    local ours = w.new_screen("Loca_Loading_C_2")
    ours.visible = true
    eq(w.g.loading_screens_visible(), 2, "ours too")
    s.visible = false
    eq(w.g.loading_screens_visible(), 1, "the game took its own down")
    eq(old.visible, false, "untouched")
end)

test("loading screens: a collected one no longer counts", function()
    local w = world()
    local s = w.new_screen("Loca_Loading_C_0")
    s.visible = true
    eq(w.g.loading_screens_visible(), 1, "on show")
    s.dead = true
    eq(w.g.loading_screens_visible(), 0, "gone")
end)

for k, v in pairs(saved) do _G[k] = v end
package.loaded["storysteps.game_ue4ss"] = nil
return table.concat(results, "\n")
