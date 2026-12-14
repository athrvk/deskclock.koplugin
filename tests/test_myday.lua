-- My day inside the running clock: the real main.lua on a pretend Kindle (sim.lua).
-- Run: cd tests && TZ=UTC luajit test_myday.lua
package.path = "./?.lua;../?.lua;" .. package.path
local F = require("myday_fixture")
local Sim = require("sim")
local MON = "2026-12-14"
local function at(hm, date) return F.at(date or MON, hm) end

local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else
        fail = fail + 1
        print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b)))
    end
end
-- A table as Lua text: what the pretend plan file holds.
local function dump(v)
    if type(v) ~= "table" then return type(v) == "string" and ("%q"):format(v) or tostring(v) end
    local t = {}
    for k, x in pairs(v) do t[#t + 1] = ("[%s]=%s"):format(type(k) == "string" and ("%q"):format(k) or k, dump(x)) end
    return "{" .. table.concat(t, ",") .. "}"
end
local function plan(change) local t = F.base(); if change then change(t) end; return dump(t) end
local function run(o)
    if o.plan == nil then o.plan = plan() end
    o.settings = o.settings or {}
    local D = Sim.run(o)
    if not o.errors then eq(#D.errors, 0, (o.name or "run") .. ": no errors " .. tostring(D.errors[1])) end
    return D
end
local function hm(t) return t and os.date("%H:%M", t) end
-- first frame showing (or, with want = false, no longer showing) a reminder
local function first(D, from)
    for _, f in ipairs(D.frames) do if f.t >= (from or 0) and f.view and f.view.reminder then return f end end
end
local function gone(D, from)
    for _, f in ipairs(D.frames) do if f.t >= from and not (f.view and f.view.reminder) then return f end end
end
-- what the last frame at or before a time showed
local function shown(D, t)
    local last; for _, f in ipairs(D.frames) do if f.t <= t then last = f end end
    local v = last and last.view
    if not v then return "plain" end
    return v.reminder and v.reminder.text or v.line and v.line.label or ""
end

-- an ordinary reminder
local D = run{ name = "evening", start = at("17:30:20"), hours = 1 }
eq(hm(first(D).t), "17:50", "appears on time"); eq(D.flashes, 1, "one flash"); eq(hm(gone(D, first(D).t).t), "18:10", "gone at the event")
eq(shown(D, at("17:49:30")), "Run", "line before"); eq(shown(D, at("18:10:30")), "Supper", "line after"); eq(D.active, true, "still running")
eq(shown(D, at("18:00:30")), "Pack up. Run in 10 min", "counts down")
eq(first(D).mode, "full", "appears with a full refresh"); eq(gone(D, first(D).t).mode, "full", "goes with a full refresh")

-- the clock opens late
D = run{ name = "late", start = at("18:00:10"), hours = 0.1 }
eq(D.frames[1].view.reminder ~= nil, true, "opened late: there at once"); eq(D.flashes, 1, "opened late: one flash")
D = run{ name = "too late", start = at("18:11:10"), hours = 0.1 }
eq(first(D), nil, "after the event: nothing"); eq(D.flashes, 0, "after the event: no flash")

-- the idle clock: power button lights the reminder up, a tap dismisses it
local seen = {}
local function look(name) return function(d) seen[name] = { active = d.ctl.active, shows = d.ctl:dayView(os.time()), controls = d.ctl:controlsVisible() } end end
D = run{ name = "idle", idle = true, start = at("17:40"), hours = 1, at = {
    { at("17:55:20"), "press" }, { at("17:55:24"), look("pressed") }, { at("17:55:26"), "tap" }, { at("17:55:28"), look("tapped") },
    { at("17:58:20"), look("later") },
    { at("18:07:20"), "press" }, { at("18:07:22"), look("second") },
} }
eq(seen.pressed.active, true, "idle: the press keeps the clock"); eq(seen.pressed.controls, false, "idle: no buttons over a reminder")
eq(seen.pressed.shows.reminder ~= nil, true, "idle: the reminder is still there"); eq(seen.tapped.shows.reminder, nil, "idle: the tap dismisses it")
eq(seen.tapped.active, true, "idle: the clock stays"); eq(seen.later.shows.reminder, nil, "idle: it stays dismissed")
eq(seen.second.active, false, "idle: with no reminder, a press closes the clock as before")
eq(D.flashes, 1, "idle: one flash")

-- KOReader's own auto-suspend, from its shortest time on: the clock is there before
for _, t in ipairs({ 60, 75, 120, 300, 1200 }) do
    local D = run{ name = "idle before " .. t, idle = true, suspend_after = t, start = at("12:00"), hours = t / 3600 + 0.02 }
    local from = D.frames[1] and D.frames[1].t - at("12:00"); eq(from ~= nil and from <= t - 10 and from >= t - 20, true, "idle: before KOReader sleeps after " .. t .. " s: " .. tostring(from))
end

-- A Kindle sleeps by itself after 5 minutes unless it's told that it's in use. KOReader's
-- auto-suspend plugin does that, but gives up for good once it finds the clock running or
-- the Kindle charging. So the clock tells it, too, while it waits for its turn.
local function in_use(name, o)
    local told, touched = {}, {}
    o.name, o.idle, o.suspend_after, o.start = name, true, 1200, at("12:00")
    o.before = function(m)
        local p = m.device.getPowerDevice()
        p.resetT1Timeout = function() told[#told + 1] = os.time() end
        p.isCharging = function() return o.charging ~= nil and o.charging(os.time()) end
        p.isCharged = function() return o.full == true end
        m["apps/filemanager/filemanager"] = { instance = { autosuspend = { onInputEvent = function() touched[#touched + 1] = os.time() end } } }
    end
    o.at = {}
    for i, e in ipairs(o.events or {}) do o.at[i] = { at(e[1]), e[2] } end
    return told, run(o), touched
end
-- the longest the Kindle heard nothing between two times, and how often it was told
local function silence(told, from, to)
    local worst, last, n = 0, at(from), 0
    for _, t in ipairs(told) do if t > at(from) and t < at(to) then worst, last, n = math.max(worst, t - last), t, n + 1 end end
    return math.max(worst, at(to) - last), n
end
local function quit(x) x.ctl:stop() end
local told, _, touched = in_use("in use", { hours = 1.6, events = { { "12:40", quit }, { "12:59:40", function(x) seen.early = x.ctl.active end }, { "13:00:20", function(x) seen.back = x.ctl.active end } } })
for _, w in ipairs({ { "12:00:00", "12:19:40", "at first" }, { "12:40:00", "12:59:40", "after the clock" } }) do
    local longest, n = silence(told, w[1], w[2]); eq(longest <= 285, true, "in use: told in time " .. w[3] .. ": " .. longest .. " s"); eq(n <= 6, true, "in use: and not all the time: " .. n)
end
eq(select(2, silence(told, "12:20:00", "12:40:00")), 0, "in use: not while the clock runs"); eq(seen.early, false, "in use: (not yet)"); eq(seen.back, true, "in use: the clock comes back")
eq(touched[1], at("12:40"), "in use: closing the clock counts as a touch, so KOReader doesn't sleep first")
local busy = function(t) return t > at("12:03") and t < at("12:06") end
told = in_use("in use: charging", { hours = 0.3, charging = busy }); eq(silence(told, "12:00:00", "12:17:00") <= 285, true, "in use: the same while charging")
told = in_use("in use: full", { hours = 0.3, full = true, charging = function() return true end }); eq(silence(told, "12:00:00", "12:17:00") <= 285, true, "in use: a full battery is fine")
-- never while something keeps the Kindle awake: KOReader warns that it crashes then
told = in_use("in use: kept awake", { hours = 0.3, events = { { "12:00:01", function(x) x.pss = 1 end } } }); eq(#told, 0, "in use: hands off while the Kindle is kept awake")
told = in_use("in use: keep-alive", { hours = 0.3, events = { { "12:00:01", function() package.loaded.pluginshare.keepalive = true end } } }); eq(#told, 0, "in use: and with KOReader's keep-alive")
told, _, touched = in_use("in use: the clock fails", { errors = true, hours = 0.6, events = { { "12:25", function(x) x.ctl:guard(function() error("broken") end) end } } }); eq(#touched, 1, "in use: a clock that fails is a touch, too: or KOReader could freeze")
do   -- a message that didn't get out is tried again at the next look
    local tries = 0
    local o = { hours = 0.3, events = { { "12:00:01", function(x) local p, tell = x.powerd, x.powerd.resetT1Timeout; p.resetT1Timeout = function() tries = tries + 1; if tries == 2 then error("no answer") end; tell() end end } } }
    local longest = silence((in_use("in use: tried again", o)), "12:00:00", "12:17:00"); eq(longest <= 285, true, "in use: tried again soon after a failure: " .. longest .. " s, " .. tries)
end
told = in_use("in use: not a Kindle", { hours = 0.3, not_kindle = true }); eq(#told, 0, "in use: only on a Kindle")

-- dismissed, closed, opened again
local store = {}
D = run{ name = "first run", store = store, start = at("17:45"), hours = 0.3, at = {
    { at("17:55:20"), "press" }, { at("17:55:26"), "tap" }, { at("17:55:40"), function(d) d.ctl:stop() end } } }
D = run{ name = "second run", store = store, start = at("18:05"), hours = 0.1 }
eq(first(D), nil, "opened again: still dismissed"); eq(D.flashes, 0, "opened again: no flash")

-- not dismissed: it doesn't flash again when the clock is opened again
store = {}
run{ name = "flash 1", store = store, start = at("17:52"), hours = 0.05 }
D = run{ name = "flash 2", store = store, start = at("18:00"), hours = 0.05 }
eq(first(D) ~= nil, true, "not dismissed: shows again"); eq(D.flashes, 0, "not dismissed: but doesn't flash again")

-- two presses without a tap
D = run{ name = "two presses", idle = true, start = at("17:40"), hours = 0.4, at = {
    { at("17:55:20"), "press" }, { at("17:58:20"), "press" }, { at("17:58:22"), look("two") } } }
eq(seen.two.active, false, "two presses without a tap: the second closes the clock")

-- started by hand: a press shows the reminder without the buttons, later presses as before
D = run{ name = "by hand", start = at("17:45"), hours = 0.6, at = {
    { at("17:55:20"), "press" }, { at("17:55:24"), look("hand1") }, { at("17:55:26"), "tap" },
    { at("17:59:20"), "press" }, { at("17:59:24"), look("hand2") } } }
eq(seen.hand1.controls, false, "by hand: no buttons over a reminder"); eq(seen.hand2.controls, true, "by hand: buttons again after it")
eq(seen.hand2.active, true, "by hand: a press never closes it")

-- KOReader's own sleep while the idle clock shows a reminder
D = run{ name = "real sleep", idle = true, start = at("17:40"), hours = 0.5, at = {
    { at("17:55:20"), "press" }, { at("17:55:26"), function(d) d.ctl.lit_key = nil; d.ctl:onHostSuspend() end },
    { at("17:57:00"), function(d) d.ctl:onHostResume() end }, { at("17:57:05"), look("woke") } } }
eq(seen.woke.active, true, "waking from a real sleep also shows the reminder first")

-- a focus timer underneath
D = run{ name = "focus", start = at("17:35"), hours = 0.6, at = {
    { at("17:40"), function(d) d.ctl:action("focus_start") end }, { at("17:55:20"), "press" }, { at("17:55:26"), "tap" },
    { at("17:56:30"), function(d) seen.left = require("deskclock_logic").timer_minutes_left(d.ctl.timer, os.time()) end } } }
eq(hm(first(D).t), "17:50", "focus: the reminder wins"); eq(seen.left, 9, "focus: kept counting behind it")

-- a timer ending in the reminder's minute: one alert, not two
D = run{ name = "both", start = at("17:40"), hours = 0.4, at = { { at("17:40:01"), function(d) d.ctl:action("timer_start", 10) end } } }
eq(D.flashes, 1, "a timer ending with a reminder: one flash")

-- the front light: up and back, as often as the plan says, and never left up
local function lights(o)
    o.start, o.hours, o.name = at("17:49:20"), 0.1, "light"
    local D = run(o); return table.concat(D.lights, " "), D
end
local seq
seq, D = lights{ light = 5 }
eq(seq, "19 5 19 5", "2 blinks to 80%, back to 5 each time"); eq(D.light, 5, "the light is as it was")
eq(table.concat(D.states, " "), "5 5 5 5", "a crash at any moment would restore 5"); eq(D.state.blink, nil, "and nothing is left to restore after it")
eq(D.flashes, 1, "with 3 flashes")
seq, D = lights{ light = 0 }; eq(seq, "19 0 19 0", "light off: blinks and goes off again")
seq, D = lights{ light = 24 }; eq(seq, "", "already at full: left alone"); eq(D.flashes, 1, "but the screen flashes")
seq, D = lights{ light = 5, plan = plan(function(t) t.items.run.remind.alert = { blink = 3 } end) }
eq(seq, "24 5 24 5 24 5", "blinks without flashes"); eq(D.flashes, 0, "no flash")
seq, D = lights{ light = 5, plan = plan(function(t) t.items.run.remind.alert = { flash = 1 } end) }
eq(seq, "", "a flash without blinks"); eq(D.inverted, 1, "exactly one flash")
seq, D = lights{ light = 5, light_sticks = true, plan = plan(function(t) t.items.run.remind.alert = { blink = 1 } end) }
eq(D.light, 5, "the way back gets lost: tried again"); eq(seq, "24 5 5", "once")
-- a timer ending with the reminder keeps the reminder's blinks
D = run{ name = "both, light", light = 5, start = at("17:40"), hours = 0.4, at = { { at("17:40:01"), function(d) d.ctl:action("timer_start", 10) end } } }
eq(table.concat(D.lights, " "), "19 5 19 5", "a timer ending with a reminder: its blinks stay"); eq(D.flashes, 1, "and one flash")
-- other devices: no blinks (there a crash couldn't be undone, and a blink can lose the user's level)
seq, D = lights{ light = 5, not_kindle = true }; eq(seq, "", "not a Kindle: the light is left alone"); eq(D.flashes, 1, "it still flashes")
-- KOReader crashed while it was bright, and read that as the user's level when it started again
D = run{ name = "after a crash", idle = true, light = 24, left = { blink = 5, level = 7 }, start = at("12:00"), hours = 0.01 }
eq(D.powerd.fl_intensity, 7, "after a crash: KOReader knows the user's level again")
D = run{ name = "no light", start = at("17:49:20"), hours = 0.1 }; eq(D.flashes, 1, "no front light: flashes only")
D = Sim.run{ start = at("17:49:20"), hours = 0.1, plan = plan(), light = 5, at = { { at("17:49:40"), function(d) d.screen.refresh = function() if d.light > 5 then error("boom") end end end } } }
eq(D.light, 5, "an error while it is bright: still goes back"); eq(D.active, false, "and the clock stops cleanly")
-- each flash shows: the reminder is on screen before the first one
D = run{ name = "flashes", start = at("17:49:20"), hours = 0.1 }
for i, f in ipairs(D.frames) do if f.view and f.view.reminder then eq(f.inverted or false, false, "drawn before it flashes"); break end end

-- at night
D = run{ name = "night", start = at("05:00:20"), hours = 1, 
    plan = plan(function(t) t.items.train = { at = "05:45", text = "Train", remind = { before = 20, text = "Train in {min} min" } } end) }
eq(hm(first(D).t), "05:25", "night: on time"); eq(shown(D, at("05:31:30")), "Train in 14 min", "night: counts every minute")
eq(hm(gone(D, first(D).t).t), "05:45", "night: gone on time")

-- a broken plan file while running, then a restart
store = {}
D = run{ name = "broken", store = store, start = at("11:55"), hours = 0.5, at = { { at("12:00:10"), function(d) d.put("{ v = 1, items = {") end } } }
eq(shown(D, at("12:00:05")), "Lunch", "before"); eq(shown(D, at("12:01:30")), "New list has a mistake", "says so")
eq(shown(D, at("12:10:30")), "New list has a mistake", "for 10 minutes"); eq(shown(D, at("12:12:30")), "Lunch", "then the old plan's line")
D = run{ name = "broken, restart", store = store, files = D.files, plan = false, start = at("12:40:10"), hours = 0.1 }
eq(shown(D, at("12:42:30")), "Lunch", "restart: the last good plan, and no second notice")
D = run{ name = "broken first plan", start = at("12:00:10"), hours = 0.4, plan = "{ v = 1, items = {" }
eq(shown(D, at("12:05:30")), "New list has a mistake", "a broken first plan says so too"); eq(shown(D, at("12:12:30")), "plain", "then the plain face")

-- a fixed plan takes over by itself
D = run{ name = "fixed", start = at("11:55"), hours = 0.3, at = { { at("12:00:10"), function(d) d.put(plan(function(t) t.items.call = { at = "12:30", text = "Call" } end)) end } } }
eq(shown(D, at("12:01:30")), "Call", "a new plan shows within a minute")

-- a bug in My day never stops the clock
for _, fn in ipairs({ "view", "next_change", "state" }) do
    D = Sim.run{ start = at("12:00"), hours = 1, plan = plan(),
        before = function(m) require("deskclock_day")[fn] = function() error("boom") end end }
    eq(D.active, true, fn .. " breaks: the clock still runs"); eq(#D.frames > 55, true, fn .. " breaks: every minute")
    eq(shown(D, at("12:30:30")), "plain", fn .. " breaks: the plain face"); eq(#D.errors, 1, fn .. " breaks: logged once")
end

-- the same for a bug while drawing: the real paintTo, with drawing that breaks
for _, on in ipairs({ true, false }) do
    local painted
    D = Sim.run{ start = at("12:00"), hours = 1, plan = plan(), at = { { at("12:10:30"), function(d)
        d.screen.paintUnsafe = function(s)
            if not on or s.controller:dayView(os.time()) then error("boom") end
            painted = true
        end
        d.screen:paintTo({ paintRect = function() end }, 0, 0)
    end } } }
    eq(D.active, on, on and "drawing My day breaks: the clock still runs" or "drawing the clock itself breaks: it stops, as before")
    eq(painted, on or nil, "draws the plain face instead"); eq(#D.errors, on and 2 or 3, "logged once for each thing left out, and for stopping")
    if on then eq(shown(D, at("12:30:30")), "plain", "and stays plain") end
end

-- without a plan
D = run{ name = "off", start = at("17:00:20"), hours = 3, plan = false }
local plain, on_time = true, true
for _, f in ipairs(D.frames) do plain = plain and f.view == nil end
for i = 4, #D.wakes do on_time = on_time and D.wakes[i] % 60 == 1 end
eq(plain, true, "off: never anything"); eq(D.flashes, 0, "off: no flash"); eq(on_time, true, "off: wakes once a minute"); eq(#D.wakes > 170, true, "off: " .. #D.wakes .. " wakes")
local off_wakes = #D.wakes
D = run{ name = "on", start = at("17:00:20"), hours = 3 }
on_time = true; for i = 4, #D.wakes do on_time = on_time and D.wakes[i] % 60 == 1 end
eq(on_time, true, "on: wakes with the minute"); eq(#D.wakes, off_wakes, "on: no extra wake-ups"); eq(D.switched, nil, "on: Wi-Fi is left alone")
D = run{ name = "no plan", start = at("17:00:20"), hours = 0.5, plan = false }
eq(shown(D, at("17:20:30")), "plain", "no plan file: the plain face")

-- the menu
local function item(D, text, list)
    for _, it in ipairs(list or D.menu()) do
        local t = it.text or it.text_func and it.text_func()
        if t and t:find(text, 1, true) then return it, t end
    end
    for _, it in ipairs(list or D.menu()) do
        if it.sub_item_table then local found, t = item(D, text, it.sub_item_table); if found then return found, t end end
    end
end
local function label(D, text) local _, t = item(D, text); return t end
D = run{ name = "menu", start = at("12:00:10"), hours = 0.1 }
eq(label(D, "TRMNL:"), "TRMNL: not connected", "menu: a good list, from a file")
D.wall = D.wall + 60; D.put(plan(function(t) t.items.lunch.at = "25:00" end))
eq(label(D, "TRMNL:"), "TRMNL: your list has a mistake", "menu: a broken list")
item(D, "Sync with TRMNL").callback(); eq(D.message:find("lunch", 1, true) ~= nil, true, "menu: says what's wrong: " .. D.message)
eq(D.message:find(D.dir .. "/deskclock-plan.json", 1, true) ~= nil, true, "menu: and in which file")
eq(label(D, "Quiet at night"), "Quiet at night: 0:00 to 7:00", "menu: quiet hours")
local quiet = item(D, "Quiet at night").sub_item_table
quiet[1].callback(); D.spin.callback({ value = 22 }); quiet[2].callback(); D.spin.callback({ value = 6 })
eq(label(D, "Quiet at night"), "Quiet at night: 22:00 to 6:00", "menu: quiet hours changed")
quiet[2].callback(); D.spin.callback({ value = 22 }); eq(label(D, "Quiet at night"), "Quiet at night: off", "menu: the same hour twice is off")
-- looking at a broken plan in the menu doesn't use up the clock's notice
D = run{ name = "menu first", start = at("12:00:10"), hours = 0.1, at = {
    { at("12:02:20"), function(d) d.put("{"); label(d, "TRMNL:") end } } }
eq(shown(D, at("12:04:30")), "New list has a mistake", "menu: the clock still says so")

-- the plan sets how the clock looks
do
    local function looked(D, t) local last; for _, f in ipairs(D.frames) do if f.t <= t then last = f end end; return last end
    local function face(D, hms, date) return looked(D, at(hms, date)).face end
    local function look(t) t.look = { face = "serif", clock = "left" }; t.looks = { { from = "20:45", to = "20:50", face = "calligraphy", clock = "full" } } end
    local function d(o) o.settings = o.settings or { face = "bold" }; o.plan = o.plan or plan(look); return run(o) end
    local D = d{ name = "look", start = at("20:40:20"), hours = 0.25 }
    eq(D.frames[1].face, "serif", "look: in the first picture"); eq(face(D, "20:44:30"), "serif", "look: before"); eq(face(D, "20:45:30"), "callig", "look: the window's face"); eq(face(D, "20:50:30"), "serif", "look: and back")
    eq(looked(D, at("20:45:30")).mode, "full", "look: a change is one full refresh"); eq(looked(D, at("20:46:30")).mode, "ui", "look: then the usual ones")
    eq(D.store.deskclock.face, "bold", "look: the face picked on the device is kept")
    eq(looked(D, at("20:44:30")).view.look.clock, "left", "look: the place")
    D = d{ name = "no face named", start = at("20:40:20"), hours = 0.1, plan = plan(function(t) t.look = { clock = "left" } end) }; eq(face(D, "20:41:30"), "bold", "look: no face named, yours stays")
    D = d{ name = "new look", start = at("12:00:10"), hours = 0.1, at = { { at("12:02:20"), function(x) x.put(plan(function(t) t.look = { face = "words" } end)) end } } }
    eq(face(D, "12:03:30"), "words", "look: a new plan changes it"); eq(looked(D, at("12:03:30")).mode, "full", "look: with a full refresh")

    -- a face picked by hand stays until the plan asks for another one
    local function step(hms) return { at(hms), function(x) x.ctl:stepFace(1) end } end
    D = d{ name = "by hand", start = at("20:40:20"), hours = 0.25, at = { { at("20:42:18"), "press" }, step("20:42:20") } }
    eq(face(D, "20:42:50"), "bold", "by hand: the next one after the face on screen"); eq(D.store.deskclock.face, "bold", "by hand: saved")
    eq(face(D, "20:44:30"), "bold", "by hand: it stays"); eq(face(D, "20:45:30"), "callig", "by hand: until the plan names another"); eq(face(D, "20:50:30"), "serif", "by hand: then the plan counts again")
    D = d{ name = "by hand, twice", start = at("20:40:20"), hours = 0.06, at = { { at("20:42:18"), "press" }, step("20:42:20"), step("20:42:24") } }; eq(face(D, "20:43:30"), "hand", "by hand: stepping goes on from there")
    D = run{ name = "by hand, restart", plan = plan(look), start = at("20:43:20"), hours = 0.1, store = D.store }; eq(D.frames[1].face, "hand", "by hand: also after a restart"); eq(face(D, "20:45:30"), "callig", "by hand: and then the plan")
    D = d{ name = "by hand, no face in the plan", start = at("20:40:20"), hours = 0.2, plan = plan(function(t) t.looks = { { from = "20:45", to = "20:50", face = "words" } } end), at = { { at("20:42:18"), "press" }, step("20:42:20") } }
    eq(face(D, "20:43:30"), "hand", "by hand: without a plan face"); eq(face(D, "20:45:30"), "words", "by hand: a window still changes it"); eq(face(D, "20:50:30"), "hand", "by hand: and yours comes back")
    -- picked in the menu while the clock is closed
    local function pick(D) local look; for _, it in ipairs(D.menu()) do if it.text_func and it.text_func():find("^Look") then look = it.sub_item_table end end
        for _, it in ipairs(look) do local t = it.text_func and it.text_func(); if t and t:find("Clock face", 1, true) then
        for _, f in ipairs(it.sub_item_table_func()[1].sub_item_table) do if f.text:find("Handwritten ", 1, true) then f.callback(); return end end end end end
    D = run{ name = "menu pick", plan = plan(look), start = at("12:00:10"), hours = 0.05, settings = { face = "bold" } }; eq(face(D, "12:01:30"), "serif", "menu: the plan's at first"); pick(D); eq(D.store.deskclock.face, "hand", "menu: picked")
    D = run{ name = "menu pick, later", plan = plan(look), start = at("20:40:10"), hours = 0.12, store = D.store }; eq(D.frames[1].face, "hand", "menu: the pick shows"); eq(face(D, "20:45:30"), "callig", "menu: until the plan names another")
    D = run{ name = "menu pick, no list yet", plan = false, start = at("12:00:10"), hours = 0.05, settings = { face = "bold" } }; pick(D)
    D = run{ name = "then a list", plan = plan(look), start = at("13:00:10"), hours = 0.05, store = D.store }; eq(D.frames[1].face, "serif", "a pick from before there was a list doesn't stop it")
    D = run{ name = "picked on the clock, no list yet", plan = false, start = at("12:00:10"), hours = 0.05, settings = { face = "bold" }, at = { { at("12:01:30"), function(x) x.ctl:stepFace(1) end } } }
    D = run{ name = "then a list, too", plan = plan(look), start = at("13:00:10"), hours = 0.05, store = D.store }; eq(D.frames[1].face, "serif", "nor one picked on the clock itself")

    -- a face that isn't there, and a broken look
    D = d{ name = "face not loaded", start = at("20:40:20"), hours = 0.1, before = function(m) m.deskclock_screen.FACE_BY_ID.serif = nil end }; eq(face(D, "20:41:30"), "bold", "a face that didn't load: yours")

    -- a mistake in the code for the look costs the look, not the reminders
    for _, name in ipairs{ "look", "look_changes" } do
        D = Sim.run{ start = at("17:40:20"), hours = 0.3, settings = { face = "bold" }, plan = plan(look), before = function(m) m.deskclock_plan[name] = function() error("oops") end end }
        eq(shown(D, at("17:52:30")), "Pack up. Run in 18 min", name .. " broken: reminders go on"); eq(D.active, true, name .. " broken: the clock too")
        eq(face(D, "17:45:30"), "bold", name .. " broken: your face"); eq(#D.errors, 1, name .. " broken: said once")
    end
    -- the same for drawing it
    do
        local n = 0
        local D = run{ name = "before drawing fails", start = at("12:00:10"), hours = 0.02, plan = plan(look) }
        local ctl, s = D.ctl, D.screen
        s.paintUnsafe = function() n = n + 1; if ctl:dayView(at("12:01")).look then error("oops") end end
        local real, noon = os.time, at("12:01"); os.time = function(t) if t then return real(t) end return noon end
        s:paintTo({ paintRect = function() end }, 0, 0); os.time = real
        eq(n, 2, "drawing the look failed: once more without it"); eq(ctl.day_broken, false, "drawing the look failed: My day stays on")
    end
    -- at night
    D = d{ name = "night look", start = at("01:55:10"), hours = 0.8, settings = { face = "bold" }, plan = plan(function(t) t.looks = { { from = "02:07", to = "02:33", face = "words" } } end) }
    eq(face(D, "02:06:30"), "bold", "night look: before"); eq(face(D, "02:07:30"), "words", "night look: changes on time"); eq(face(D, "02:33:30"), "bold", "night look: and back")
    -- opening the clock draws it once in full
    D = d{ name = "opening", start = at("12:00:10"), hours = 0.05 }; eq(D.frames[1].mode == "full", false, "opening: shown"); eq(D.frames[2].mode, "ui", "opening: no second full refresh")

    -- every face can be named, under its menu name
    local CS, P = package.loaded.deskclock_screen, package.loaded.deskclock_plan
    local n = 0; for _ in pairs(P.FACES) do n = n + 1 end
    eq(n, #CS.FACES, "as many names as faces")
    for _, f in ipairs(CS.FACES) do eq(P.FACES[f.name:lower():gsub(" ", "-")], f.id, "the name of " .. f.name) end
end

Sim.clean()
print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
