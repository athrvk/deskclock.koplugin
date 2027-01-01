-- The lock screen's helpers in deskclock_sleeper: what woke it, the power key, the cover.
-- Run: cd tests && TZ=UTC luajit test_sleeper_lock.lua
package.path = "./?.lua;../?.lua;" .. package.path
package.loaded.logger = { info = function() end, dbg = function() end, warn = function() end, err = function() end }
local M = require("deskclock_sleeper")
local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else fail = fail + 1; print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b))) end
end

-- What woke it, from the interrupt counters (names from a PW5 SE)
local before = { ["196:gpio_keys"] = 5, ["199:bd71828-pwr-shortpush"] = 5, ["90:bd71828_irq"] = 10, ["58:hall_sensor"] = 3, ["77:pwrap"] = 1 }
local function after(t) local a = {}; for k, v in pairs(before) do a[k] = v + (t[k] or 0) end return a end
eq(M.wake_cause(before, after{ ["196:gpio_keys"] = 1, ["199:bd71828-pwr-shortpush"] = 1, ["90:bd71828_irq"] = 2 }), "power", "the power key")
eq(M.wake_cause(before, after{ ["90:bd71828_irq"] = 2 }), "other", "the charger (PMIC only)")
eq(M.wake_cause(before, after{ ["77:pwrap"] = 1 }), "other", "pwrap is not the power key")
eq(M.wake_cause(before, after{ ["58:hall_sensor"] = 1 }), "cover", "the cover")
eq(M.wake_cause(before, after{}), nil, "can't tell")
eq(M.wake_cause({}, {}), nil, "no counters")

-- The power key in a sysfs key bitmap: a 32-bit kernel (the PW5 SE) and a 64-bit one
eq(M.has_key("100000 0 0 0", 116, 32), true, "32-bit: KEY_POWER")
eq(M.has_key("100000 0 0 0", 116, 64), false, "32-bit bitmap read as 64-bit")
eq(M.has_key("10000000000000 0", 116, 64), true, "64-bit: KEY_POWER")
eq(M.has_key("10000000000000 0", 116, 32), false, "64-bit bitmap read as 32-bit")
eq(M.has_key("0", 116, 32), false, "no keys")
eq(M.has_key("", 116, 32), false, "empty")
eq(M.has_key("200000 0 0 0", 116, 32), false, "a neighbouring key only")
eq(M.has_key("4 0 0 0", 98, 32), true, "another key (98)")

-- The cover, from the folder of KOReader's hall_file
local p = io.popen("mktemp -d"); local dir = p:read("*l"); p:close()
local function put(name, v) local f = assert(io.open(dir .. "/" .. name, "w")); f:write(v .. "\n"); f:close() end
put("hall_enable", 1); put("hall_detect", 0); put("hall_hw_state", 0)
local open_state = M.cover_state(dir .. "/hall_enable")
eq(open_state, "0/0", "cover open")
put("hall_detect", 1); put("hall_hw_state", 1)
eq(M.cover_state(dir .. "/hall_enable") ~= open_state, true, "cover closed reads differently")
os.execute("rm -f '" .. dir .. "/hall_detect' '" .. dir .. "/hall_hw_state'")
eq(M.cover_state(dir .. "/hall_enable"), nil, "no hall files")

-- The battery gauge: the first power_supply folder that has a capacity file
local p2 = io.popen("mktemp -d"); local bdir = p2:read("*l"); p2:close()
local function mk(name) os.execute("mkdir -p '" .. bdir .. "/" .. name .. "'"); local f = assert(io.open(bdir .. "/" .. name .. "/capacity", "w")); f:write("75\n"); f:close() end
eq(M.battery_gauge(bdir):match("([^/]+)$"), "bd71827_bat", "gauge: PW5 default when no gauge exists")
mk("max77696-battery")
eq(M.battery_gauge(bdir):match("([^/]+)$"), "max77696-battery", "gauge: KT3 gauge found")
mk("bd71827_bat")
eq(M.battery_gauge(bdir):match("([^/]+)$"), "bd71827_bat", "gauge: the PW5 gauge wins when both exist")
os.execute("rm -f '" .. bdir .. "/bd71827_bat/capacity' '" .. bdir .. "/max77696-battery/capacity'")
mk("other-battery")
eq(M.battery_gauge(bdir):match("([^/]+)$"), "other-battery", "gauge: any power_supply with a capacity file")
os.execute("rm -rf '" .. bdir .. "'")
eq(M.cover_state(nil), nil, "no hall_file")
os.execute("rm -rf '" .. dir .. "'")

-- The rtc wakeup source: some Kindles (the KT3) boot with it disabled
local p3 = io.popen("mktemp -d"); local rdir = p3:read("*l"); p3:close()
local wpath = rdir .. "/wakeup"
local function wput(v) local f = assert(io.open(wpath, "w")); f:write(v .. "\n"); f:close() end
local function wget() local f = assert(io.open(wpath, "r")); local s = f:read("*a"); f:close(); return s end
M.RTC_WAKEUP = wpath
wput("disabled")
eq(M.ensure_rtc_wakeup(), true, "wakeup: disabled is enabled")
eq(wget(), "enabled", "wakeup: the file now says enabled")
os.execute("chmod 444 '" .. wpath .. "'")
eq(M.ensure_rtc_wakeup(), true, "wakeup: already enabled needs no write")
os.execute("chmod 644 '" .. wpath .. "'")
os.remove(wpath)
eq(M.ensure_rtc_wakeup(), nil, "wakeup: no file, nothing to do")
os.execute("rm -rf '" .. rdir .. "'")

print(("%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
