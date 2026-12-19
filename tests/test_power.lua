-- "Use as lock screen": the clock takes the screensaver's place, on the power button and on idle.
-- Run: cd tests && TZ=UTC luajit test_power.lua
package.path = "./?.lua;../?.lua;" .. package.path
local Sim = require("sim")
local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else fail = fail + 1; print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b))) end
end
local START = os.time{ year = 2026, month = 12, day = 14, hour = 12 }
local LOCK = START + 60   -- the press that locks
local seen

-- A power press as powerd makes it while awake: it leaves "active" for "screenSaver", then sends
-- IntoSS. Not while preventScreenSaver is set (a clock runs): then it ignores the button (seen
-- on the device, 2026-12-20), and only the clock's own reading of the key sees it.
local function power_press(d, source, force)
    if not force and (d.pss or 0) == 1 and (d.pst or "active") == "active" then
        d.power_key()
        return
    end
    d.pst = "screenSaver"
    d.dev:intoScreenSaver(source or 2)
end
local function active(d) return d.ctl and d.ctl.active or false end
local function deep_sleeps(D, from, to)
    local n = 0
    for _, w in ipairs(D.wakes) do if w > from and w <= to then n = n + 1 end end
    return n
end

-- o.on: the setting; o.source: powerd's source (2 = power button, 4 = hall sensor); o.keepalive;
-- o.wake_fails: powerd ignores "wakeUp"; o.late: its OutOfSS comes so late;
-- o.at: more { time, what } (what: "press", "tap", "charge", or a function);
-- o.check: { time, name } to note active(d) as seen[name]
local function lock(o)
    seen = {}
    local at = { { LOCK, function(d)
            power_press(d, o.source)
            seen.active, seen.screensaver, seen.sleeps = active(d), d.screensaver or 0, d.before_suspend or 0
            seen.shown, seen.idle, seen.listening = #d.frames, d.ctl and d.ctl.idle_started, d.dev.input.event_map[116] ~= nil
        end },
        { LOCK + 6, function(d) seen.pst6, seen.active6 = d.pst or "active", active(d) end } }
    for _, e in ipairs(o.at or {}) do at[#at + 1] = e end
    for _, c in ipairs(o.check or {}) do at[#at + 1] = { c[1], function(d) seen[c[2]] = active(d) end } end
    local D = Sim.run{ name = "power", idle = true, suspend_after = 1200, start = START, hours = o.hours or 0.25, power_hook = true,
        wake_fails = o.wake_fails, late = o.late, no_power_key = o.no_power_key, key_after_wake = o.key_after_wake, open_fails = o.open_fails,
        settings = { idle_clock = o.on, deep_sleep = o.deep_sleep },
        before = function(m, D)
            D.store.deskclock.idle_clock = o.on
            if o.deep_sleep ~= nil then D.store.deskclock.deep_sleep = o.deep_sleep end
            if o.keepalive then m.pluginshare.keepalive = true end
            D.dev = m.device
            if o.key_mapped then m.device.input.event_map[116] = o.key_mapped end
        end,
        at = at }
    seen.D, seen.err, seen.final = D, #D.errors, active(D)
    seen.asks, seen.resumes, seen.screensaver_end = D.wake_asks or 0, D.resumes or 0, D.screensaver or 0
    seen.keys, seen.opens, seen.closes = D.keys_read or 0, D.key_opens or 0, D.key_closes or 0
    seen.unmapped = D.dev.input.event_map[116] == o.key_mapped and D.dev.input.event_map_adapter.DeskClockPower == nil
    return D
end

-- The press: the clock shows and keeps running, on its own sleep loop.
lock{ on = true, check = { { START + 600, "later" } }, at = { { START + 610, "press" } } }
eq(seen.active, true, "lock: the clock shows"); eq(seen.screensaver, 0, "lock: no screensaver")
eq(seen.asks, 1, "lock: powerd asked to wake up"); eq(seen.pst6, "active", "lock: powerd back to active")
eq(seen.resumes, 0, "lock: its OutOfSS skipped (no Resume)"); eq(seen.sleeps, 0, "lock: no Suspend event")
eq(seen.listening, true, "lock: it reads the power key"); eq(seen.opens, 1, "lock: opened the key's device")
eq(seen.later, true, "lock: still running 10 min later")
eq(deep_sleeps(seen.D, LOCK, START + 600) >= 7, true, "lock: deep sleeps on its own timer")
eq(seen.final, false, "lock: a press while it sleeps closes it"); eq(seen.idle, true, "lock: started as the lock screen")
eq(seen.err, 0, "lock: no errors"); eq(seen.shown >= 1, true, "lock: the clock was drawn")
eq(seen.closes, 1, "lock: closed the key's device again"); eq(seen.unmapped, true, "lock: the key's mapping undone")
eq(seen.screensaver_end, 0, "lock: no screensaver at all")

-- A press while the clock is awake: 2 s in, 20 s in, and right after a tap.
for _, t in ipairs({ 2, 20 }) do
    lock{ on = true, at = { { LOCK + t, function(d) power_press(d) end } }, check = { { LOCK + t + 1, "after" } } }
    eq(seen.after, false, "awake press at +" .. t .. ": back to the page"); eq(seen.keys, 1, "awake press at +" .. t .. ": the key was read")
    eq(seen.screensaver_end, 0, "awake press at +" .. t .. ": no screensaver"); eq(seen.err, 0, "awake press at +" .. t .. ": no errors")
end
lock{ on = true, at = { { LOCK + 3, "tap" }, { LOCK + 10, function(d) power_press(d) end } }, check = { { LOCK + 9, "before" }, { LOCK + 11, "after" } } }
eq(seen.before, true, "tap then press: the tap kept it"); eq(seen.after, false, "tap then press: the press closed it")

-- A charger (or Qi stand) waking it: it stays, asleep. Then a press closes it.
lock{ on = true, at = { { START + 200, "charge" }, { START + 400, "press" } }, check = { { START + 300, "after_charge" } } }
eq(seen.after_charge, true, "charger: the clock stays"); eq(seen.final, false, "charger: a press then closes it")
eq(deep_sleeps(seen.D, START + 200, START + 300) >= 1, true, "charger: it went back to sleep")

-- A timer running: a press shows its controls, the clock stays.
lock{ on = true, at = { { LOCK + 2, function(d) d.ctl.timer.ends_at = LOCK + 3600 end },
        { LOCK + 4, function(d) power_press(d) end } }, check = { { LOCK + 6, "after" } } }
eq(seen.after, true, "timer: the press leaves it open"); eq(seen.err, 0, "timer: no errors")

-- The cover closed while it shows (awake, then asleep): KOReader's real sleep, not the clock.
for _, t in ipairs({ 3, 200 }) do
    lock{ on = true, at = { { LOCK + t, "cover" } }, check = { { LOCK + t + 70, "after" } } }
    eq(seen.after, false, "cover at +" .. t .. ": the clock closed"); eq(seen.D.suspends, 1, "cover at +" .. t .. ": KOReader's sleep asked for")
    eq(seen.screensaver_end, 1, "cover at +" .. t .. ": KOReader's screensaver (a real sleep)"); eq(seen.err, 0, "cover at +" .. t .. ": no errors")
end

-- A press while it sleeps, with a reminder waiting: the reminder shows, even when the same press
-- also comes in as a key event once awake. The next press closes it.
lock{ on = true, key_after_wake = true, at = {
        { LOCK + 100, function(d) d.ctl.lightReminder = function(c, now) if c.lit then return false end c.lit = true; c.touch_until = now + 60; return true end end },
        { LOCK + 130, "press" }, { LOCK + 140, "press" } },
    check = { { LOCK + 136, "after_first" }, { LOCK + 150, "after_second" } } }
eq(seen.after_first, true, "reminder: the first press shows it"); eq(seen.after_second, false, "reminder: the next press closes it")
eq(seen.err, 0, "reminder: no errors")
-- The same, without a reminder: one close, no error.
lock{ on = true, key_after_wake = true, at = { { LOCK + 130, "press" } }, check = { { LOCK + 136, "after" } } }
eq(seen.after, false, "press while asleep, key too: closed"); eq(seen.err, 0, "press while asleep, key too: no errors")

-- Another plugin had mapped the key: put back as it was.
lock{ on = true, key_mapped = "Power", at = { { LOCK + 20, function(d) power_press(d) end } } }
eq(seen.final, false, "mapped key: closed by a press"); eq(seen.unmapped, true, "mapped key: its mapping put back")
-- The key's device won't open: the clock still works, closed by a press while it sleeps.
lock{ on = true, open_fails = true, at = { { START + 330, "press" } } }
eq(seen.active, true, "open fails: the clock shows"); eq(seen.final, false, "open fails: a sleeping press closes it")
eq(seen.err, 0, "open fails: no errors")
-- Without the key listener, a wake it can't place closes it (it might have been the key).
lock{ on = true, no_power_key = true, at = { { START + 330, "charge" } }, check = { { START + 340, "after" } } }
eq(seen.after, false, "no key device: an unknown wake closes it")

-- The cover closed, but powerd never passes KOReader's sleep on: a press later locks again.
lock{ on = true, at = { { LOCK + 3, "cover" }, { LOCK + 70, function(d) d.screensaver = 0; d.dev.screen_saver_mode = false; d.cover = nil end },
        { LOCK + 120, function(d) d.pss = 0; power_press(d) end } }, check = { { LOCK + 121, "relocked" } } }
eq(seen.relocked, true, "after a cover sleep: a later press shows the clock again")

-- When the clock does not take over.
lock{ on = false }
eq(seen.active, false, "off: no clock"); eq(seen.screensaver, 1, "off: KOReader's screensaver"); eq(seen.asks, 0, "off: powerd left alone")
eq(seen.opens, 0, "off: the key left alone")
lock{ on = true, source = 4 }
eq(seen.active, false, "hall sensor: no clock"); eq(seen.screensaver, 1, "hall sensor: the screensaver"); eq(seen.asks, 0, "hall sensor: powerd left alone")
lock{ on = true, keepalive = true }
eq(seen.active, false, "keep-alive: no clock"); eq(seen.screensaver, 1, "keep-alive: the screensaver")
lock{ on = true, deep_sleep = false }
eq(seen.active, false, "no deep sleep: no clock"); eq(seen.screensaver, 1, "no deep sleep: KOReader's sleep")

-- powerd doesn't come back: give up, KOReader's own screensaver (and sleep) instead.
lock{ on = true, wake_fails = true }
eq(seen.active, true, "wake fails: the clock showed first"); eq(seen.active6, false, "wake fails: the clock closed")
eq(seen.screensaver_end, 1, "wake fails: KOReader's screensaver"); eq(seen.err, 0, "wake fails: no errors")
eq(seen.unmapped, true, "wake fails: the key's mapping undone")

-- powerd's OutOfSS comes after the fallback check: still skipped, the clock keeps running.
lock{ on = true, late = 8, check = { { START + 600, "later" } }, at = { { START + 610, "press" } } }
eq(seen.later, true, "late OutOfSS: the clock still runs"); eq(seen.resumes, 0, "late OutOfSS: skipped")
eq(seen.screensaver_end, 0, "late OutOfSS: no screensaver"); eq(seen.final, false, "late OutOfSS: a press closes it")

-- If powerd passed a press on while the clock is awake: back to the page, powerd woken again.
lock{ on = true, at = { { LOCK + 3, function(d) power_press(d, nil, true) end } }, check = { { LOCK + 4, "after" } } }
eq(seen.after, false, "passed-on press: the clock closed"); eq(seen.asks, 2, "passed-on press: powerd asked back again")
eq(seen.screensaver_end, 0, "passed-on press: no screensaver"); eq(seen.resumes, 0, "passed-on press: no Resume")

-- No power key device found: the clock still works; a press while it sleeps closes it.
lock{ on = true, no_power_key = true, at = { { START + 330, "press" } } }
eq(seen.active, true, "no key device: the clock shows"); eq(seen.final, false, "no key device: a press while asleep closes it")
eq(seen.opens, 0, "no key device: nothing opened"); eq(seen.err, 0, "no key device: no errors")

-- KOReader's own sleep and wake (setting off): its pair goes through, nothing skipped.
lock{ on = false }
eq(seen.D.dev.screen_saver_mode, true, "off: KOReader in screensaver mode")
seen.D.dev:outofScreenSaver(1)
eq(seen.D.resumes, 1, "off: KOReader's own OutOfSS goes through")
-- A stray OutOfSS with the setting off (no wakeUp of ours): goes through too.
lock{ on = false }
seen.D.dev.screen_saver_mode = false
seen.D.dev:outofScreenSaver(1)
eq(seen.D.resumes, 1, "off: a stray OutOfSS goes through")

-- The idle path with deep sleep off: KOReader's own sleep, no clock.
do
    local D = Sim.run{ name = "power", idle = true, start = START, hours = 0.5, power_hook = true,
        settings = { idle_clock = true, deep_sleep = false },
        before = function(m, D) D.store.deskclock.deep_sleep = false end }
    eq(D.ctl == nil or not D.ctl.active, true, "idle, no deep sleep: no clock")
    eq(#D.frames, 0, "idle, no deep sleep: nothing drawn")
end

print(("%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
