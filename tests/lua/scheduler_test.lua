-- Offline checks of storysteps/scheduler.lua: the core's one game-thread scheduler (2026-12-02, the registry-ref race).
local scheduler = require("storysteps.scheduler")
local results = {}
local function test(name, fn)
    local ok, err = pcall(fn)
    results[#results + 1] = (ok and "ok   " or "FAIL ") .. "scheduler: " .. name .. (ok and "" or (": " .. tostring(err)))
end
local function eq(a, b, msg)
    if a ~= b then error(string.format("%s: expected %s, got %s", msg or "value", tostring(b), tostring(a)), 2) end
end

-- A fake UE4SS: time moves only when the test says; LoopAsync loops and ExecuteInGameThread actions are kept and run
-- by the test (game_frame runs the pending game-thread actions, as the game thread would).
local function fake()
    local f = {t = 0, loops = {}, pending = {}, egt_calls = 0, logs = {}}
    f.env = {
        clock = function() return f.t end,
        loop_async = function(ms, fn) f.loops[#f.loops + 1] = {ms = ms, fn = fn, next = f.t + ms / 1000} end,
        egt = function(fn) f.egt_calls = f.egt_calls + 1; f.pending[#f.pending + 1] = fn end,
        log = function(m) f.logs[#f.logs + 1] = m end,
    }
    function f.advance(s, step)
        local stop = f.t + s
        step = step or 0.01
        while f.t < stop - 1e-9 do
            f.t = f.t + step
            local keep = {}
            for _, l in ipairs(f.loops) do
                local alive = true
                if f.t + 1e-9 >= l.next then
                    l.next = f.t + l.ms / 1000
                    if l.fn() == true then alive = false end
                end
                if alive then keep[#keep + 1] = l end
            end
            f.loops = keep
            if f.frames then f.game_frame() end
        end
    end
    function f.game_frame()
        local run = f.pending
        f.pending = {}
        for _, fn in ipairs(run) do fn() end
    end
    return f
end

test("after() makes no UE4SS call; due work runs on the game thread in order", function()
    local f = fake()
    local s = scheduler.new(f.env)
    s.start()
    local order = {}
    s.after(300, function() order[#order + 1] = "b" end)
    s.after(100, function() order[#order + 1] = "a" end)
    eq(f.egt_calls, 0, "no ExecuteInGameThread when nothing is due")
    f.frames = true
    f.advance(0.5)
    eq(table.concat(order), "ab")
end)

test("never more than one ExecuteInGameThread outstanding, however many polls are due", function()
    local f = fake()
    local s = scheduler.new(f.env)
    s.start()
    local ran = 0
    -- five 250 ms poll chains (wait_for, cover keep, reveal, ...) for 10 s, the game thread busy (no frames) for 1 s
    for _ = 1, 5 do
        local function tick() ran = ran + 1; s.after(250, tick) end
        s.after(250, tick)
    end
    f.advance(1.0)
    eq(f.egt_calls, 1, "one call queued while the game thread hasn't run it (a load, a pause)")
    f.frames = true
    f.advance(9.0)
    assert(ran >= 150, "polls kept running: " .. ran)
    assert(f.egt_calls < ran, "fewer game-thread calls (" .. f.egt_calls .. ") than polls (" .. ran .. ")")
end)

test("the next call waits for the last to finish and one more master tick", function()
    local f = fake()
    local s = scheduler.new(f.env)
    s.start()
    s.after(0, function() end)
    f.advance(0.05)
    eq(f.egt_calls, 1)
    f.game_frame() -- runs and finishes at t = 0.05
    s.after(0, function() end)
    f.advance(0.04)
    eq(f.egt_calls, 1, "not within a tick of the last finishing")
    f.advance(0.06)
    eq(f.egt_calls, 2)
end)

test("a call that started and never finished (a UE4SS error escaped) is given up after stuck_s", function()
    local f = fake()
    local s = scheduler.new(f.env)
    s.start()
    local ran = {}
    s.after(0, function() error("UE4SS escape stand-in") end)
    s.after(0, function() ran[#ran + 1] = 2 end)
    f.advance(0.05)
    -- the stand-in: the action starts but is cut off before it finishes
    local action = f.pending[1]
    f.pending = {}
    local real_remove = table.remove
    local cut = false
    table.remove = function(t, i)
        if not cut then cut = true; local v = real_remove(t, i); error("escaped") end
        return real_remove(t, i)
    end
    pcall(action)
    table.remove = real_remove
    f.advance(3)
    eq(f.egt_calls, 1, "a started call is not replaced before stuck_s")
    f.advance(3)
    eq(f.egt_calls, 2, "replaced after stuck_s")
    f.game_frame()
    eq(ran[1], 2, "the work still queued ran")
end)

test("a watchdog fires on the game thread unless done() is true by then", function()
    local f = fake()
    f.frames = true
    local s = scheduler.new(f.env)
    s.start()
    local fired = {}
    s.watchdog(1000, function() return false end, function() fired[#fired + 1] = "a" end)
    s.watchdog(1000, function() return true end, function() fired[#fired + 1] = "b" end)
    f.advance(0.9)
    eq(#fired, 0)
    f.advance(0.3)
    eq(table.concat(fired), "a")
end)

test("a Lua error in one job is logged and the rest run", function()
    local f = fake()
    f.frames = true
    local s = scheduler.new(f.env)
    s.start()
    local ran = false
    s.after(0, function() error("boom") end)
    s.after(0, function() ran = true end)
    f.advance(0.2)
    eq(ran, true); eq(s.errors, 1)
end)

test("a dropped master loop is replaced by the watchdog loop", function()
    local f = fake()
    f.frames = true
    local s = scheduler.new(f.env)
    s.start()
    table.remove(f.loops, 1) -- UE4SS removed the master (an error escaped it)
    local ran = false
    s.after(0, function() ran = true end)
    f.advance(3.5)
    eq(s.masters, 2); eq(ran, true)
end)

return table.concat(results, "\n")
