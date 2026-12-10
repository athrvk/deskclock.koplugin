--[[
Optional: the device's approximate location (city level) from its internet
address, for real sunrise / sunset times on the sun faces.

Off by default ("Find my location automatically"). When on, the clock asks
once a week, at clock start, while Wi-Fi is still connected (it never turns
Wi-Fi on for this). The request sends the network's public IP address to
ipinfo.io; nothing else is sent. The result is kept in the clock's settings.
]]
local logger = require("logger")

local M = {}

M.URL = "https://ipinfo.io/json"
M.MAX_AGE = 7 * 24 * 3600     -- look up again after a week

-- Pull { lat, lon, city } out of ipinfo's JSON ("loc": "12.97,77.59").
-- Pure, so it can be tested on a PC. nil if the answer isn't usable.
function M.parse(body)
    if type(body) ~= "string" then return nil end
    local lat, lon = body:match('"loc"%s*:%s*"%s*(%-?[%d%.]+)%s*,%s*(%-?[%d%.]+)%s*"')
    lat, lon = tonumber(lat), tonumber(lon)
    if not lat or not lon or math.abs(lat) > 90 or math.abs(lon) > 180 then return nil end
    local city = body:match('"city"%s*:%s*"([^"\\]*)"')
    if city == "" then city = nil end
    return { lat = lat, lon = lon, city = city }
end

-- Is a saved location missing or older than MAX_AGE?
function M.stale(loc, now)
    if type(loc) ~= "table" or type(loc.lat) ~= "number" or type(loc.lon) ~= "number" then return true end
    return not loc.at or now - loc.at > M.MAX_AGE or now < loc.at
end

-- Is Wi-Fi connected right now? On a Kindle, ask wifid (instant, no network
-- traffic); elsewhere KOReader's network manager. false if unsure.
function M.online()
    local ok, res = pcall(function()
        local p = io.popen("lipc-get-prop -s com.lab126.wifid cmState 2>/dev/null")
        if p then
            local out = (p:read("*a") or ""):gsub("%s+", "")
            p:close()
            if out ~= "" then return out == "CONNECTED" end
        end
        return require("ui/network/manager"):isConnected()
    end)
    return ok and res and true or false
end

-- One HTTPS request, short timeouts. Returns a location table, or nil, reason.
function M.lookup()
    local ok, res, why = pcall(function()
        local https = require("ssl.https")
        local ltn12 = require("ltn12")
        local socketutil = require("socketutil")
        local chunks = {}
        socketutil:set_timeout(4, 8)
        local _, code = https.request{
            url = M.URL,
            method = "GET",
            headers = { ["Accept"] = "application/json" },
            -- socketutil's sink enforces the total timeout; plain ltn12's doesn't
            sink = socketutil.table_sink and socketutil.table_sink(chunks) or ltn12.sink.table(chunks),
        }
        socketutil:reset_timeout()
        if code ~= 200 then return nil, "HTTP " .. tostring(code) end
        local loc = M.parse(table.concat(chunks))
        if not loc then return nil, "unexpected answer" end
        return loc
    end)
    if not ok then
        pcall(function() require("socketutil"):reset_timeout() end)
        logger.warn("deskclock: location lookup failed:", res)
        return nil, tostring(res)
    end
    if not res then logger.warn("deskclock: location lookup:", why) end
    return res, why
end

return M
