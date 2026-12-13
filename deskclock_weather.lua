--[[
Optional: the weather for the Field Watch face, from Open-Meteo.

Off by default ("Weather"). When on, the clock fetches an hourly forecast for
the next four days when it starts, while Wi-Fi is still connected, and then
reads the current hour from it with Wi-Fi off: it never turns Wi-Fi on for this.
The request sends the saved location, rounded to about 10 km, to
open-meteo.com. The forecast is kept in the clock's settings.
]]
local logger = require("logger")

local M = {}

M.URL = "https://api.open-meteo.com/v1/forecast?latitude=%.1f&longitude=%.1f"
    .. "&hourly=temperature_2m,weather_code&timeformat=unixtime&forecast_days=4"
M.MAX_AGE = 3 * 3600          -- fetch again at a start this long after the last one

-- A JSON array of numbers named `key`, as a list (a null becomes false).
local function numbers(body, key)
    local list = body:match('"' .. key .. '"%s*:%s*%[([^%]]*)%]')
    if not list then return nil end
    local out = {}
    for v in list:gmatch("[^,%s]+") do out[#out + 1] = tonumber(v) or false end
    return out
end

-- Open-Meteo's answer -> { from = epoch of the first hour, temp = {}, code = {} }.
-- Pure, so it can be tested on a PC. nil if the answer isn't usable.
function M.parse(body)
    if type(body) ~= "string" then return nil end
    local time = numbers(body, "time")
    local temp, code = numbers(body, "temperature_2m"), numbers(body, "weather_code")
    if not time or not temp or not code or not time[1] or #temp < 1 or #temp ~= #code then return nil end
    return { from = time[1], temp = temp, code = code }
end

-- WMO weather codes, grouped into what a small icon can show.
local function kind(code)
    if code <= 1 then return "clear"
    elseif code == 2 then return "partly"
    elseif code == 3 then return "overcast"
    elseif code == 45 or code == 48 then return "fog"
    elseif code >= 51 and code <= 57 then return "drizzle"
    elseif code >= 61 and code <= 67 or code >= 80 and code <= 82 then return "rain"
    elseif code >= 71 and code <= 77 or code == 85 or code == 86 then return "snow"
    elseif code >= 95 then return "storm" end
    return "overcast"
end

-- The forecast for the hour nearest to `now`: degrees C and a kind; nil when
-- the forecast doesn't cover it (it has run out, or there is none).
function M.at(w, now)
    if type(w) ~= "table" or type(w.from) ~= "number" or type(w.temp) ~= "table" or type(w.code) ~= "table" then
        return nil
    end
    local i = math.floor((now - w.from) / 3600 + 0.5) + 1
    local t, c = w.temp[i], w.code[i]
    if not t or not c then return nil end
    return t, kind(c)
end

-- Is it time to fetch? Also when the location has changed since.
function M.stale(w, loc, now)
    if type(w) ~= "table" or not w.at or now < w.at or now - w.at > M.MAX_AGE then return true end
    return w.lat ~= loc.lat or w.lon ~= loc.lon
end

-- One HTTPS request, short timeouts. Returns a forecast, or nil, reason.
function M.fetch(loc, now)
    local ok, res, why = pcall(function()
        local https = require("ssl.https")
        local ltn12 = require("ltn12")
        local socketutil = require("socketutil")
        local chunks = {}
        socketutil:set_timeout(4, 8)
        local _, code = https.request{
            url = M.URL:format(loc.lat, loc.lon),
            method = "GET",
            headers = { ["Accept"] = "application/json" },
            -- socketutil's sink enforces the total timeout; plain ltn12's doesn't
            sink = socketutil.table_sink and socketutil.table_sink(chunks) or ltn12.sink.table(chunks),
        }
        socketutil:reset_timeout()
        if code ~= 200 then return nil, "HTTP " .. tostring(code) end
        local w = M.parse(table.concat(chunks))
        if not w then return nil, "unexpected answer" end
        w.at, w.lat, w.lon = now, loc.lat, loc.lon
        return w
    end)
    if not ok then
        pcall(function() require("socketutil"):reset_timeout() end)
        logger.warn("deskclock: weather failed:", res)
        return nil, tostring(res)
    end
    if not res then logger.warn("deskclock: weather:", why) end
    return res, why
end

return M
