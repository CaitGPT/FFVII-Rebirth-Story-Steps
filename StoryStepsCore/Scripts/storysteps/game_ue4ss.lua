-- The game adapter for UE4SS (see storysteps/jump.lua for the interface). Only this file calls the game.
-- Seen working in the game (CSP probes): GetChapterProgress, ChangeChapter, GetEndTargetPointLocation, K2_TeleportTo,
-- K2_GetActorLocation, IsGamePaused, the BPGetPlayer* reads and GetItemNumBP.
-- Also used in the game since 0.1.2: IsStable, IsDuringBattle, IsEnableFieldControler, IsEnableFieldFullScreenMainMenu,
-- GetCurrentLocation_End2.
local M = {}

local FIELD_API = "/Script/EndGame.Default__EndFieldAPI"
local MENU_API = "/Script/EndGame.Default__EndMenuBPAPI"
local MENU_UI_API = "/Script/EndGame.Default__EndMenuAPI" -- ShowLoadingScreen / HideLoadingScreen (static UFunctions)
local DB_API = "/Script/EndDataBase.Default__EndDataBaseDataBaseAPI"
local SYSTEM_API = "/Script/EndGame.Default__EndSystemAPI"
local STATICS = "/Script/Engine.Default__GameplayStatics"
local UNLOADED = {x = -400000, y = -200000, z = 0} -- GetEndTargetPointLocation's answer for a point not loaded

M.MEMBERS = {[0] = "Cloud", "Barret", "Tifa", "Aerith", "RedXIII", "Yuffie", "CaitSith"}
M.STATS = {"Level", "Experience", "HPMax", "MaxMP", "PhysicsAttack", "MagicAttack", "PhysicsDefense", "MagicDefense",
    "Strength", "Magic", "Vitality", "Spirit", "Luck", "Dexterity"}
-- Item UniqueIds read into snapshots: gil and the key items a step jump could take or give.
M.ITEMS = {gil = 1, key_ChocoboWhistle = 3003}

local function safe(f, ...)
    local ok, v = pcall(f, ...)
    if ok then return v end
    return nil
end

-- UE4SS hands back a wrapper even for a null object, and calling a member on it raises an error that pcall can't
-- catch (seen 2026-11-24 during a party switch: the jump's callbacks died). Check IsValid before every member call.
local function valid(o)
    return o ~= nil and safe(function() return o:IsValid() end) == true
end

-- Every object search walks the game's whole object table on the game thread (Epic 1.005): FindFirstOf / FindAllOf
-- 100-400 ms, StaticFindObject by path ~25 ms (Simulator Stages' HOW-IT-WORKS; Chapter Select Plus's log, 2026-12-01:
-- 26-49 ms per path look-up). A jump's poll once made several of each every 250 ms. So the objects that live for the
-- whole game are found once and kept: the API class defaults (CDOs, never collected) and the GameEngine. Nothing else
-- is kept across callbacks (crash #220: IsValid on a collected object); the controller and pawn are read through them.
local cdos = {}
local function cdo(path)
    local o = cdos[path]
    if valid(o) then return o end
    o = safe(StaticFindObject, path)
    if not valid(o) then return nil end
    cdos[path] = o
    return o
end

local engine, engine_sought = nil, nil
local ENGINE_RETRY_S = 5 -- before the engine exists (early start-up), search again at most this often
local function player_controller()
    if not valid(engine) then
        local now = os.time()
        if engine_sought and now - engine_sought < ENGINE_RETRY_S then return nil end
        engine_sought = now
        engine = safe(FindFirstOf, "GameEngine")
        if not valid(engine) then engine = nil; return nil end
    end
    local viewport = safe(function() return engine.GameViewport end)
    local statics = cdo(STATICS)
    if not (valid(viewport) and statics) then return nil end
    -- UGameplayStatics.GetPlayerController(WorldContextObject, 0), the viewport as the context (as Battle Meters reads
    -- GetPlayerPawn in the game): player 0's controller in the current world.
    local pc = safe(function() return statics:GetPlayerController(viewport, 0) end)
    if not valid(pc) then return nil end
    return pc
end

local function pawn_actor()
    local pc = player_controller()
    if not pc then return nil, nil end
    local p = safe(function() return pc.Pawn end)
    if not valid(p) then return nil, pc end
    return p, pc
end

-- An object's full name ("Class /Path.To:Object"), and its path (the part StaticFindObject takes).
local function full_name(o) return safe(function() return o:GetFullName() end) or "" end
local function path_of_name(name) return name:match("^%S+ (.+)$") end
local function path_of(o) return path_of_name(full_name(o)) end

-- log: function(message). Returns the adapter table.
function M.new(log)
    local g = {}
    log = log or function() end

    function g.progress()
        local db = cdo(DB_API)
        return db and safe(function() return db:GetChapterProgress() end)
    end
    function g.paused()
        local _, pc = pawn_actor()
        local s = cdo(STATICS)
        return (s and pc and safe(function() return s:IsGamePaused(pc) end)) == true
    end
    -- IsStable and IsEnableFieldFullScreenMainMenu read the game's field manager without a null check: called while
    -- the game is still starting, they crash it (seen 2026-11-24, the test driver's first reads at start-up; IsStable's
    -- native at ff7rebirth_+3c77718). IsDuringBattle and GetChapterProgress check. So these three (and location()
    -- below) are only asked once a player pawn exists.
    local function field_api_ready()
        if not pawn_actor() then return nil end
        return cdo(FIELD_API)
    end
    function g.stable()
        local f = field_api_ready()
        return (f and safe(function() return f:IsStable() end)) == true
    end
    function g.in_battle()
        local f = cdo(FIELD_API)
        return (f and safe(function() return f:IsDuringBattle() end)) == true
    end
    function g.field_control()
        local f = field_api_ready()
        return (f and safe(function() return f:IsEnableFieldControler(false) end)) == true
    end
    -- Whether the player can open the main menu now (false inside a story "action limit" such as the forced walk
    -- before some cutscenes and boss fights, and during some story segments).
    function g.main_menu_enabled()
        local f = field_api_ready()
        return (f and safe(function() return f:IsEnableFieldFullScreenMainMenu() end)) == true
    end
    function g.location()
        -- GetCurrentLocation_End2 also reads a game global without a null check (crashed at start-up, +3d2834a).
        if not pawn_actor() then return nil end
        local s = cdo(SYSTEM_API)
        local v = s and safe(function() return s:GetCurrentLocation_End2() end)
        return v and safe(function() return v:ToString() end)
    end
    function g.pawn()
        local p = pawn_actor()
        local l = p and safe(function() return p:K2_GetActorLocation() end)
        if not l then return nil end
        return {x = l.X, y = l.Y, z = l.Z}
    end
    -- Party members other than the controlled character: {{name=, x=, y=, z=}, ...}, or nil when there is no pawn.
    -- EndPlayerCharacter actors of the PC classes (PC0001_00_Barret_Standard_C ...), not hidden (reserve members and
    -- vehicles such as the chocobo are left out). Seen 2026-11-24: after a jump whose party set-up didn't run, the
    -- members stand at the chapter's opening spots 1 km away, and the next save-data export can crash.
    function g.party()
        local pawn = pawn_actor()
        if not pawn then return nil end
        local pawn_addr = safe(function() return pawn:GetAddress() end)
        local out = {}
        for _, a in ipairs(safe(FindAllOf, "EndPlayerCharacter") or {}) do
            if valid(a) and safe(function() return a:GetAddress() end) ~= pawn_addr then
                local cls = safe(function() return a:GetClass():GetFName():ToString() end) or ""
                local hidden = safe(function() return a.bHidden end)
                local l = safe(function() return a:K2_GetActorLocation() end)
                if cls:match("^PC%d%d%d%d_") and hidden ~= true and l then
                    out[#out + 1] = {name = cls:match("^PC%d+_%d+_([^_]+)") or cls, x = l.X, y = l.Y, z = l.Z}
                end
            end
        end
        return out
    end
    -- The pawn object's identity (address). A step jump can replace the pawn; the core waits until it stays the same.
    function g.pawn_id()
        local p = pawn_actor()
        local a = p and safe(function() return p:GetAddress() end)
        return a and string.format("%X", a) or nil
    end
    function g.target_point(name)
        local f = cdo(FIELD_API)
        local v = f and safe(function() return f:GetEndTargetPointLocation(FName(name)) end)
        if not v or (v.X == UNLOADED.x and v.Y == UNLOADED.y and v.Z == UNLOADED.z) then return nil end
        return {x = v.X, y = v.Y, z = v.Z}
    end
    function g.change_chapter(row)
        local f = cdo(FIELD_API)
        if not f then return false, "field_api_missing" end
        local ok, err = pcall(function() f:ChangeChapter(FName(row), true, FName("None"), false, 0, false) end)
        return ok, ok and nil or tostring(err)
    end
    function g.teleport(x, y, z)
        local p = pawn_actor()
        if not p then return false, "no_pawn" end
        local rot = safe(function() return p:K2_GetActorRotation() end) or {Pitch = 0, Yaw = 0, Roll = 0}
        local ok, res = pcall(function()
            return p:K2_TeleportTo({X = x, Y = y, Z = z}, {Pitch = rot.Pitch, Yaw = rot.Yaw, Roll = rot.Roll})
        end)
        if not ok then return false, tostring(res) end
        return res ~= false, res == false and "teleport_refused" or nil
    end
    function g.snapshot()
        local snap = {members = {}, items = {}}
        local menu, db = cdo(MENU_API), cdo(DB_API)
        for i = 0, 6 do
            local m = {}
            for _, stat in ipairs(M.STATS) do
                m[stat] = menu and safe(function() return menu["BPGetPlayer" .. stat](menu, i) end)
            end
            snap.members[M.MEMBERS[i]] = m
        end
        for name, id in pairs(M.ITEMS) do
            snap.items[name] = db and safe(function() return db:GetItemNumBP(id) end)
        end
        return snap
    end
    function g.is_flag(name)
        local db = cdo(DB_API)
        return (db and safe(function() return db:IsStoryFlag(FName(name)) end)) == true
    end
    -- UEndDataBaseDataBaseAPI::SetStoryFlagBP(FName, bool), BlueprintCallable; Junon Colosseum writes its own flags
    -- with it in the game. Returns true when the call didn't raise.
    function g.set_flag(name, value)
        local db = cdo(DB_API)
        if not db then return false end
        return pcall(function() db:SetStoryFlagBP(FName(name), value and true or false) end)
    end
    -- The cover (storysteps/cover.lua). Not yet called in the game: the cover checks itself after showing.
    -- The game's loading screen: UEndMenuAPI.ShowLoadingScreen(WorldContextObject, LocationId, ShowLocationTip).
    function g.loading_screen(show, location)
        local m = cdo(MENU_UI_API)
        if not m then return false, "menu_api_missing" end
        local ok, err
        if show then
            local p, pc = pawn_actor()
            local world = pc or p
            if not valid(world) then return false, "no_world_context" end
            ok, err = pcall(function() m:ShowLoadingScreen(world, FName(location or "None"), false) end)
        else
            ok, err = pcall(function() m:HideLoadingScreen() end)
        end
        return ok, ok and nil or tostring(err)
    end
    -- The game's widget is Loca_Loading_C, owned by the game instance (/Engine/Transient...BP_EndGameInstance_C):
    -- IsInViewport() is false even while it is shown (seen 2026-11-25), so only IsVisible() counts.
    -- ShowLoadingScreen makes a new widget each time, so the cover and the game's own loading screen can both be up:
    -- loading_screens_visible() counts them. A search for them all (FindAllOf, ~140 ms on Epic 1.005) on every 250 ms
    -- poll took half the game thread through a jump (perf survey, 2026-12-01), so each loading screen is named as the
    -- game makes it (NotifyOnNewObject: its path, no object kept) and a poll looks up by path only the ones that can be
    -- on show: new or shown ones every poll; one seen shown and then hidden (ShowLoadingScreen makes a new widget each
    -- time) every SCREEN_DONE_S, until it is collected, in case the game shows it again. One search fills the list on
    -- the first poll. Without NotifyOnNewObject, every poll searches, as before.
    local SCREEN_CLASS = "/Script/EndGame.EndLoadingScreen"
    local SCREEN_NEW_S, SCREEN_DONE_S, SCREEN_DONE_MAX = 10, 2, 4
    local screens, screens_seeded, screens_done_at = {}, false, nil
    local function screen_seen(name, state)
        if name == "" or name:find("Default__", 1, true) then return end
        local path = path_of_name(name)
        if path and not screens[path] then screens[path] = {state = state or "new", at = os.clock()} end
    end
    local screens_named = pcall(NotifyOnNewObject, SCREEN_CLASS, function(w) screen_seen(full_name(w)) end)
    local function screens_searched()
        local n = 0
        for _, w in ipairs(safe(FindAllOf, "EndLoadingScreen") or {}) do
            if valid(w) then
                local name = full_name(w)
                if name ~= "" and not name:find("Default__", 1, true) then
                    local shown = safe(function() return w:IsVisible() end) == true
                    if shown then n = n + 1 end
                    screen_seen(name, shown and "shown" or "done") -- one already hidden is an earlier load's
                end
            end
        end
        return n
    end
    function g.loading_screens_visible()
        if not screens_named then return screens_searched() end
        if not screens_seeded then
            screens_seeded = true
            screens_searched()
        end
        local now = os.clock()
        local check_done = screens_done_at == nil or now - screens_done_at >= SCREEN_DONE_S
        if check_done then screens_done_at = now end
        local n, done = 0, {}
        for path, s in pairs(screens) do
            if s.state ~= "done" or check_done then
                local w = safe(StaticFindObject, path)
                if not valid(w) then
                    screens[path] = nil -- collected
                elseif safe(function() return w:IsVisible() end) == true then
                    n, s.state, s.at = n + 1, "shown", now
                elseif s.state == "shown" or (s.state == "new" and now - s.at >= SCREEN_NEW_S) then
                    s.state, s.at = "done", now
                end
            end
            if screens[path] and s.state == "done" then done[#done + 1] = path end
        end
        if #done > SCREEN_DONE_MAX then -- the oldest hidden ones are forgotten (each look-up costs ~25 ms)
            table.sort(done, function(a, b) return screens[a].at < screens[b].at end)
            for i = 1, #done - SCREEN_DONE_MAX do screens[done[i]] = nil end
        end
        return n
    end
    function g.loading_screen_visible() return g.loading_screens_visible() > 0 end
    -- The world's streaming levels (cover.lua: "streamed in"): counts of all, visible, pending and should-be-loaded,
    -- and a signature that changes while streaming runs. About 300 levels in the open world (2026-11-25).
    function g.streaming()
        local p = pawn_actor()
        local w = p and safe(function() return p:GetWorld() end) or nil
        if not valid(w) then return nil end
        local arr = safe(function() return w.StreamingLevels end)
        if not arr then return nil end
        local s = {total = 0, visible = 0, pending = 0, should = 0}
        local ok = pcall(function()
            arr:ForEach(function(_, e)
                local l = e:get()
                if valid(l) then
                    s.total = s.total + 1
                    if safe(function() return l:IsLevelVisible() end) == true then s.visible = s.visible + 1 end
                    if safe(function() return l:IsStreamingStatePending() end) == true then s.pending = s.pending + 1 end
                    if safe(function() return l:ShouldBeLoaded() end) == true then s.should = s.should + 1 end
                end
            end)
        end)
        if not ok then return nil end
        s.sig = string.format("%d/%d/%d/%d", s.total, s.visible, s.pending, s.should)
        return s
    end
    -- A black fade filter of the game's own (UEndMenuAPI.AddFadeFilter, the overlay its menus fade with; Simulator
    -- Stages' black screen at ZOrder 9000 covers the field and its HUD), on at once and removed at once.
    local BLACK = "StoryStepsBlack"
    function g.black_filter(on, zorder)
        local api = cdo(MENU_UI_API)
        if not api then return false end
        if on then
            local _, pc = pawn_actor()
            if not valid(pc) then return false end
            local black = {R = 0, G = 0, B = 0, A = 1}
            return pcall(function() api:AddFadeFilter(pc, FName(BLACK), zorder or 9000, black, black, 0.0, false, false) end)
        end
        return pcall(function() api:RemoveFadeFilter(FName(BLACK), 0) end)
    end
    -- A black camera fade, held until faded back (PlayerCameraManager.StartCameraFade; audio left alone).
    function g.camera_fade(on, seconds)
        local pc = player_controller()
        local cm = valid(pc) and safe(function() return pc.PlayerCameraManager end) or nil
        if not valid(cm) then return false, "no_camera_manager" end
        local black = {R = 0, G = 0, B = 0, A = 1}
        local ok, err = pcall(function()
            if on then cm:StartCameraFade(0.0, 1.0, seconds, black, false, true)
            else cm:StartCameraFade(1.0, 0.0, seconds, black, false, false) end
        end)
        return ok, ok and nil or tostring(err)
    end

    -- The vanilla Chapter Select menu (the location jump, storysteps/locjump.lua). Its list widget is "ChapterList"
    -- (a UEndVirtualScrollBox; name read in the exe), and its ItemCount is the number of StoryJump rows when the menu
    -- opens.
    -- Seen 2026-11-25 (Epic 1.005): the menu is MainMenu_ChapterSelect_Top_C in /Temp/...MenuRenderingWorld, so
    -- IsInViewport() is false while it is shown; IsVisible() is true. GetWidgetFromName("ChapterList") raised
    -- UE4SS's "member function on a nullptr instance" error, which pcall can't catch (it ended the caller's loop),
    -- so the list is found by its full name under the menu instead.
    -- The open menu and its list are found once by a full search, then by their path names: FindAllOf walks every
    -- object in the game (100-190 ms on the game thread, Epic 1.005), and Chapter Select Plus asks twice a second,
    -- which made Chapter Select sticky (owner, 2026-11-30; measured 2026-11-30 Evidence-20261130b). StaticFindObject
    -- only finds live objects, so no freed object is ever touched (crash #220), but it is no hash lookup in UE4SS 3.0.1:
    -- it walks the object table too, 26-49 ms for the menu's path (CSP's log, 2026-12-01). So callers ask sparingly
    -- (the location jump's prompts every 2 s; Chapter Select Plus after a Back or a press). A new menu object clears
    -- the paths; a path that no longer resolves means the menu has closed.
    local menu_path, list_path, menu_searched = nil, nil, false
    pcall(NotifyOnNewObject, "/Script/EndGame.EndChapterSelectMenu", function()
        menu_path, list_path, menu_searched = nil, nil, false
    end)
    local function visible(m) return safe(function() return m:IsVisible() end) == true end
    local function cs_menu()
        if menu_path then
            local m = safe(StaticFindObject, menu_path)
            if m and valid(m) and visible(m) then return m end
            if m and valid(m) then return nil end -- still there, not shown
            menu_path, list_path = nil, nil -- gone: closed; the next new menu searches again
            return nil
        end
        if menu_searched then return nil end
        menu_searched = true
        for _, m in ipairs(safe(FindAllOf, "EndChapterSelectMenu") or {}) do
            if valid(m) then
                local name = full_name(m)
                if name ~= "" and not name:find("Default__", 1, true) and visible(m) then
                    menu_path = path_of(m)
                    return m
                end
            end
        end
        menu_searched = false -- none open yet: search again next time
        return nil
    end
    local function cs_list(m)
        local path = path_of(m)
        if not path then return nil end
        if list_path and list_path:find(path, 1, true) == 1 then
            local l = safe(StaticFindObject, list_path)
            if l and valid(l) then return l end
            list_path = nil
        end
        for _, l in ipairs(safe(FindAllOf, "EndVirtualScrollBox") or {}) do
            if valid(l) then
                local name = full_name(l)
                if name:find(path, 1, true) and name:sub(-#".ChapterList") == ".ChapterList" then
                    list_path = path_of(l)
                    return l
                end
            end
        end
        return nil
    end
    function g.cs_menu_open() return cs_menu() ~= nil end
    function g.cs_menu_rows()
        local m = cs_menu()
        local l = m and cs_list(m)
        return l and safe(function() return l.ItemCount end) or nil
    end
    -- The highlighted cell (0-based), the menu object's address (to tell a new menu from the old one), or nil.
    -- GetSelectedIndex answers nothing in the game (2026-11-29, Evidence-20261129b): the menu's own highlight event
    -- (OnChapterListSelectedIndexChanged, the one Chapter Select Plus follows) is recorded instead.
    local last_highlight = nil
    pcall(RegisterHook, "/Script/EndGame.EndChapterSelectMenu:OnChapterListSelectedIndexChanged", function(_, cell)
        local ok, n = pcall(function() return cell:get() end)
        if ok and type(n) == "number" then last_highlight = n end
        if not menu_path then menu_searched = false end -- a menu is open: the next lookup may search once
    end)
    function g.cs_menu_selected()
        local m = cs_menu()
        local l = m and cs_list(m)
        if not l then return nil end
        local i = safe(function() return l:GetSelectedIndex(0) end)
        if type(i) ~= "number" then i = last_highlight end
        return i, safe(function() return m:GetAddress() end)
    end
    -- The Blueprint's own ChapterList, the template every new Chapter Select menu copies its list from (read in the
    -- cooked MainMenu_ChapterSelect_Top, Epic 1.005: no DesiredCount set, so the box sized itself to every row and drew
    -- the pak's rows past the screen). With DesiredCount = n set here before the menu is made, each new menu's list is
    -- n rows tall from its first frame: the rows after n are never drawn, only reachable by scrolling, until the list is
    -- shrunk once it has settled (cs_menu_hide_settled). Racing the count itself can't work: the menu's NativeConstruct
    -- is the only code that sets the list to the full count, and it runs after any reflected event we can hook.
    -- Returns the template's earlier DesiredCount, or nil and why.
    local CS_TEMPLATE = "/Game/Menu/Resident/MainMenu/MainMenu_ChapterSelect_Top.MainMenu_ChapterSelect_Top_C"
        .. ":WidgetTree.ChapterList"
    local template_path, template_logged, template_how = CS_TEMPLATE, false, nil
    -- The template, and how it was found ("path", "path_dot" or "name"), or nil. 2026-11-27: on one game start
    -- StaticFindObject(CS_TEMPLATE) missed at every press; the name search found it on the next starts.
    local function cs_template()
        local t = safe(StaticFindObject, template_path)
        if valid(t) then return t, "path" end
        local dotted = template_path:gsub(":", ".")
        t = safe(StaticFindObject, dotted)
        if valid(t) then return t, "path_dot" end
        -- The Blueprint's own ChapterList among all scroll boxes (the template lives in the /Game package; the
        -- menus' lists live under /Temp/...MenuRenderingWorld).
        for _, l in ipairs(safe(FindAllOf, "EndVirtualScrollBox") or {}) do
            if valid(l) then
                local name = full_name(l)
                if name:find("MainMenu_ChapterSelect_Top_C", 1, true) and name:sub(-#"ChapterList") == "ChapterList"
                    and name:find(" /Game/", 1, true) then
                    local path = name:match("^%S+ (.+)$")
                    if path and path ~= template_path then
                        log("chapter select: list template's full name is " .. path)
                        template_path = path
                    end
                    return l, "name"
                end
            end
        end
        if not template_logged then
            template_logged = true
            local seen = {}
            for _, l in ipairs(safe(FindAllOf, "EndVirtualScrollBox") or {}) do
                local name = valid(l) and full_name(l) or ""
                if name:find("ChapterList", 1, true) then seen[#seen + 1] = name end
            end
            log("chapter select: no list template among " .. #seen .. " ChapterList(s): " .. table.concat(seen, " | "))
        end
        return nil
    end
    -- Returns the template's earlier DesiredCount and how it was found, or nil and why.
    function g.cs_template_size(n)
        local t, how = cs_template()
        if not valid(t) then return nil, "template_not_loaded" end
        if how ~= template_how then
            log("chapter select: list template found by " .. how)
            template_how = how
        end
        local was = safe(function() return t.DesiredCount end)
        if was == nil then return nil, "no_desired_count" end
        if was ~= n then
            local ok, err = pcall(function() t.DesiredCount = n end)
            if not ok then return nil, tostring(err) end
        end
        return was, how
    end
    -- The open menu's list count and DesiredCount (for the log), or nil.
    function g.cs_menu_sizes()
        local m = cs_menu()
        local l = m and cs_list(m)
        if not l then return nil end
        return safe(function() return l.ItemCount end), safe(function() return l.DesiredCount end)
    end
    -- On a settled list (its cells built), show only the first n cells, as Chapter Select Plus's own hide does
    -- (SetItemCount + RefreshItems; never while cells are still being built: that crashed, 2026-11-26).
    -- Acts only while the list still holds `full` rows (not Chapter Select Plus's steps page). Returns true or nil, why.
    function g.cs_menu_hide_settled(n, full)
        local m = cs_menu()
        local l = m and cs_list(m)
        if not l then return nil, "no_chapter_list" end
        local c = safe(function() return l.ItemCount end)
        if c ~= full or c <= n then return nil, "count " .. tostring(c) end
        local ok, err = pcall(function() l:SetDesiredCount(n); l:SetItemCount(n); l:RefreshItems() end)
        if not ok then return nil, tostring(err) end
        return true
    end
    -- Show only the first n cells (the pak's rows stay pressable by index). SetItemCount alone left the cells already
    -- built on screen (owner, 2026-11-27: Chapter 10's rows, the middle of the 388-row box, stayed drawn for as long as
    -- the menu was open), so the box is also held at n rows (DesiredCount) and redrawn, as the steps page does.
    function g.cs_menu_show_rows(n)
        local m = cs_menu()
        local l = m and cs_list(m)
        if not l then return false, "no_chapter_list" end
        local ok, err = pcall(function() l:SetDesiredCount(n); l:SetItemCount(n); l:RefreshItems() end)
        return ok, ok and nil or tostring(err)
    end
    -- Show n cells and redraw them (Chapter Select Plus's steps page remaps which row each cell draws). With more
    -- cells than fit (visible), the list keeps the height of `visible` rows and scrolls: its DesiredCount (the rows
    -- the box sizes itself to) is held there, else the box grew past the screen (owner, 2026-11-26). Back at `visible`
    -- cells or fewer, the menu's own DesiredCount returns.
    local desired_orig = {}
    function g.cs_menu_redraw(n, visible)
        local m = cs_menu()
        local l = m and cs_list(m)
        if not l then return false, "no_chapter_list" end
        local key = full_name(l)
        if desired_orig[key] == nil then
            desired_orig[key] = safe(function() return l.DesiredCount end) or false
            log(string.format("chapter list: DesiredCount=%s ItemCount=%s MaxScrollOffset=%s ScrollBarVisibility=%s",
                tostring(desired_orig[key]), tostring(safe(function() return l.ItemCount end)),
                tostring(safe(function() return l:GetMaxScrollOffset() end)),
                tostring(safe(function() return l.ScrollBarVisibility end))))
        end
        local want = nil
        if visible and n > visible then want = visible
        elseif desired_orig[key] then want = desired_orig[key] end
        local ok, err = pcall(function()
            if want then l:SetDesiredCount(want) end
            l:SetItemCount(n); l:RefreshItems()
        end)
        return ok, ok and nil or tostring(err)
    end
    -- Move the highlight to cell i, with the callback, so the panel follows (seen working 2026-11-26).
    function g.cs_menu_select(i)
        local m = cs_menu()
        local l = m and cs_list(m)
        if not l then return false, "no_chapter_list" end
        local ok, err = pcall(function() l:SetSelectedIndex(0, i, false, true, nil) end)
        return ok, ok and nil or tostring(err)
    end
    function g.cs_press(index)
        local m = cs_menu()
        if not m then return false, "chapter_select_closed" end
        local ok, err = pcall(function() m:OnChapterListPressedItem(index) end)
        return ok, ok and nil or tostring(err)
    end

    function g.after(ms, fn)
        ExecuteWithDelay(ms, function() ExecuteInGameThread(fn) end)
    end
    -- Wall clock in ms (os.time has 1 s resolution; good enough for the timeouts here, which are 10 s and more).
    function g.now_ms() return os.time() * 1000 end
    -- A watchdog on UE4SS's async loop, which keeps ticking while the game is paused: calls fire() once after ms
    -- unless done() returns true first.
    function g.watchdog(ms, done, fire)
        local deadline = os.time() + math.ceil(ms / 1000)
        LoopAsync(1000, function()
            if done() then return true end
            if os.time() >= deadline then
                ExecuteInGameThread(fire)
                return true
            end
            return false
        end)
    end
    g.log = log
    return g
end

return M
