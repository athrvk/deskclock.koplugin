-- Asking the Kindle to connect again (deskclock_wifi.lua), with pretend system calls.
-- Run: cd tests && luajit test_wifi.lua
package.path = "./?.lua;../?.lua;" .. package.path
local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else fail = fail + 1; print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b))) end
end

-- The pretend Kindle: on = its switches, state = cmState, current = the network
-- it is on, saved = its saved networks, seen = those in range (nil: it doesn't answer).
local K, calls, logged, open
local real_popen = io.popen
io.popen = function(cmd)
    if not cmd:find("lipc-get-prop", 1, true) then return real_popen(cmd) end
    if cmd:find("com.lab126.wifid scanState", 1, true) then return K.scanning ~= nil and { read = function() return K.scanning .. "\n" end, close = function() end } or nil end
    assert(cmd:find("com.lab126.wifid cmState", 1, true), cmd)
    if not K.state then return nil end
    return { read = function() return K.state .. "\n" end, close = function() end }
end
local function table_of(prop)
    if prop == "profileData" then return K.saved end
    if prop == "scanList" then return K.seen end
    return K.current and { { essid = K.current } } or {}
end
local function fresh(k)
    K, calls, logged, open = k or {}, {}, {}, 0
    if K.on == nil then K.on = 1 end
    K.state = K.state or "CONNECTED"
    package.loaded.deskclock_wifi = nil
    local function log(...) logged[#logged + 1] = table.concat({ ... }, " ") end
    package.loaded.logger = { info = log, warn = log, dbg = log, err = log }
    package.loaded.deskclock_sleeper = { wifi_enabled = function() return K.on end }
    package.loaded.liblipclua = { init = function()
        if K.broken == "no handle" then return nil end
        open = open + 1
        return {
            set_string_property = function(_, service, prop, value)
                calls[#calls + 1] = service .. " " .. prop .. "=" .. value
                if K.broken == "throws" then error("lipc") end
            end,
            close = function() open = open - 1 end,
        }
    end }
    package.loaded.libopenlipclua = { open_no_name = function()
        if K.broken == "no handle" then return nil end
        open = open + 1
        return {
            new_hasharray = function() if K.broken == "no hasharray" then error("lipc") end open = open + 1; return { destroy = function() open = open - 1 end } end,
            access_hash_property = function(_, service, prop)
                assert(service == "com.lab126.wifid" and (prop == "profileData" or prop == "currentEssid" or prop == "scanList"), prop)
                local t = table_of(prop)
                if not t then error("no answer") end
                open = open + 1
                return { to_table = function() if K.broken == "odd table" then return nil end return t end, destroy = function() open = open - 1 end }
            end,
            close = function() open = open - 1 end,
        }
    end }
    return require("deskclock_wifi")
end
local function nets(...) local t = {}; for i, n in ipairs({ ... }) do t[i] = { essid = n, psk = "secret" } end return t end
local function said() return table.concat(calls, ", ") end
local ASKS = "com.lab126.cmd ensureConnection=wifi:"

-- Connected: learns the name, and asks for it by name later
local W = fresh{ current = "Home", saved = nets("Work", "Home", "Cafe") }
eq(W.connected(), true, "connected"); eq(said(), "", "only looking sends nothing")
K.state, K.current = "PENDING", nil
eq(W.connected(), false, "not connected"); eq(W.ask(), true, "asks"); eq(said(), ASKS .. "Home", "by name: the network it was on"); eq(open, 0, "nothing left open")
eq(W.scan(), true, "scans"); eq(calls[2], "com.lab126.wifid scan=", "a look on all channels"); eq(open, 0, "scan: nothing left open")
K.state, K.current = "CONNECTED", "Work"; W.connected(); K.state = "READY"; W.ask(); eq(calls[3], ASKS .. "Work", "another network since: its name")
local log = table.concat(logged, "\n"); eq(log:find("Home") or log:find("Work") or log:find("secret"), nil, "no name and no password in the log"); eq(log:find("ask") ~= nil, true, "the log says that it asked")
K.state = nil; eq(W.connected(), false, "no answer: not connected")

-- Already connected: nothing to ask for
W = fresh{ current = "Home", saved = nets("Home") }; eq(W.ask(), false, "connected: doesn't ask"); eq(W.scan(), false, "connected: doesn't scan"); eq(said(), "", "connected: sends nothing")

-- Wi-Fi switched off stays off, whatever is known
for _, off in ipairs({ 0, false }) do
    W = fresh{ current = "Home", saved = nets("Home") }; W.connected(); K.state, K.on = "NA", off
    if off == false then K.on = nil end
    eq(W.ask(), false, "Wi-Fi off: doesn't ask"); eq(W.scan(), false, "Wi-Fi off: doesn't scan"); eq(said(), "", "Wi-Fi off: sends nothing")
end

-- Never connected so far: only if there is no doubt which network
W = fresh{ state = "PENDING", saved = nets("Home") }; eq(W.ask(), true, "one saved network: that one"); eq(said(), ASKS .. "Home", "one saved network: its name")
W = fresh{ state = "PENDING", saved = nets("Home", "Home") }; W.ask(); eq(said(), ASKS .. "Home", "saved twice: still one network")
W = fresh{ state = "PENDING", saved = nets("Home", "Work") }; eq(W.ask(), false, "several, none known: doesn't guess"); eq(said(), "com.lab126.wifid scan=", "several: looks which is in range"); eq(#logged, 1, "several: says so in the log")
W = fresh{ state = "PENDING", saved = {} }; eq(W.ask(), false, "no saved network"); W = fresh{ state = "PENDING" }; eq(W.ask(), false, "nothing known at all"); eq(said(), "", "nothing known: sends nothing")
-- Several saved: the one that is in range, as the Kindle's own list says
local function seen(...) local t = {}; for i, n in ipairs({ ... }) do t[i] = { essid = n[1], known = n[2] and "yes" or "no", signal = n[3] } end return t end
W = fresh{ state = "PENDING", saved = nets("Home", "Work"), seen = seen({ "Next door", false, 5 }, { "Home", true, 2 }) }; eq(W.ask(), true, "one saved network in range: that one"); eq(said(), ASKS .. "Home", "in range: its name")
W = fresh{ state = "PENDING", saved = nets("Home", "Work"), seen = seen({ "Home", true, 2 }, { "Work", true, 4 }) }; W.ask(); eq(said(), ASKS .. "Work", "two in range: the stronger one")
W = fresh{ state = "PENDING", saved = nets("Home", "Work"), seen = seen({ "Open", true, 5 }, { "Next door", false, 5 }) }; eq(W.ask(), false, "in range, but not saved here: not asked for"); eq(said():find("ensureConnection"), nil, "never a network that isn't saved")
W = fresh{ state = "PENDING", saved = nets("Home", "Work"), seen = { "x", {}, { essid = "Work", known = "yes" }, { essid = 5, known = "yes", signal = 5 } } }; W.ask(); eq(said(), ASKS .. "Work", "odd entries in range are skipped")
W = fresh{ current = "Home", saved = nets("Home", "Work"), seen = seen({ "Work", true, 5 }, { "Home", true, 1 }) }; W.connected(); K.state = "PENDING"; W.ask(); eq(said(), ASKS .. "Home", "the one it was on goes first")
eq(table.concat(logged, " "):find("Home"), nil, "no name in the log, either way")
W = fresh{ state = "PENDING", saved = nets("Home", "Work"), scanning = "scanning" }; eq(W.ask(), false, "a scan runs, nothing found yet"); eq(said(), "", "a scan runs: not started over")
K.scanning = "idle"; W.ask(); eq(said(), "com.lab126.wifid scan=", "no scan runs: starts one")
-- The network was removed on the Kindle since
W = fresh{ current = "Old", saved = nets("Old", "Home", "Work") }; W.connected(); K.state, K.saved = "PENDING", nets("Home", "Work"); eq(W.ask(), false, "a removed network isn't asked for"); eq(said():find("ensureConnection"), nil, "removed: asks for none"); calls = {}
K.saved = nets("Home"); W.ask(); eq(said(), ASKS .. "Home", "removed, one left: that one")
W = fresh{ current = "Home" }; W.connected(); K.state = "PENDING"; W.ask(); eq(said(), ASKS .. "Home", "the list can't be read: the known name")

-- Odd answers
for _, odd in ipairs({ "", 5 }) do W = fresh{ current = odd, saved = nets("A", "B") }; eq(W.connected(), true, "an odd name is still a connection"); K.state = "PENDING"; W.ask(); eq(said():find("ensureConnection"), nil, "an odd name isn't used") end
W = fresh{ state = "PENDING", saved = { { essid = 7 }, {}, "x", { essid = "" }, { essid = "Home" } } }; W.ask(); eq(said(), ASKS .. "Home", "odd entries in the list are skipped")
for _, b in ipairs({ "no handle", "throws", "odd table" }) do
    W = fresh{ current = "Home", saved = nets("Home"), broken = b }; eq(pcall(W.connected), true, b .. ": connected"); K.state = "PENDING"
    eq(pcall(W.ask), true, b .. ": ask"); eq(pcall(W.scan), true, b .. ": scan"); eq(open, 0, b .. ": nothing left open")
end
W = fresh{ current = "Home", saved = nets("Home"), broken = "no hasharray" }; local ok, on = pcall(W.connected); eq(ok and on, true, "the name can't be read: still connected, and no error"); eq(open, 0, "no hasharray: nothing left open")
W = fresh{ current = "Home", saved = nets("Home"), broken = "throws" }; W.connected(); K.state = "PENDING"; eq(W.ask(), false, "a request that fails isn't counted as asked")
W = fresh{ state = "PENDING" }; package.loaded.liblipclua, package.loaded.libopenlipclua = nil, nil
eq(W.connected(), false, "no lipc: connected"); eq(W.ask(), false, "no lipc: ask"); eq(W.scan(), false, "no lipc: scan")

print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
