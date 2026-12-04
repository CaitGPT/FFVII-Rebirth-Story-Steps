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
-- Seen in the game (2026-11-25, Epic 1.005, CSP Evidence-20261125c):
--   * the loading screen shows from Lua, keeps the game unpaused and field control; the camera fade showed nothing;
--   * the game takes its own loading screen down when a ChangeChapter's world change finishes, well before a long
--     teleport has streamed in, so the cover re-shows it while it should be up (result.cover_reshown);
--   * IsStable() (and IsMovingOnGround()) are true while the pawn floats over an area that hasn't loaded (a 1 km
--     hop: 8-12 s of no ground or low-detail stand-in geometry), so "streamed in" also needs the world's streaming
--     levels to settle: their counts unchanged for stream_quiet_ms and the visible count within stream_gap of the
--     should-be-loaded count. Right after a teleport the counts sit still for ~4 s before loading starts, hence 5 s.
--
-- Adapter calls (all optional; a missing one means "not available"):
--   loading_screen(show, location) -> ok, err     loading_screen_visible() -> bool
--   camera_fade(on, seconds) -> ok, err
--   streaming() -> {total, visible, pending, should, sig} | nil (the world's streaming levels)
--   sound_reset(fade) -> ok, err (the sound categories' temporary state, once as the cover comes down)
local cover = {}

cover.DEFAULTS = {
    cover = "auto",           -- "auto" (loading screen, else camera fade), "loading_screen", "camera" or "none"
    cover_check_ms = 500,     -- after asking for the loading screen, when to check it took (and paused nothing)
    cover_keep_ms = 250,      -- while the loading screen should be up: how often to check it still is
    fade_out_ms = 400,        -- camera fade to black
    fade_in_ms = 600,         -- camera fade back
    cover_max_ms = 90000,     -- the cover is taken down after this, whatever happens
    stream_ms = 1500,         -- after placement: IsStable must hold this long before the cover comes down
    stream_quiet_ms = 5000,   -- ... and the streaming-level counts must be unchanged this long
    stream_gap = 2,           -- ... with visible levels within this many of the should-be-loaded ones
    stream_timeout_ms = 30000, -- give up waiting and take the cover down anyway (noted in open)
    -- Then the party: the owner saw members drop in beside Cloud as the cover lifted (2026-11-30). Each visible
    -- member must be within reveal_near_cm of the player or past reveal_far_cm (left elsewhere by the story), for at
    -- most reveal_party_ms; then reveal_hold_ms more before the cover lifts.
    reveal_near_cm = 1000,
    reveal_far_cm = 6000,
    reveal_party_ms = 4000,
    reveal_hold_ms = 500,
    -- How often the reveal reads the party (an object search, 100-400 ms on the game thread) and the streaming levels
    -- (~300 levels, three calls each): both were read every 250 ms. The game clock here (now_ms) counts whole seconds,
    -- so the waits above already end on a second; a change is now seen up to 0.75 s later, under the cover.
    party_poll_ms = 1000,
    stream_poll_ms = 1000,
    cover_from_jump = true,   -- the location jump covers from the moment its load begins (one continuous load)
    black_zorder = 1000,      -- the black fade filter under a location jump's load (UEndMenuAPI.AddFadeFilter): above the
                              -- field and its HUD, under the loading screen (its spinner stays; 9000 hid it, 2026-12-01)
    cover_control_ms = 6000,  -- ... dropped when the player stays without field control under it this long
    sound_reset_fade = 0.5,   -- as the cover comes down, the sound categories' temporary state is reset (voices were
                              -- left silent after a jump, 2026-12-04); seconds of fade; false: not reset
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

    -- A black fade filter of the game's own (not the loading screen's widget, which the game takes down at its
    -- load's end): held under a location jump's load so nothing shows between its loading screen and the cover.
    -- Idempotent; c.hide takes it down too, and a watchdog after cover_max_ms.
    function c.black_on()
        if c.black_up then return true end
        if not g.black_filter then return false end
        local ok = g.black_filter(true, o.black_zorder)
        if not ok then return false end
        c.black_up = true
        result.black = (result.black or 0) + 1
        log("black up")
        if g.watchdog then
            g.watchdog(o.cover_max_ms, function() return not c.black_up end, function() c.black_off("timeout") end)
        end
        return true
    end
    function c.black_off(why)
        if not c.black_up then return end
        c.black_up = false
        g.black_filter(false)
        log("black down (" .. tostring(why) .. ")")
    end

    -- Take the cover down (idempotent). why: "placed", "finished", "timeout", ...
    function c.hide(why)
        c.black_off(why)
        if c.hidden then return end
        c.hidden = true
        down(c.mode)
        result.cover_hidden_by = why
        log("down (" .. tostring(why) .. ")")
        if g.sound_reset and o.sound_reset_fade then
            local ok, err = g.sound_reset(o.sound_reset_fade)
            result.sound_reset = ok and true or false
            log("sound categories reset" .. (ok and "" or (": failed " .. tostring(err))))
        end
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

    -- While the loading screen should be up, put it back if the game took it down (its own load finishing).
    local function keep(location)
        if not g.loading_screen_visible then return end
        local function tick()
            if c.hidden or c.mode ~= "loading_screen" then return end
            if not g.loading_screen_visible() then
                g.loading_screen(true, location)
                result.cover_reshown = (result.cover_reshown or 0) + 1
            end
            g.after(o.cover_keep_ms, tick)
        end
        g.after(o.cover_keep_ms, tick)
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
                    if not why then
                        keep(location)
                        return done("loading_screen")
                    end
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

    -- The party in place (see reveal_near_cm), then the hold, then the cover comes down and done().
    function c.hold(done)
        local start = g.now_ms()
        local function in_place()
            local me = g.pawn and g.pawn()
            local party = g.party and g.party()
            if not me or not party then return true end
            for _, m in ipairs(party) do
                local d = math.sqrt((m.x - me.x) ^ 2 + (m.y - me.y) ^ 2)
                if d > (o.reveal_near_cm or 1000) and d < (o.reveal_far_cm or 6000) then return false end
            end
            return true
        end
        local function tick()
            if c.hidden then return done() end
            local now = g.now_ms()
            if in_place() or now - start >= (o.reveal_party_ms or 4000) then
                result.reveal_party_ms = now - start
                return g.after(o.reveal_hold_ms or 500, function()
                    if not c.hidden then c.hide("placed") end
                    done()
                end)
            end
            g.after(o.party_poll_ms or 1000, tick)
        end
        tick()
    end

    -- After placement: wait until the game reports stable for stream_ms and the streaming levels have settled (the
    -- area around the start point has streamed in), then take the cover down and call done(). Without a cover,
    -- done() at once.
    function c.reveal(done)
        if c.hidden then return done() end
        local deadline = g.now_ms() + o.stream_timeout_ms
        local since, last_sig, quiet_since
        local stream, stream_read_at
        local function settled(now)
            if stream_read_at == nil or now - stream_read_at >= (o.stream_poll_ms or 1000) then
                stream, stream_read_at = g.streaming and g.streaming() or nil, now
            end
            local s = stream
            if not s then return true end -- the adapter can't tell: IsStable alone, as before
            if s.sig ~= last_sig then last_sig, quiet_since = s.sig, now end
            return now - quiet_since >= o.stream_quiet_ms and math.abs((s.should or 0) - (s.visible or 0)) <= o.stream_gap
        end
        local function tick()
            if c.hidden then return done() end -- the watchdog or a finish got there first
            local now = g.now_ms()
            if g.stable() then since = since or now else since = nil end
            local streamed = settled(now)
            if since and now - since >= o.stream_ms and streamed then return c.hold(done) end
            if now >= deadline then
                result.open = result.open or {}
                result.open[#result.open + 1] = "streaming_unconfirmed"
                return c.hold(function()
                    result.cover_hidden_by = "placed_stream_timeout"
                    done()
                end)
            end
            g.after(250, tick)
        end
        tick()
    end

    return c
end

return cover
