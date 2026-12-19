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
    local D = Sim.run{ name = "power", idle = true, suspend_after = 1200, start = START, hours = 0.05, power_hook = true,
        settings = { idle_clock = o.on },
        before = function(m, D) D.store.deskclock.idle_clock = o.on; if o.keepalive then m.pluginshare.keepalive = true end; D.dev = m.device end,
        at = { { START + 60, function(d)
            d.dev:intoScreenSaver(o.source or 2)
            seen.active, seen.screensaver, seen.sleeps = d.ctl and d.ctl.active or false, d.screensaver or 0, d.before_suspend or 0
            seen.shown = #d.frames
        end }, { START + 90, function(d) seen.later = d.ctl and d.ctl.active or false; seen.err = #d.errors end } } }
    seen.D = D
    return D
end

press{ on = true }
eq(seen.active, true, "power button: the clock shows"); eq(seen.screensaver, 0, "power button: no screensaver")
eq(seen.sleeps, 1, "power button: the Kindle goes to sleep once"); eq(seen.D.ctl and seen.D.ctl.idle_started, true, "power button: it closes on wake")
eq(seen.err, 0, "power button: no errors"); eq(seen.shown >= 1, true, "power button: the clock was drawn before sleep")
press{ on = false }
eq(seen.active, false, "off: no clock"); eq(seen.screensaver, 1, "off: KOReader's screensaver")
press{ on = true, source = 4 }
eq(seen.active, false, "hall sensor: no clock"); eq(seen.screensaver, 1, "hall sensor: the screensaver")
press{ on = true, keepalive = true }
eq(seen.active, false, "keep-alive: no clock"); eq(seen.screensaver, 1, "keep-alive: the screensaver")

print(("%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
