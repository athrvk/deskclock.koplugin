--[[
My day: what the Kindle tells the server about itself.

With each picture request it sends what TRMNL's own KOReader plugin sends:
battery, charging, Wi-Fi signal. Only if the account file says "log": true, a
check also ends with one line for the server's device log (POST /api/log).

Pure: files are read through `read(path)` -> text | nil.

    Status.read(read, batt)           -> { pct, charging, volts, rssi }; unknown ones are nil
    Status.headers(readings)          -> request headers
    Status.screen_stuck(read, wait)   -> true | false | nil (no such chip); wait() = a second
    Status.entry(readings, result, unsent, now) -> one log entry; result as in deskclock_online
    Status.remember(unsent, result, now) -> failures the server hasn't heard of, kept in
        the settings: { n, why, at } | nil
]]

local M = {}

M.VERSION = "1.13.2"   -- as in _meta.lua
local MAX_WHY = 80    -- bytes of a reason in the log line

-- The version to tell a server, or nil. Some refuse the whole request unless it is
-- three numbers, so anything else is left out.
function M.firmware(v)
    return type(v) == "string" and v:match("^%d+%.%d+%.%d+$") or nil
end

function M.read(read, batt)
    local function num(path) return tonumber((read(path) or ""):match("^%s*(%-?%d+)%s*$")) end
    local status, volts = (read(batt .. "/status") or ""):match("%S.*%S"), num(batt .. "/voltage_now")
    local charging
    if status then charging = status == "Charging" or status == "Full" end
    -- After the interface's name: status, quality, level, noise. Some drivers give dBm as an unsigned byte.
    local rssi = tonumber((read("/proc/net/wireless") or ""):match("%w+:%s+%x+%s+%-?[%d.]+%s+(%-?%d+)"))
    if rssi and rssi >= 64 then rssi = rssi - 256 end
    return {
        pct = num(batt .. "/capacity"), charging = charging,
        volts = volts and math.floor(volts / 1e4 + 0.5) / 100 or nil,
        rssi = rssi and rssi < 0 and rssi or nil,
    }
end

function M.headers(r)
    local h = {}
    if r.pct then h["percent-charged"] = tostring(r.pct) end
    if r.charging ~= nil then h["battery-charging"] = r.charging and "1" or "0" end   -- some servers refuse anything but a number
    if r.rssi then h["rssi"] = tostring(r.rssi) end
    return h
end

-- The Kindle's e-ink power chip interrupts once when it goes on and once when it
-- goes off. A bug in Amazon's driver can leave it on until a restart (70 mA, also
-- asleep): then the count stays odd. While the screen draws it is odd, too, but
-- not for long.
function M.screen_stuck(read, wait)
    local function count()
        local cpus = (read("/proc/interrupts") or ""):match("%d+:([%s%d]+)[^\n]*fiti%-eint")
        local n
        for d in (cpus or ""):gmatch("%d+") do n = (n or 0) + tonumber(d) end
        return n
    end
    local first = count()
    if not first then return nil end
    if first % 2 == 0 then return false end
    for _ = 1, 3 do
        wait()
        if count() ~= first then return false end
    end
    return true
end

-- A reason for a log line; also takes what a damaged settings file holds.
local function short(why, otherwise)
    if type(why) ~= "string" or why == "" then return otherwise end
    return #why > MAX_WHY and why:sub(1, MAX_WHY):gsub("[\128-\255]*$", "") .. "..." or why
end

function M.entry(r, result, unsent, now)
    local line, info = {}, {}
    if not result.pictures_only then line[1] = result.ok and "plan ok" or "plan: " .. short(result.why, "failed") end
    if result.picture ~= nil then line[#line + 1] = result.picture and "picture ok" or "picture: " .. short(result.picture_why, "failed") end
    if r.pct then
        line[#line + 1] = ("battery %d%%%s"):format(r.pct, r.charging and " charging" or "")
        info.battery_percent = r.pct
    end
    if r.charging ~= nil then info.charging = r.charging and "yes" or "no" end
    if result.connect_s then
        info.wifi_seconds = math.floor(result.connect_s)
        line[#line + 1] = ("Wi-Fi took %d s"):format(info.wifi_seconds)
    end
    if r.screen_stuck ~= nil then info.screen_power = r.screen_stuck and "stuck on" or "ok" end
    if r.screen_stuck then line[#line + 1] = "screen power stuck on" end
    local n = type(unsent) == "table" and tonumber(unsent.n)
    if n then
        info.failed_before, info.last_error = n, short(unsent.why, "unknown")
        local at = tonumber(unsent.at)
        line[#line + 1] = ("%d failed before: %s%s"):format(n, info.last_error, at and os.date(" (%d %b %H:%M)", at) or "")
    end
    return {
        creation_timestamp = now, message = table.concat(line, ", "),
        battery_voltage = r.volts, wifi_signal = r.rssi, wifi_status = "connected", firmware_version = M.VERSION,
        additional_info = next(info) and info or nil,
    }
end

function M.remember(unsent, result, now)
    if result.status then return nil end
    if type(unsent) ~= "table" or not tonumber(unsent.n) then unsent = nil end
    local why = result.picture_why or not result.ok and (result.why or "failed") or nil
    if not why or result.interrupted then return unsent end
    return { n = (unsent and tonumber(unsent.n) or 0) + 1, why = short(why), at = now }
end

return M
