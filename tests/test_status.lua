-- My day: what the Kindle tells the server about itself (deskclock_status.lua).
-- Run: cd tests && TZ=UTC luajit test_status.lua
package.path = "./?.lua;../?.lua;" .. package.path
local Status = require("deskclock_status")

local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else
        fail = fail + 1
        print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b)))
    end
end

package.loaded.gettext = function(s) return s end
eq(Status.VERSION, dofile("../_meta.lua").version, "the version is the plugin's")
-- A server can refuse the whole request for a version that isn't three numbers: then none is sent.
for v, want in pairs({ ["1.13.2"] = "1.13.2", ["10.0.12"] = "10.0.12", ["1.13"] = false, ["1.13.2-beta"] = false, ["v1.13.2"] = false, ["1.13.2 "] = false, [""] = false }) do
    eq(Status.firmware(v) or false, want, "version to send: [" .. v .. "]")
end
eq(Status.firmware(nil), nil, "version to send: none"); eq(Status.firmware(Status.VERSION), Status.VERSION, "version to send: the plugin's own is fit to send")

-- ---- readings
local function files(t) return function(path) return t[path] end end
local WIRELESS = "Inter-| sta-|   Quality        |   Discarded packets\n face | tus | link level noise |  nwid  crypt\n wlan0: 0000   70.  %s.  -256.        0      0\n"
local function rssi(level) return Status.read(files{ ["/proc/net/wireless"] = WIRELESS:format(level) }, "/b").rssi end
local r = Status.read(files{ ["/b/capacity"] = "19\n", ["/b/status"] = "Discharging\n", ["/b/voltage_now"] = "3716000\n", ["/proc/net/wireless"] = WIRELESS:format("-56") }, "/b")
eq(r.pct, 19, "battery"); eq(r.charging, false, "not charging"); eq(r.volts, 3.72, "volts"); eq(r.rssi, -56, "signal")
eq(Status.read(files{ ["/b/status"] = "Charging\n" }, "/b").charging, true, "charging"); eq(Status.read(files{ ["/b/status"] = "Full" }, "/b").charging, true, "full is on the charger, too")
eq(Status.read(files{ ["/b/status"] = "Not charging\n" }, "/b").charging, false, "\"Not charging\" is not charging")
eq(rssi("200"), -56, "signal as an unsigned byte"); eq(rssi("0"), nil, "0 is no signal reading"); eq(rssi("5"), nil, "bars are not dBm")
r = Status.read(files{}, "/b"); eq(next(r), nil, "nothing readable: nothing claimed")

-- ---- with the picture: what TRMNL's own KOReader plugin sends
local h = Status.headers{ pct = 19, charging = false, volts = 3.72, rssi = -56 }
eq(h["percent-charged"], "19", "header: battery"); eq(h["battery-charging"], "0", "header: not charging"); eq(h["rssi"], "-56", "header: signal")
eq(Status.headers{ charging = true }["battery-charging"], "1", "header: charging"); eq(next(Status.headers{}), nil, "no readings: no headers")

-- ---- the screen's power supply: an odd interrupt count that stays means it's stuck on
local function irq(...)
    local list, n, waits = { ... }, 0, 0
    local stuck = Status.screen_stuck(function(path)
        eq(path, "/proc/interrupts", "reads only the counters"); n = n + 1
        local v = list[math.min(n, #list)]
        return v and ("           CPU0       CPU1\n 37:  1  0  mt-eint  9 Level  other\n 38:  " .. v .. "   mt-eint  10 Level     fiti-eint\n") or "nothing\n"
    end, function() waits = waits + 1 end)
    return stuck, waits
end
local s, waits = irq("482 0"); eq(s, false, "even: fine"); eq(waits, 0, "even: no waiting")
eq(irq("461 0"), true, "odd, and it stays: stuck"); eq(irq("460 1"), true, "both processors count"); eq(irq("461 0", "462 0"), false, "odd for a moment: the screen was just drawing")
eq(irq("461 0", "463 0", "463 0", "463 0"), false, "odd, but changing: drawing"); eq(irq(false), nil, "no such chip: unknown")

-- ---- the log line
local T = os.time{ year = 2026, month = 12, day = 13, hour = 21, min = 28, sec = 18 }
local R = { pct = 19, charging = false, volts = 3.72, rssi = -56, screen_stuck = false }
local e = Status.entry(R, { ok = true, connect_s = 13.4 }, nil, T)
eq(e.message, "plan ok, battery 19%, Wi-Fi took 13 s", "the line"); eq(e.creation_timestamp, T, "when"); eq(e.battery_voltage, 3.72, "volts"); eq(e.wifi_signal, -56, "signal"); eq(e.wifi_status, "connected", "connected"); eq(e.firmware_version, Status.VERSION, "version")
eq(e.additional_info.battery_percent, 19, "info: battery"); eq(e.additional_info.charging, "no", "info: charging"); eq(e.additional_info.wifi_seconds, 13, "info: Wi-Fi"); eq(e.additional_info.screen_power, "ok", "info: screen")
eq(e.additional_info.failed_before, nil, "info: no failures")
e = Status.entry({ pct = 80, charging = true, screen_stuck = true }, { ok = false, why = "gym: at must be a time", picture = false, picture_why = "not a PNG" }, { n = 2, why = "no Wi-Fi connection", at = T - 900 }, T)
eq(e.message, "plan: gym: at must be a time, picture: not a PNG, battery 80% charging, screen power stuck on, 2 failed before: no Wi-Fi connection (13 Dec 21:13)", "everything wrong")
eq(e.additional_info.failed_before, 2, "info: failures"); eq(e.additional_info.last_error, "no Wi-Fi connection", "info: the last one"); eq(e.additional_info.screen_power, "stuck on", "info: stuck")
eq(Status.entry({}, { ok = true, picture = true }, nil, T).message, "plan ok, picture ok", "no readings")
e = Status.entry({}, { ok = false }, { n = "x", why = {}, at = false }, T); eq(type(e.message), "string", "damaged memory does no harm"); eq(e.additional_info, nil, "nothing to add: an empty table would become a list")
eq(#Status.entry({}, { ok = false, why = ("x"):rep(500) }, nil, T).message <= 220, true, "long reasons are cut")

-- set up for pictures alone: not a word about a plan
eq(Status.entry({ pct = 19 }, { ok = true, picture = true, pictures_only = true }, nil, T).message, "picture ok, battery 19%", "only pictures: ok"); eq(Status.entry({}, { ok = false, why = "not a PNG", picture = false, picture_why = "not a PNG", pictures_only = true }, nil, T).message, "picture: not a PNG", "only pictures: failed")
eq(Status.remember(nil, { ok = false, why = "x", picture = false, picture_why = "x", pictures_only = true }, T).why, "x", "only pictures: remembered")

-- ---- checks the server hasn't heard of
local m = Status.remember(nil, { ok = false, why = "no Wi-Fi connection" }, T); eq(m.n, 1, "a failure is kept"); eq(m.why, "no Wi-Fi connection", "with its reason"); eq(m.at, T, "and time")
m = Status.remember(m, { ok = false, why = "the server can't be reached" }, T + 300); eq(m.n, 2, "counted"); eq(m.why, "the server can't be reached", "the last reason"); eq(m.at, T + 300, "the last time")
eq(Status.remember(m, { ok = true }, T).n, 2, "a check that worked but wasn't reported: still kept"); eq(Status.remember(m, { ok = false, interrupted = true, why = "the Kindle went to sleep" }, T).n, 2, "cut short: not a failure")
eq(Status.remember(m, { ok = true, picture = false, picture_why = "not a PNG" }, T).why, "not a PNG", "a missing picture counts, too")
eq(Status.remember(m, { ok = false, why = "bad plan", status = true }, T), nil, "told the server: forgotten"); eq(Status.remember(nil, { ok = true }, T), nil, "nothing to remember")
eq(Status.remember({ n = "x" }, { ok = false, why = "y" }, T).n, 1, "damaged memory starts again")

print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
