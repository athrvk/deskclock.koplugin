-- The clock with KOReader's real auto-suspend plugin and a model of the Kindle's own
-- 5-minute timer: which of the three gets its turn, in every situation.
-- Needs KOReader's files: KOREADER_DIR, or ~/koreader-emu/app/lib/koreader.
package.path = "../?.lua;" .. package.path
local Sim = dofile("sim.lua")
local dir = os.getenv("KOREADER_DIR") or (os.getenv("HOME") or "") .. "/koreader-emu/app/lib/koreader"
local file = dir .. "/plugins/autosuspend.koplugin/main.lua"
local f = io.open(file, "rb")
if not f then print("skipped: no KOReader in " .. dir) return end
f:close()

local pass, fail = 0, 0
local function eq(got, want, what)
    if got == want then pass = pass + 1 else fail = fail + 1; print(("FAIL %s: got %s, want %s"):format(what, tostring(got), tostring(want))) end
end
local START, KINDLE = os.time{ year = 2026, month = 6, day = 10, hour = 12 }, 300

-- o.timeout: KOReader's auto-suspend in seconds; o.clock: "Show the clock instead of sleeping";
-- o.charging(t), o.full; o.mute: the Kindle doesn't say whether it's kept awake when asked at the start; o.at = { { seconds, what(world) }, ... }.
-- Returns what happened after the last of these events: { what, seconds since then }.
local function world(o)
    local w = { events = {}, tasks = 0, resets = {} }
    local function now() return os.time() - START end
    local function note(what) w.events[#w.events + 1] = { now(), what } end
    o.start, o.idle = START, true
    o.before = function(m, D)
        w.D, w.share, w.UI, w.dev = D, m.pluginshare, m["ui/uimanager"], m.device
        local power, UI, sleeper, dev = m.device.getPowerDevice(), m["ui/uimanager"], m.deskclock_sleeper, m.device
        D.store.deskclock.idle_clock = o.clock ~= false
        D.store.auto_suspend_timeout_seconds = o.timeout or 1200
        power.isCharging = function() return o.charging ~= nil and o.charging(now()) and not o.full end   -- a full Kindle says no
        power.isCharged = function() return o.full == true end
        power.resetT1Timeout = function()
            if D.pss == 1 then note("reset while kept awake") end
            note("reset")
        end
        local set = sleeper.set_prevent_screensaver
        sleeper.set_prevent_screensaver = function(v) set(v); if v == 1 then note("awake") elseif not dev.screen_saver_mode then note("reset") end end
        local ask = sleeper.prevent_screensaver
        sleeper.prevent_screensaver = function() if not o.mute or D.pss then return ask() end end
        dev.canSuspend = function() return true end
        for _, no in ipairs({ "canStandby", "canPowerOff", "hasAuxBattery" }) do dev[no] = function() return false end end
        function UI:getElapsedTimeSinceBoot() return D.mono end
        -- KOReader counts in microseconds: no wait so short that the pretend time stands still.
        local schedule = UI.scheduleIn
        function UI:scheduleIn(sec, f) return schedule(self, sec > 0 and math.max(sec, 1e-4) or sec, f) end
        function UI:suspend()
            note("koreader"); w.sleep()
        end
        m["ui/time"] = { to_number = function(x) return x end, format_time = tostring }
        m.optmath, m["ui/network/manager"], m.datetime = {}, {}, {}
        local Plugin = assert(loadfile(file))()
        w.as = setmetatable({}, { __index = Plugin })
        w.as:init()
        -- The same task, but a loop without end is stopped and noted.
        local last, n = nil, 0
        w.as:_unschedule_kindle()
        w.as.kindle_task = function()
            n = last == D.mono and n + 1 or 0; last = D.mono
            if n > 200 then return note("frozen") end
            w.as:_schedule_kindle()
        end
        w.as:_start_kindle()
        m["apps/filemanager/filemanager"] = { instance = { autosuspend = w.as } }
        m["apps/reader/readerui"] = {}
    end
    function w.touch() w.as:onInputEvent(); w.D.plugin:onInputEvent() end
    function w.start()
        if w.D.ctl and w.D.ctl.active then w.void = true end   -- no menu while the clock is there
        w.touch(); w.D.start()
    end
    -- (Only a clock that is there can be closed: a random day that tries otherwise doesn't count.)
    local function there() local yes = w.D.ctl and w.D.ctl.active; if not yes then w.void = true end return yes end
    function w.tap_close() if there() then w.touch(); w.D.ctl:stop() end end
    function w.press_close() if there() then w.D.ctl:stop() end end   -- the power button: KOReader sees no touch
    function w.fails() if there() then w.D.ctl:guard(function() error("broken") end) end end
    -- The cover, or the power button outside the clock, and back. The clock's window hears it first.
    function w.sleep()
        if w.dev.screen_saver_mode then w.void = true return end
        local ctl = w.D.ctl
        if ctl then ctl:guard(function() ctl:onHostSuspend() end) end
        w.dev.screen_saver_mode = true; w.as:onSuspend(); w.D.plugin:onSuspend(); note("asleep")
    end
    function w.wake()
        if not w.dev.screen_saver_mode then w.void = true return end
        w.touch()   -- KOReader takes every event as input, the one that wakes it up, too
        w.dev.screen_saver_mode = false
        if w.D.pss ~= 1 then note("reset") end
        local ctl = w.D.ctl
        if ctl then ctl:guard(function() ctl:onHostResume() end) end
        w.as:onResume(); w.D.plugin:onResume()
    end
    local from, at = 0, o.at or {}
    o.at = {}
    for i, e in ipairs(at) do o.at[i] = { START + e[1], function() w.UI:nextTick(function() from = now(); e[2](w) end) end }; from = e[1] end
    -- KOReader hears when the charger goes.
    local last = from
    for sec = 1, o.charging and last + (o.watch or 2 * (o.timeout or 1200) + 900) or 0 do
        if o.charging(sec - 1) and not o.charging(sec) then o.at[#o.at + 1] = { START + sec, function() w.as:onNotCharging() end } end
    end
    table.sort(o.at, function(a, b) return a[1] < b[1] end)
    o.hours = (last + (o.watch or 2 * (o.timeout or 1200) + 900)) / 3600
    w.done = Sim.run(o)
    -- The Kindle sleeps when nothing reset its timer for 5 minutes, unless kept awake.
    local told, seen = 0, {}
    for _, e in ipairs(w.events) do
        if told and e[1] - told > KINDLE then seen[#seen + 1] = { told + KINDLE, "kindle" } end
        if e[2] == "asleep" then told = false   -- from here the Kindle's timer doesn't matter
        elseif e[2] == "awake" then told = false; seen[#seen + 1] = { e[1], "clock" }
        elseif e[2] == "reset" then told = e[1]; w.resets[#w.resets + 1] = e[1]
        else seen[#seen + 1] = e end
    end
    if told and o.hours * 3600 - told > KINDLE then seen[#seen + 1] = { told + KINDLE, "kindle" } end
    table.sort(seen, function(a, b) return a[1] < b[1] end)
    w.seen = seen
    for _, e in ipairs(seen) do if e[1] > from then w.first, w.after = e[2], e[1] - from; break end end
    for _, e in ipairs(seen) do w[e[2]] = (w[e[2]] or 0) + 1 end
    if w.void then return w end
    eq(w.frozen, nil, o.name .. ": KOReader never spins"); eq(w["reset while kept awake"], nil, o.name .. ": no reset while kept awake")
    return w
end
local function first(name, o, what, seconds)
    o.name = name
    local w = world(o)
    local s = ("%s after %s s"):format(tostring(w.first), tostring(w.after))
    eq(w.first == what and (not seconds or w.after ~= nil and math.abs(w.after - seconds) <= 12), true, ("%s: %s, want %s after %s s"):format(name, s, what, tostring(seconds)))
    return w
end
local always = function() return true end
local function idle_then(what) return { { 10, function(w) w.touch() end }, { 1300, what } } end   -- the clock came at 1195

-- the clock comes 15 s before KOReader would sleep, whatever the time is set to
for _, t in ipairs({ 60, 120, 300, 600, 1200, 3600, 4 * 3600 }) do first("set to " .. t, { timeout = t }, "clock", t - 15) end
first("auto-suspend switched off", { timeout = -1 }, "clock", 585)
-- again and again, however it was closed
first("started and closed by hand", { at = { { 10, function(w) w.start() end }, { 900, function(w) w.tap_close() end } } }, "clock", 1185)
first("closed after a minute", { at = { { 10, function(w) w.start() end }, { 70, function(w) w.tap_close() end } } }, "clock", 1185)
first("came by itself, tapped away", { at = idle_then(function(w) w.tap_close() end) }, "clock", 1185)
first("came by itself, power button", { at = idle_then(function(w) w.press_close() end) }, "clock", 1185)
first("power button right after it came", { at = { { 10, function(w) w.touch() end }, { 1200, function(w) w.press_close() end } } }, "clock", 1185)
local function long(how) return { { 10, function(w) w.start() end }, { 14 * 3600, function(w) w[how](w) end } } end
first("after a night of clock, tapped away", { at = long("tap_close") }, "clock", 1185)
first("after a night of clock, power button", { at = long("press_close") }, "clock", 1185)
-- on the charger
first("charging", { charging = always }, "clock", 1185)
first("charging, after a clock", { charging = always, at = idle_then(function(w) w.press_close() end) }, "clock", 1185)
first("full, on the charger", { charging = always, full = true, at = idle_then(function(w) w.press_close() end) }, "clock", 1185)
first("taken off the charger", { charging = function(t) return t < 700 end }, "clock", 1185)
first("put on the charger", { charging = function(t) return t > 700 end }, "clock", 1185)
-- a clock that fails lets the Kindle sleep, and doesn't come again until a touch
local w = first("the clock fails", { at = idle_then(function(w) w.fails() end) }, "koreader", 1210); eq(w.clock, 1, "the clock fails: not again by itself")
w = first("the clock fails at once", { at = { { 10, function(w) w.start() end }, { 12, function(w) w.fails() end } } }, "koreader", 1200)
first("the clock fails right after it came", { at = { { 10, function(w) w.touch() end }, { 1200, function(w) w.fails() end } } }, "koreader", 1200)
first("the clock failed, then a touch", { at = { { 10, function(w) w.start() end }, { 12, function(w) w.fails() end }, { 100, function(w) w.touch() end } } }, "clock", 1185)
-- sleep and wake in between
local function nap(from, to) return { from, function(w) w.sleep() end }, { to, function(w) w.wake() end } end
local a, b = nap(400, 2000)
first("after a nap", { at = { { 10, function(w) w.touch() end }, a, b } }, "clock", 1185)
first("after a clock and a nap", { at = { { 10, function(w) w.start() end }, { 300, function(w) w.tap_close() end }, a, b } }, "clock", 1185)
a, b = nap(1300, 5000)
first("a nap in the clock that came by itself", { at = { { 10, function(w) w.touch() end }, a, b } }, "clock", 1185)
a, b = nap(70000, 71000)
for _, on in ipairs({ true, false }) do
    first("a nap in a clock started by hand, switch " .. tostring(on), { clock = on, at = { { 10, function(w) w.start() end }, a, b, { 140000, function(w) w.tap_close() end } } }, on and "clock" or "koreader", on and 1185 or 1200)
end
first("the clock failed, then a nap", { at = { { 10, function(w) w.start() end }, { 60, function(w) w.fails() end }, nap(70, 2000) } }, "clock", 1185)
-- the Kindle doesn't answer: the clock must not leave it awake for good
local function pss(w) eq(w.D.pss, 0, "no answer at the start: not kept awake after the clock") end
world{ name = "no answer at the start", mute = true, watch = 60, at = { { 10, function(w) w.start() end }, { 900, function(w) w.tap_close() end }, { 910, pss } } }
-- kept awake on purpose: hands off
w = world{ name = "keep alive", at = { { 1, function(w) w.share.keepalive = true; w.D.pss = 1; w.events[#w.events + 1] = { 1, "awake" } end } } }; eq(w.clock, 1, "keep alive: no clock over it")   -- (1: the note above)
-- the switch is off: KOReader sleeps as it's set, also after a clock
first("switch off", { clock = false }, "koreader", 1200)
first("switch off, after a clock", { clock = false, at = { { 10, function(w) w.start() end }, { 900, function(w) w.tap_close() end } } }, "koreader", 1200)
first("switch off, after a night of clock", { clock = false, at = long("tap_close") }, "koreader", 1200)
first("switch off, power button", { clock = false, at = long("press_close") }, "koreader", 1200)
first("switch off, the clock fails", { clock = false, at = long("fails") }, "koreader", 1200)
first("switch off, auto-suspend off", { clock = false, timeout = -1, at = long("tap_close") }, "kindle", 300)

-- and anything in any order: the same random days each time, more with RUNS=1000
local seed = tonumber(os.getenv("SEED")) or 1
local function dice(n) seed = (seed * 16807) % 2147483647; return seed % n + 1 end
local void, runs = 0, tonumber(os.getenv("RUNS")) or 40
for i = 1, runs do
    local t = ({ 60, 120, 300, 900, 1200, 3600 })[dice(6)]
    local on = i % 4 ~= 0   -- "Show the clock instead of sleeping"
    local at, told, plug, now = {}, {}, {}, 10
    local clock, failed, ran = false, false, false   -- clock: "hand" or "self"
    local function add(what) at[#at + 1], told[#told + 1] = { now, function(w) w[what](w) end }, now .. " " .. what end
    local function some() return ({ 1, 20, 200, 900, 5000, 60000 })[dice(6)] end
    add("touch")
    for _ = 1, dice(9) do
        if dice(5) == 1 then   -- the cover, closed for a while
            now = now + (clock and some() or dice(t - 30)); add("sleep"); now = now + some(); add("wake")
            failed = false
            if clock == "self" then clock = false; now = now + 5 end
            ran = ran and clock == "hand"
        elseif clock then   -- leave it after a second or a night, in one of the three ways
            now = now + some()
            local how = ({ "tap_close", "press_close", "fails" })[dice(3)]
            add(how); clock, failed = false, how == "fails"
        elseif dice(3) == 1 then now = now + dice(t - 30); add("touch"); failed = false
        elseif dice(2) == 1 then now = now + dice(t - 30); add("start"); clock, failed, ran = "hand", false, true
        elseif on and not failed then now = now + t - 8 + dice(4); told[#told + 1] = now .. " (came by itself)"; clock = "self" end
    end
    if clock then now = now + 100; add("press_close"); failed = false end
    for k = 1, dice(4) - 1 do plug[k] = dice(now + t) end
    table.sort(plug)
    local function charging(sec) local on = false; for _, p in ipairs(plug) do if sec >= p then on = not on end end; return on end
    local name = ("day %d, %d s, switch " .. (on and "on" or "off") .. ", full %s, plug %s: %s"):format(i, t, tostring(i % 5 == 0), table.concat(plug, "/"), table.concat(told, ", "))
    local w = world{ name = name, timeout = t, charging = charging, full = i % 5 == 0, clock = on, at = at, watch = t + 400 }
    if w.void then void = void + 1
    elseif not on and not ran then   -- KOReader on its own: not ours to test
    elseif failed or not on then   -- it stays away, and the Kindle sleeps, but not too early
        eq(w.first ~= "clock", true, name .. ": no clock")
        if not charging(now + t) then eq((w.first == "koreader" or failed and w.first == "kindle") and w.after >= t - 30, true, name .. ": then sleep: " .. tostring(w.first) .. " " .. tostring(w.after)) end
    else eq(w.first, "clock", name .. ": what comes next"); eq(w.kindle, nil, name .. ": the Kindle never sleeps first") end
end
eq(void < runs / 4, true, "most random days count: " .. void .. " of " .. runs .. " don't")

print(pass .. " passed, " .. fail .. " failed")
os.exit(fail == 0 and 0 or 1)
