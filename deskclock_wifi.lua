--[[
Asks the Kindle to connect to its Wi-Fi network again. For when the clock leaves
the Wi-Fi switch alone; it never switches Wi-Fi on or off here, and never touches
airplane mode.

Needed because the first deep sleep cuts the connection. The Kindle's Wi-Fi
service then tries again only in the clock's one-second wake-ups, fails, and after
about 35 minutes gives the network up. From then on it doesn't connect by itself,
also not once the clock is closed (2026-12-14: not in 9 minutes awake). Asked for the
network by name, it does (4 of 4, within 2 s). KOReader connects the same way.

    Wifi.connected()   true | false; also learns the network's name
    Wifi.ask()         ask for the network -> true if asked
    Wifi.scan()        look for networks on all channels (about 6 s) -> true if asked

Both do nothing if Wi-Fi is off (that's the user's choice) or connected already.
The name stays in memory: it is never logged or written to a file. If none is known
yet, the Kindle's own list of networks in range says which of the saved ones to ask for.
]]

local logger = require("logger")
local sleeper = require("deskclock_sleeper")

local M = {}

local known   -- the network the Kindle was on last

local function is_name(v) return type(v) == "string" and v ~= "" end

-- One of wifid's tables, as a list; nil if there is no answer.
local function read(prop)
    local ok, lipc = pcall(require, "libopenlipclua")
    local handle = ok and type(lipc) == "table" and lipc.open_no_name()
    if not handle then return nil end
    local empty, res, list
    pcall(function()
        empty = handle:new_hasharray()   -- empty: we only want to read
        res = handle:access_hash_property("com.lab126.wifid", prop, empty)
        list = res:to_table()
    end)
    if res then res:destroy() end
    if empty then empty:destroy() end
    handle:close()
    return type(list) == "table" and list or nil
end

local function set(service, prop, value)
    local ok, lipc = pcall(require, "liblipclua")
    local handle = ok and type(lipc) == "table" and lipc.init("com.github.koreader.deskclock")
    if not handle then return false end
    local done = pcall(handle.set_string_property, handle, service, prop, value)
    handle:close()
    return done
end

local function state(prop)
    local p = io.popen("lipc-get-prop com.lab126.wifid " .. prop .. " 2>/dev/null")
    if not p then return "" end
    local s = (p:read("*a") or ""):gsub("%s+", "")
    p:close()
    return s
end

function M.connected()
    if state("cmState") ~= "CONNECTED" then return false end
    pcall(function()   -- no name is no reason to miss the connection
        local current = read("currentEssid")
        current = current and type(current[1]) == "table" and current[1].essid
        if is_name(current) then known = current end
    end)
    return true
end

-- The strongest network in range that is saved on the Kindle, or nil.
local function in_range(names)
    local best, most
    for _, n in ipairs(read("scanList") or {}) do
        local name = type(n) == "table" and n.known == "yes" and n.essid
        if is_name(name) and names[name] then
            local signal = tonumber(n.signal) or 0
            if not best or signal > most then best, most = name, signal end
        end
    end
    return best
end

-- The network to ask for: the one it was on, unless it was removed since.
-- Otherwise the only one saved, or the one in range: never a guess.
local function network()
    local saved = read("profileData")
    if not saved then return known end
    local names, n, last = {}, 0, nil
    for _, p in ipairs(saved) do
        local name = type(p) == "table" and p.essid
        if is_name(name) and not names[name] then names[name], n, last = true, n + 1, name end
    end
    if known and names[known] then return known end
    if n == 1 then return last end
    return in_range(names), n
end

local function wanted() return sleeper.wifi_enabled() == 1 and not M.connected() end

function M.ask()
    if not wanted() then return false end
    local name, n = network()
    if not name then
        logger.info("deskclock: no saved Wi-Fi network in range yet, of", n or "unknown")
        if n and n > 1 and state("scanState") ~= "scanning" then M.scan() end   -- for the next time
        return false
    end
    local done = set("com.lab126.cmd", "ensureConnection", "wifi:" .. name)
    logger.info("deskclock: asked the Kindle to connect", done and "" or "(failed)")
    return done
end

-- (Used by M.ask, too.)
function M.scan() return wanted() and set("com.lab126.wifid", "scan", "") end

return M
