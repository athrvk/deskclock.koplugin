-- The real deskclock_sleeper.lua and its crash watchdog, run through a real
-- shell against stand-ins for lipc-get-prop / lipc-set-prop. The stand-in copies
-- what a Kindle did on 2026-12-12: while com.lab126.cmd wirelessEnable is 1,
-- wifid's switch goes back to 1 about 0.3 s after it is set to 0.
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
( sleep 0.3; [ "$(cat $D/com.lab126.cmd.wirelessEnable 2>/dev/null)" = 1 ] && echo 1 > $D/com.lab126.wifid.enable ) >/dev/null 2>&1 &
]]):format(dir))
os.execute("chmod +x " .. dir .. "/lipc-*")
ffi.C.setenv("PATH", dir .. ":" .. os.getenv("PATH"), 1)
package.loaded["logger"] = { info = function() end, warn = function() end, dbg = function() end, err = print }

local S = require("deskclock_sleeper")
S.STATE_FILE, S.PAUSED_FILE, S.WAKEALARM = dir .. "/state", dir .. "/paused", dir .. "/alarm"
S.WATCHDOG, S.WATCHDOG_PID = dir .. "/watchdog.sh", dir .. "/watchdog.pid"
local WIFID, CMD = "com.lab126.wifid.enable", "com.lab126.cmd.wirelessEnable"
local function set(wifid, cmd) put(WIFID, wifid .. "\n"); put(CMD, cmd .. "\n"); os.remove(dir .. "/calls") end
local function settle() os.execute("sleep 0.6") end   -- let the stand-in's delayed switch-on happen
local function both() settle(); return (get(WIFID) or "?") .. (get(CMD) or "?") end

set(1, 1); eq(S.wifi_enabled(), 1, "on: reads as on")
-- wifid's switch alone (v1.6.1) doesn't hold: proves the stand-in behaves like the Kindle
os.execute("lipc-set-prop com.lab126.wifid enable 0"); eq(both(), "11", "stand-in: one switch comes back on")
S.set_wifi(false); eq(both(), "00", "off: stays off")
eq(S.wifi_enabled(), 0, "off: reads as off")
S.set_wifi(true); eq(both(), "11", "on again: both switches")
-- flight mode set by the user: must read as off, so the clock never "restores" it to on
set(1, 0); eq(S.wifi_enabled(), 0, "flight mode reads as off")
-- lipc gives no answer
os.remove(dir .. "/" .. WIFID); put(CMD, "1\n"); eq(S.wifi_enabled(), nil, "wifid silent: unknown")
put(WIFID, "1\n"); os.remove(dir .. "/" .. CMD); eq(S.wifi_enabled(), 1, "second switch unreadable: trust wifid")

-- KOReader died with the clock running: next start
set(0, 0); S.save_state{ wifi = 1, pss = 0 }; S.restore_leftovers()
eq(both(), "11", "next start: both switches back on"); eq(S.load_state(), nil, "next start: state cleared")
set(0, 0); S.save_state{ wifi = 0, pss = 0 }; S.restore_leftovers()
eq(both(), "00", "next start: Wi-Fi the user had off stays off")

-- KOReader died: the real watchdog script, waiting for a process that ends
local function watchdog(wifi, blink)
    set(0, 0); S.save_state{ wifi = wifi, pss = 0, blink = blink }
    local q = io.popen("sleep 1 >/dev/null 2>&1 & echo $!"); local pid = tonumber(q:read("*l")); q:close()
    eq(S.start_watchdog(pid), true, "watchdog started")
    for _ = 1, 15 do if not get("state") then break end os.execute("sleep 1") end
    eq(get("state"), nil, "watchdog: state cleared")
end
watchdog(1); eq(both(), "11", "watchdog: both switches back on")
watchdog(0); eq(both(), "00", "watchdog: Wi-Fi the user had off stays off")

-- KOReader died in the middle of an alert's blink: the light goes back, to 0 too
local LIGHT = "com.lab126.powerd.flIntensity"
for _, was in ipairs({ 7, 0 }) do
    put(LIGHT, "24\n"); S.save_state{ wifi = 0, blink = was }; S.restore_leftovers()
    eq(get(LIGHT), tostring(was), "next start: light back to " .. was)
    put(LIGHT, "24\n"); watchdog(0, was); eq(get(LIGHT), tostring(was), "watchdog: light back to " .. was)
end
S.save_state{ blink = 0, level = 12 }; eq(S.load_state().level, 12, "KOReader's own level is kept too")
put(LIGHT, "9\n"); S.save_state{ wifi = 0 }; S.restore_leftovers(); eq(get(LIGHT), "9", "no blink going on: the light is left alone")

os.execute("rm -rf " .. dir)
print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
