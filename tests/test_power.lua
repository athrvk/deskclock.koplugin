-- "Use as lock screen" on the power button: the clock takes the screensaver's place.
-- Run: cd tests && TZ=UTC luajit test_power.lua
package.path = "./?.lua;../?.lua;" .. package.path
local Sim = require("sim")
local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else fail = fail + 1; print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b))) end
end
local START = os.time{ year = 2026, month = 12, day = 14, hour = 12 }
local seen

-- o.on: the setting; o.source: powerd's source (2 = power button, 4 = hall sensor); o.keepalive
local function press(o)
    seen = {}
    local D = Sim.run{ name = "power", idle = true, suspend_after = 1200, start = START, hours = o.hours or 0.25, power_hook = true,
        settings = { idle_clock = o.on },
        before = function(m, D) D.store.deskclock.idle_clock = o.on; if o.keepalive then m.pluginshare.keepalive = true end; D.dev = m.device end,
        at = { { START + 60, function(d)
            d.dev:intoScreenSaver(o.source or 2)
            seen.active, seen.screensaver, seen.sleeps = d.ctl and d.ctl.active or false, d.screensaver or 0, d.before_suspend or 0
            seen.shown, seen.idle = #d.frames, d.ctl and d.ctl.idle_started
        end }, { START + 600, function(d) seen.later = d.ctl and d.ctl.active or false; seen.later_frames = #d.frames end },
        { START + 610, "press" } } }
    seen.D, seen.err, seen.final = D, #D.errors, D.ctl and D.ctl.active or false
    return D
end

press{ on = true }
eq(seen.active, true, "power button: the clock shows"); eq(seen.screensaver, 0, "power button: no screensaver")
eq(seen.sleeps, 0, "power button: no Suspend event, the clock keeps running"); eq(seen.later, true, "power button: still running 10 min later"); eq(seen.later_frames - seen.shown >= 8, true, "power button: it kept ticking: " .. tostring(seen.later_frames - seen.shown) .. " frames"); eq(seen.final, false, "power button: a second press closes it"); eq(seen.idle, true, "power button: it closes on wake")
eq(seen.err, 0, "power button: no errors"); eq(seen.shown >= 1, true, "power button: the clock was drawn before sleep")
press{ on = false }
eq(seen.active, false, "off: no clock"); eq(seen.screensaver, 1, "off: KOReader's screensaver")
press{ on = true, source = 4 }
eq(seen.active, false, "hall sensor: no clock"); eq(seen.screensaver, 1, "hall sensor: the screensaver")
press{ on = true, keepalive = true }
eq(seen.active, false, "keep-alive: no clock"); eq(seen.screensaver, 1, "keep-alive: the screensaver")

print(("%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
