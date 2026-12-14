-- The real deskclock_sleeper.lua and its crash watchdog, run through a real
-- shell against stand-ins for lipc-get-prop / lipc-set-prop. The clock never
-- switches Wi-Fi off; tested here is reading the two switches, and putting Wi-Fi
-- back on for a Kindle that an earlier version left without it.
-- Run: cd tests && luajit test_wifi_switch.lua   (Linux)
package.path = "./?.lua;../?.lua;" .. package.path
local ffi = require("ffi")
ffi.cdef[[int setenv(const char *, const char *, int); int getpid(void);]]
local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else fail = fail + 1; print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b))) end
end
local p = io.popen("mktemp -d"); local dir = p:read("*l"); p:close()
local function put(name, s) local f = assert(io.open(dir .. "/" .. name, "w")); f:write(s); f:close() end
local function get(name) local f = io.open(dir .. "/" .. name); local s = f and f:read("*l"); if f then f:close() end return s end
put("lipc-get-prop", '#!/bin/sh\n[ "$1" = -s ] && shift\ncat "' .. dir .. '/$1.$2" 2>/dev/null\n')
put("lipc-set-prop", ([[#!/bin/sh
D=%s
echo "$1.$2=$3" >> $D/calls
echo "$3" > "$D/$1.$2"
]]):format(dir))
os.execute("chmod +x " .. dir .. "/lipc-*")
ffi.C.setenv("PATH", dir .. ":" .. os.getenv("PATH"), 1)
package.loaded["logger"] = { info = function() end, warn = function() end, dbg = function() end, err = print }

local S = require("deskclock_sleeper")
S.STATE_FILE, S.PAUSED_FILE, S.WAKEALARM = dir .. "/state", dir .. "/paused", dir .. "/alarm"
S.WATCHDOG, S.WATCHDOG_PID = dir .. "/watchdog.sh", dir .. "/watchdog.pid"
local WIFID, CMD = "com.lab126.wifid.enable", "com.lab126.cmd.wirelessEnable"
local function set(wifid, cmd) put(WIFID, wifid .. "\n"); put(CMD, cmd .. "\n"); os.remove(dir .. "/calls") end
local function both() return (get(WIFID) or "?") .. (get(CMD) or "?") end

set(1, 1); eq(S.wifi_enabled(), 1, "on: reads as on")
set(0, 1); eq(S.wifi_enabled(), 0, "off: reads as off")
-- flight mode set by the user: must read as off, so the clock never goes online then
set(1, 0); eq(S.wifi_enabled(), 0, "flight mode reads as off")
-- lipc gives no answer
os.remove(dir .. "/" .. WIFID); put(CMD, "1\n"); eq(S.wifi_enabled(), nil, "wifid silent: unknown")
put(WIFID, "1\n"); os.remove(dir .. "/" .. CMD); eq(S.wifi_enabled(), 1, "second switch unreadable: trust wifid")

-- Versions up to 1.8.0 switched wifid's switch off while the clock ran, builds
-- after it airplane mode (cmd's wirelessEnable) as well. One that never put it
-- back (crash, power loss) left this file, and the next start must undo it.
for _, c in ipairs({ { "after 1.8.0", 0, 1 }, { "after airplane mode", 0, 0 } }) do
    set(c[2], c[3]); put("state", "wifi=1\npss=0\n"); S.restore_leftovers()
    eq(both(), "11", c[1] .. ": both switches on"); eq(S.load_state(), nil, c[1] .. ": state cleared")
    eq((get("calls") or ""):match("^[^=]+"), CMD, c[1] .. ": airplane mode off first, as KOReader does it")
end
set(0, 0); put("state", "wifi=0\npss=0\n"); S.restore_leftovers()
eq(both(), "00", "next start: Wi-Fi the user had off stays off")
set(0, 0); put("state", "pss=0\n"); S.restore_leftovers()
eq(both(), "00", "next start: nothing about Wi-Fi in the file, nothing done to it")

-- KOReader died: the real watchdog script, waiting for a process that ends
local function watchdog(blink)
    set(0, 0); S.save_state{ pss = 0, blink = blink }
    local q = io.popen("sleep 1 >/dev/null 2>&1 & echo $!"); local pid = tonumber(q:read("*l")); q:close()
    eq(S.start_watchdog(pid), true, "watchdog started")
    for _ = 1, 15 do if not get("state") then break end os.execute("sleep 1") end
    eq(get("state"), nil, "watchdog: state cleared")
end
watchdog(); eq(both(), "00", "watchdog: Wi-Fi is left alone")

-- KOReader died in the middle of an alert's blink: the light goes back, to 0 too
local LIGHT = "com.lab126.powerd.flIntensity"
for _, was in ipairs({ 7, 0 }) do
    put(LIGHT, "24\n"); S.save_state{ blink = was }; S.restore_leftovers()
    eq(get(LIGHT), tostring(was), "next start: light back to " .. was)
    put(LIGHT, "24\n"); watchdog(was); eq(get(LIGHT), tostring(was), "watchdog: light back to " .. was)
end
S.save_state{ blink = 0, level = 12 }; eq(S.load_state().level, 12, "KOReader's own level is kept too")
put(LIGHT, "9\n"); S.save_state{ pss = 0 }; S.restore_leftovers(); eq(get(LIGHT), "9", "no blink going on: the light is left alone")


-- The Kindle gets it back as soon as the updated plugin loads, without the clock.
local Sim = require("sim")
set(0, 0); put("state", "wifi=1\npss=0\n")
local D = Sim.run{ start = os.time(), hours = 0, idle = true, before = function(m) m.deskclock_sleeper.restore_leftovers = S.restore_leftovers end }
eq(#D.errors, 0, "plugin loads: no errors " .. tostring(D.errors[1])); eq(both(), "11", "plugin loads: Wi-Fi back on"); eq(D.ctl, nil, "plugin loads: before any clock")
Sim.clean()

os.execute("rm -rf " .. dir)
print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
