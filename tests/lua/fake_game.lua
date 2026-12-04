-- A fake game adapter with a manual clock, for the jump tests.
local fake = {}

function fake.new(over)
    local g = {t = 0, queue = {}, calls = {}, logs = {}}
    g.state = {
        progress = 2000, paused = false, stable = true, battle = false, control = true, location = "0001-WORLD",
        pawn = {x = 61209, y = -104023, z = 12369},
        snapshot = {members = {Cloud = {Level = 50, Experience = 335085}}, items = {gil = 6746, key_ChocoboWhistle = 0}},
        progress_after_jump = nil, -- nil: the jump sets the step's sort (as in the game); false: never changes
        teleport_ok = true, ground_z = nil, settle_after_ms = 500,
    }
    for k, v in pairs(over or {}) do g.state[k] = v end
    local s = g.state
    function g.progress() return s.progress end
    function g.paused() return s.paused end
    function g.stable() return s.stable end
    function g.in_battle() return s.battle end
    function g.field_control() return s.control end
    function g.location() return s.location end
    function g.pawn() return s.pawn and {x = s.pawn.x, y = s.pawn.y, z = s.pawn.z} end
    function g.main_menu_enabled() return s.menu_locked ~= true end
    function g.pawn_id() return s.pawn and (s.pawn.id or "P1") or nil end
    -- Live start points: the catalogue's coordinates shifted by s.frame (the game's world-origin shift).
    function g.target_point(name)
        if s.unloaded_points then return nil end
        local r = s.catalogue and s.catalogue.by_tp and s.catalogue.by_tp[name]
        local f = s.frame or {x = 0, y = 0}
        if not r then
            if s.unknown_points_nil then return nil end -- as the game: an unloaded or unknown point
            return {x = 0, y = 0, z = 0}
        end
        return {x = r.x + f.x, y = r.y + f.y, z = r.z}
    end
    function g.snapshot()
        local copy = {}
        for k, v in pairs(s.snapshot) do
            copy[k] = {}
            for kk, vv in pairs(v) do
                if type(vv) == "table" then
                    copy[k][kk] = {}
                    for a, b in pairs(vv) do copy[k][kk][a] = b end
                else copy[k][kk] = vv end
            end
        end
        return copy
    end
    function g.change_chapter(row)
        g.calls[#g.calls + 1] = "change_chapter " .. row
        if s.change_error then return false, s.change_error end
        g.after(300, function()
            if s.progress_after_jump ~= false then
                s.progress = (s.sorts and s.sorts[row]) or s.progress_after_jump or s.target_sort
            end
            if s.on_jump then s.on_jump(s, row) end
        end)
        return true
    end
    function g.teleport(x, y, z)
        g.calls[#g.calls + 1] = string.format("teleport %.0f %.0f %.0f", x, y, z)
        if not s.teleport_ok then return false, "refused" end
        s.pawn = {x = x, y = y, z = z, id = s.pawn and s.pawn.id}
        if s.on_teleport then s.on_teleport(s) end
        local ground = s.ground_z or (z - 100)
        g.after(s.settle_after_ms, function() s.pawn.z = ground end)
        return true
    end
    -- Party members (the controlled pawn excluded): s.party = {{name=, x=, y=, z=}, ...}; none means together.
    function g.party()
        local out = {}
        for _, m in ipairs(s.party or {}) do out[#out + 1] = {name = m.name, x = m.x, y = m.y, z = m.z} end
        return out
    end
    function g.is_flag(name) return (s.flags or {})[name] == true end
    function g.set_flag(name, value)
        g.calls[#g.calls + 1] = "set_flag " .. name .. "=" .. tostring(value)
        s.flags = s.flags or {}
        s.flags[name] = value
        if s.on_set_flag then s.on_set_flag(s, name, value) end
        return true
    end

    -- The cover. s.ls_broken: the loading screen never shows; s.ls_pauses: it pauses the game; s.no_cover_api: none.
    -- g.cover_log records every call with the time; s.ls_visible / s.black are what the player sees.
    g.cover_log = {}
    if not s.no_cover_api then
        function g.loading_screen(show, location)
            g.cover_log[#g.cover_log + 1] = string.format("%d loading_screen %s %s", g.t, tostring(show), tostring(location))
            s.ls_visible = show and not s.ls_broken
            if s.ls_pauses then s.paused = show end
            return true
        end
        -- s.game_ls: the game's own loading screen (a jump's load), apart from the cover's.
        function g.loading_screens_visible() return (s.ls_visible and 1 or 0) + (s.game_ls and 1 or 0) end
        function g.loading_screen_visible() return s.ls_visible == true or s.game_ls == true end
        -- s.black_filter: the black fade filter (true while up); s.no_black: none in this game.
        if not s.no_black then
            function g.black_filter(on)
                g.cover_log[#g.cover_log + 1] = string.format("%d black_filter %s", g.t, tostring(on))
                s.black_filter = on and true or false
                return true
            end
        end
        function g.sound_reset(fade)
            g.cover_log[#g.cover_log + 1] = string.format("%d sound_reset %s", g.t, tostring(fade))
            s.sound_resets = (s.sound_resets or 0) + 1
            return true
        end
        function g.camera_fade(on, seconds)
            g.cover_log[#g.cover_log + 1] = string.format("%d camera_fade %s", g.t, tostring(on))
            s.black = on
            return true
        end
    end

    -- The vanilla Chapter Select menu. s.cs_open, s.cs_rows (cells shown). cs_press runs s.on_press(s, index) or the
    -- default location jump: after prompt_ms the menu closes and the loading screen is up with no pawn; after load_ms
    -- the new pawn ("LJ") stands on s.lj_point, progress = s.lj_sorts[index], the party with it.
    function g.cs_menu_open() return s.cs_open == true end
    function g.cs_menu_rows() return s.cs_open and s.cs_rows or nil end
    function g.cs_menu_show_rows(n) s.cs_rows = n; return true end
    -- s.cs_sel: the highlighted cell (nil: none recorded); cs_menu_select records it.
    function g.cs_menu_selected() return s.cs_open and s.cs_sel or nil end
    function g.cs_menu_select(i) s.cs_sel = i; s.cs_selects = (s.cs_selects or 0) + 1; return true end
    function g.cs_menu_redraw(n, visible) s.cs_rows = n; s.cs_visible = visible; s.cs_redraws = (s.cs_redraws or 0) + 1; return true end
    function g.cs_press(index)
        g.calls[#g.calls + 1] = "press " .. index
        if s.press_error then return false, s.press_error end
        if s.on_press then s.on_press(s, index); return true end
        g.after(s.prompt_ms or 2000, function()
            s.cs_open = false; s.game_ls = true; s.pawn = nil
            g.after(s.load_ms or 5000, function()
                local pt = s.lj_point or {x = 0, y = 0, z = 0}
                s.pawn = {x = pt.x, y = pt.y, z = pt.z + 50, id = "LJ"}
                g.after(300, function() s.pawn.z = pt.z end)
                s.progress = (s.lj_sorts or {})[index] or s.progress
                s.game_ls = false
                if s.party then for i, m in ipairs(s.party) do m.x, m.y = pt.x + 150 * i, pt.y end end
            end)
        end)
        return true
    end
    function g.after(ms, fn)
        if s.drop_callbacks then return end -- a callback that dies in the game (uncatchable error)
        g.queue[#g.queue + 1] = {at = g.t + ms, fn = fn}
    end
    -- The watchdog keeps running even when the game's own callbacks die.
    function g.watchdog(ms, done, fire)
        g.queue[#g.queue + 1] = {at = g.t + ms, fn = function() if not done() then fire() end end}
    end
    function g.now_ms() return g.t end
    function g.log(msg) g.logs[#g.logs + 1] = msg end
    -- Run the clock until nothing is queued (or a limit), firing callbacks in time order.
    function g.run(limit_ms)
        limit_ms = limit_ms or 60000
        while #g.queue > 0 and g.t <= limit_ms do
            table.sort(g.queue, function(a, b) return a.at < b.at end)
            local item = table.remove(g.queue, 1)
            g.t = math.max(g.t, item.at)
            item.fn()
        end
    end
    return g
end

return fake
