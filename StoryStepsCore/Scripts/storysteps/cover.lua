-- The cover: hide the world loading in around Cloud while a jump runs (owner's request, 2026-11-24).
--
-- Preferred: the game's own loading screen (UEndMenuAPI.ShowLoadingScreen / HideLoadingScreen, the widget vanilla
-- Chapter Select and fast travel show). Fallback: a black camera fade (PlayerCameraManager.StartCameraFade, held).
-- Neither has been seen in the game yet, so the cover checks itself:
--   * shortly after the loading screen is asked for, it must be visible, and the game must still be unpaused with
--     field control if it was before (the jump's ready-wait needs both). Otherwise it is taken down at once and, in
--     "auto" mode, the camera fade is used instead (result.cover_fallback names why);
--   * it is always taken down: by the jump once the player is placed and the area has streamed in, by every finish
--     (success or failure), and by its own watchdog after cover_max_ms whatever happens (UE4SS's async loop keeps
--     ticking when a game callback dies), so a stall never leaves a black or loading screen.
--
-- Adapter calls (all optional; a missing one means "not available"):
--   loading_screen(show, location) -> ok, err     loading_screen_visible() -> bool
--   camera_fade(on, seconds) -> ok, err
local cover = {}

cover.DEFAULTS = {
    cover = "auto",           -- "auto" (loading screen, else camera fade), "loading_screen", "camera" or "none"
    cover_check_ms = 500,     -- after asking for the loading screen, when to check it took (and paused nothing)
    fade_out_ms = 400,        -- camera fade to black
    fade_in_ms = 600,         -- camera fade back
    cover_max_ms = 90000,     -- the cover is taken down after this, whatever happens
    stream_ms = 1500,         -- after placement: IsStable must hold this long before the cover comes down
    stream_timeout_ms = 8000, -- give up waiting for IsStable and take the cover down anyway (noted in open)
}

-- g: the adapter; o: options (cover.DEFAULTS merged by the caller); result: the jump's result table (cover fields).
function cover.new(g, o, result)
    local c = {mode = nil, hidden = true, armed = false}
    result = result or {}

    local function log(msg) if g.log then g.log("cover: " .. msg) end end

    local function down(mode)
        if mode == "loading_screen" and g.loading_screen then g.loading_screen(false)
        elseif mode == "camera" and g.camera_fade then g.camera_fade(false, o.fade_in_ms / 1000) end
    end

    -- Take the cover down (idempotent). why: "placed", "finished", "timeout", ...
    function c.hide(why)
        if c.hidden then return end
        c.hidden = true
        down(c.mode)
        result.cover_hidden_by = why
        log("down (" .. tostring(why) .. ")")
    end

    local function arm()
        c.hidden = false
        if c.armed or not g.watchdog then return end
        c.armed = true
        g.watchdog(o.cover_max_ms, function() return c.hidden end, function()
            result.open = result.open or {}
            result.open[#result.open + 1] = "cover_timeout"
            c.hide("timeout")
        end)
    end

    local function camera(done)
        if not g.camera_fade then c.mode = nil; return done(nil) end
        local ok, err = g.camera_fade(true, o.fade_out_ms / 1000)
        if not ok then
            result.cover_fallback = (result.cover_fallback and (result.cover_fallback .. ",") or "")
                .. "camera_failed:" .. tostring(err)
            c.mode = nil
            return done(nil)
        end
        c.mode = "camera"; result.cover = "camera"; arm()
        g.after(o.fade_out_ms, function() done("camera") end)
    end

    -- Put the cover up, then call done(mode) (mode nil: no cover). location: the step's level, for the loading
    -- screen's background and tips.
    function c.show(location, done)
        local mode = o.cover or "auto"
        if mode == "none" then return done(nil) end
        if (mode == "auto" or mode == "loading_screen") and g.loading_screen then
            local paused0, control0 = g.paused(), g.field_control()
            local ok, err = g.loading_screen(true, location)
            if ok then
                c.mode = "loading_screen"; result.cover = "loading_screen"; arm()
                return g.after(o.cover_check_ms, function()
                    local why
                    if g.loading_screen_visible and not g.loading_screen_visible() then why = "not_shown"
                    elseif g.paused() and not paused0 then why = "pauses_game"
                    elseif control0 and not g.field_control() then why = "takes_field_control" end
                    if not why then return done("loading_screen") end
                    log("loading screen " .. why .. ": taken down")
                    down("loading_screen")
                    c.hidden, c.mode, result.cover = true, nil, nil
                    result.cover_fallback = "loading_screen_" .. why
                    if mode == "auto" then return camera(done) end
                    done(nil)
                end)
            end
            result.cover_fallback = "loading_screen_failed:" .. tostring(err)
            if mode == "loading_screen" then return done(nil) end
        end
        if mode == "auto" or mode == "camera" then return camera(done) end
        done(nil)
    end

    -- After placement: wait until the game reports stable for stream_ms (the area around the start point has
    -- streamed in), then take the cover down and call done(). Without a cover, done() at once.
    function c.reveal(done)
        if c.hidden then return done() end
        local deadline = g.now_ms() + o.stream_timeout_ms
        local since
        local function tick()
            if c.hidden then return done() end -- the watchdog or a finish got there first
            local now = g.now_ms()
            if g.stable() then since = since or now else since = nil end
            if since and now - since >= o.stream_ms then c.hide("placed"); return done() end
            if now >= deadline then
                result.open = result.open or {}
                result.open[#result.open + 1] = "streaming_unconfirmed"
                c.hide("placed_stream_timeout")
                return done()
            end
            g.after(250, tick)
        end
        tick()
    end

    return c
end

return cover
