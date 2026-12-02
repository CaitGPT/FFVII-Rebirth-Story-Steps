-- The core's one game-thread scheduler (2026-12-02).
--
-- Why. UE4SS 3.0.1's ExecuteInGameThread takes a Lua registry ref (luaL_ref) on the calling thread and frees it
-- (luaL_unref) on the game thread after the action, with no lock. When the two overlap, one registry slot can be handed
-- out twice; the next action's ref then holds something else, and UE4SS throws "[Lua::Registry::get_function_ref] Ref
-- was not function" outside its own error handling: the game dies (0xe06d7363). Seen 2026-11-21 (Simulator Upgrade)
-- and 2026-12-02 05:13 (a Chapter Select Plus location jump: the core's 250 ms polls each made one
-- ExecuteWithDelay + ExecuteInGameThread from the delay thread). Every call also inserts a new Lua thread into UE4SS's
-- unlocked lua_instances map (the other crash family of that report). Simulator Upgrade's fix, without its native pump:
--
--   * one real LoopAsync (the master, every tick_ms) holds every timer in a plain Lua table: after(ms, fn) and
--     watchdog(ms, done, fire) make no UE4SS call at all;
--   * due work goes into one queue, run on the game thread by at most ONE ExecuteInGameThread outstanding at a time.
--     The next one is made only after the last has finished and a whole master tick has passed (UE4SS frees the ref
--     just after the action returns). One that was queued but hasn't started (the game paused or loading) is never
--     replaced; one that started and never finished (a UE4SS error escaped it) is given up after stuck_s;
--   * a second real loop (1 s) starts a new master if UE4SS dropped it (a UE4SS error inside it removes the loop).
--
-- env: loop_async(ms, fn) (UE4SS LoopAsync), egt(fn) (ExecuteInGameThread), clock() -> seconds (fractional), log(msg).
local scheduler = {}

scheduler.DEFAULTS = {tick_ms = 50, stuck_s = 5, master_stale_s = 2}

function scheduler.new(env, opts)
    local o = {}
    for k, v in pairs(scheduler.DEFAULTS) do o[k] = (opts and opts[k] ~= nil) and opts[k] or v end
    local clock, log = env.clock, env.log or function() end
    local s = {timers = {}, queue = {}, issued = 0, ran = 0, errors = 0, dropped = 0, masters = 0}
    local out = nil           -- the outstanding game-thread call: {issued=, started=}
    local finished_at = -1e9  -- when the last game-thread call finished
    local last_tick = nil
    local tick_s = o.tick_ms / 1000

    -- After ms, fn runs on the game thread.
    function s.after(ms, fn)
        s.timers[#s.timers + 1] = {due = clock() + (ms or 0) / 1000, fn = fn}
    end
    -- After ms, fire() runs on the game thread unless done() is true by then.
    function s.watchdog(ms, done, fire)
        s.timers[#s.timers + 1] = {due = clock() + (ms or 0) / 1000, fn = fire, done = done}
    end

    -- On the game thread: everything queued, in order.
    local function drain()
        local me = out
        if me then me.started = clock() end
        while #s.queue > 0 do
            local fn = table.remove(s.queue, 1)
            local ok, err = pcall(fn)
            s.ran = s.ran + 1
            if not ok then
                s.errors = s.errors + 1
                if s.errors == 1 or s.errors % 100 == 0 then log("scheduler: error " .. tostring(err)) end
            end
        end
        finished_at = clock()
        if out == me then out = nil end
    end

    -- One master tick (the async thread; also called directly by tests).
    function s.tick()
        local now = clock()
        last_tick = now
        if #s.timers > 0 then
            local keep = {}
            for _, t in ipairs(s.timers) do
                if t.due <= now then
                    local skip = false
                    if t.done then
                        local ok, d = pcall(t.done)
                        skip = ok and d == true
                    end
                    if not skip then s.queue[#s.queue + 1] = t.fn end
                else
                    keep[#keep + 1] = t
                end
            end
            s.timers = keep
        end
        if #s.queue == 0 then return end
        if out then
            if out.started and now - out.started > o.stuck_s then
                -- A UE4SS error escaped the drain (pcall can't catch those): give it up; the rest is still queued.
                s.dropped = s.dropped + 1
                log("scheduler: a game-thread call never finished; starting another")
                out = nil
            else
                return -- queued and not started (paused, loading) or still running: never a second one
            end
        end
        if now - finished_at < tick_s then return end
        out = {issued = now}
        s.issued = s.issued + 1
        local ok, err = pcall(env.egt, drain)
        if not ok then
            out = nil
            log("scheduler: ExecuteInGameThread failed: " .. tostring(err))
        end
    end

    local function master()
        s.masters = s.masters + 1
        env.loop_async(o.tick_ms, function()
            local ok, err = pcall(s.tick)
            if not ok then log("scheduler: tick error " .. tostring(err)) end
            return false
        end)
    end
    function s.start()
        if s.started then return end
        s.started = true
        last_tick = clock()
        master()
        -- The watchdog loop: a master UE4SS dropped (an error inside it) is replaced.
        env.loop_async(1000, function()
            if last_tick and clock() - last_tick > o.master_stale_s then
                log("scheduler: master loop gone; starting another")
                last_tick = clock()
                master()
            end
            return false
        end)
    end
    function s.state() return {outstanding = out ~= nil, queued = #s.queue, timers = #s.timers} end
    return s
end

return scheduler
