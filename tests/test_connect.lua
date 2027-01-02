-- My day: the TRMNL menu (Connect, a typed key, server, plan, hours,
-- Disconnect): the real main.lua on a pretend Kindle with a pretend server
-- (sim.lua). What the clock then does: test_pictures.lua.
-- Run: cd tests && TZ=UTC luajit test_connect.lua
package.path = "./?.lua;../?.lua;" .. package.path
local F = require("myday_fixture")
local Sim = require("sim")
local MON, TUE = "2026-12-14", "2026-12-15"
local function at(hm, date) return F.at(date or MON, hm) end

local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else
        fail = fail + 1
        print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b)))
    end
end
local function has(s, part, msg) eq(tostring(s):find(part, 1, true) ~= nil, true, msg .. ": " .. tostring(s)) end
local function dump(v)   -- a table as Lua text: what the pretend plan file holds
    if type(v) ~= "table" then return type(v) == "string" and ("%q"):format(v) or tostring(v) end
    local t = {}
    for k, x in pairs(v) do t[#t + 1] = ("[%s]=%s"):format(type(k) == "string" and ("%q"):format(k) or k, dump(x)) end
    return "{" .. table.concat(t, ",") .. "}"
end
local function plan(change) local t = F.base(); if change then change(t) end; return dump(t) end
local KEY = "SECRETkey1"

local function item(D, name, list)
    for _, it in ipairs(list or D.menu()) do
        local t = it.text or it.text_func and it.text_func()
        if t and t:find(name, 1, true) == 1 then return it end
        if it.sub_item_table then local x = item(D, name, it.sub_item_table); if x then return x end end
    end
end
local function label(D, name) local it = item(D, name); return it and (it.text or it.text_func()) end
local function tap(name) return function(D) D.message = nil; item(D, name).callback() end end
local function hm(t) return t and os.date("%H:%M", t) end
local function count(D, what) local n = 0; for _, x in ipairs(D.online) do if x.what == what then n = n + 1 end end return n end

-- The pretend Kindle starts with the clock running: close it, then use the menu.
local function menu(name, o, ...)
    o.name, o.start, o.hours = name, o.start or at("12:20"), o.hours or 0.3
    o.at = { { o.start + 30, function(D) D.ctl:stop() end }, ... }
    o.before = function(m) m.deskclock_location = { online = function() return not o.offline end, stale = function() return false end } end
    local D = Sim.run(o)
    local n = name .. ": "
    eq(#D.errors, 0, n .. "no errors " .. tostring(D.errors[1])); eq(D.child, nil, n .. "no request left"); eq(not D.twice, true, n .. "never two at once")
    eq(D.pictures, 0, n .. "memory given back"); eq(D.test_left, false, n .. "no test picture left"); eq(D.switched, nil, n .. "Wi-Fi as it was")
    -- the key and the plan's address are nowhere but in the account file
    for _, text in ipairs({ dump(D.errors), dump(D.warnings), tostring(D.message), D.dialog and D.dialog.title .. " " .. (D.dialog.description or "") or "", dump(D.store) }) do
        eq(text:find("SECRET"), nil, n .. "gives nothing away: " .. text:sub(1, 200))
    end
    return D
end
local GOOD = function() return { ok = true, body = KEY } end
local UNKNOWN = function() return { ok = false, unknown = true, why = "the server doesn't know this Kindle yet" } end
local PICTURE = function() return { ok = true, bytes = 9, body = "p-1.png" } end
local function from_try(n, first) local i = 0; return function(D) i = i + 1; return (i < n and first or GOOD)(D) end end
local CONNECT = { at("12:21"), tap("Connect") }

-- ---- Connect
local D = menu("connect", { connect = { setup = GOOD, picture = PICTURE } }, CONNECT, { at("12:25"), function(x)
    x.labels = {}; for i, name in ipairs({ "TRMNL", "Sync with TRMNL", "Show TRMNL screen", "Server:", "Plugin ID:" }) do x.labels[i] = label(x, name) end; x.ticked = item(x, "Show TRMNL screen").checked_func() end })
eq(count(D, "setup"), 1, "connect: one question"); eq(D.online[1].server, "https://trmnl.com", "connect: the official server"); eq(D.online[1].key, nil, "connect: no key sent with it"); eq(D.online[2].key, KEY, "connect: a picture with the new key")
eq(D.account and D.account.key, KEY, "connect: saved"); eq(D.account and D.account.server, "https://trmnl.com", "connect: with its server"); eq(D.account and D.account.paired, true, "connect: paired"); eq(D.account and D.account.plan, nil, "connect: no plan")
local s = D.store.deskclock; eq(s.trmnl_on, true, "connect: a place for the clock, so the screen is on"); eq(D.ticked, true, "connect: ticked in the menu"); eq(s.trmnl_from, nil, "connect: no hours"); eq(s.myday_picture, MON, "connect: the test picture counts as today's")
eq(D.message, "Connected to trmnl.com.\n\nYour TRMNL screen shows all day, with the clock in it. At night you see only the clock.", "connect: says so"); eq(D.open(D.dialog), false, "connect: the box is gone")
eq(table.concat(D.labels, " | "), "TRMNL: connected | Sync with TRMNL (last: 12:21) | Show TRMNL screen | Server: trmnl.com | Plugin ID: none", "connect: the menu knows")

local function look(x) x.title, x.box = x.dialog.title, x.open(x.dialog) end
D = menu("not registered yet", { connect = { setup = from_try(3, UNKNOWN), picture = PICTURE } }, CONNECT, { at("12:21:10"), look })
eq(count(D, "setup"), 3, "not yet: asks until it is"); eq(D.account and D.account.key, KEY, "not yet: then connected"); eq(D.box, true, "not yet: a box meanwhile"); has(D.title, "AA:BB:CC:00:11:22", "not yet: with the address"); has(D.title, "Developer Perks", "not yet: and what to do with it"); eq(D.titles, 1, "not yet: the box changes once, not for each question")
D = menu("own server", { settings = { trmnl_server = "http://10.0.0.9:4567" }, connect = { setup = UNKNOWN } }, CONNECT, { at("12:21:10"), look }); eq(D.online[1].server, "http://10.0.0.9:4567", "own server: asked"); has(D.title, "Auto-Join", "own server: says what to do there"); eq(D.title:find("Developer"), nil, "own server: not the official way")
has(D.message, "the server doesn't know this Kindle yet", "never: says so after 5 minutes"); eq(D.account, nil, "never: nothing saved"); eq(D.store.deskclock.trmnl_on, nil, "never: the screen not set"); eq(D.open(D.dialog), false, "never: the box is gone"); eq(count(D, "setup") > 15 and count(D, "setup") < 31, true, "never: about every 10 s for 5 minutes: " .. count(D, "setup"))
D = menu("server away in the middle", { connect = { setup = from_try(4, function(x) if x.wall > at("12:21:10") then return nil, "the server can't be reached" end return UNKNOWN() end), picture = PICTURE } }, CONNECT, { at("12:21:25"), look }); has(D.title, "the server can't be reached", "away: the box says so"); eq(D.account and D.account.key, KEY, "away: and goes on")
D = menu("redirect", { connect = { setup = function() return { ok = false, final = true, why = "a redirect" } end } }, CONNECT); eq(D.message, "Couldn't connect to trmnl.com: a redirect.\n\nNothing was changed.", "redirect: says why"); eq(count(D, "setup"), 1, "redirect: asked once")
D = menu("no screen yet", { settings = { myday_picture = MON }, connect = { setup = GOOD, picture = function() return { ok = false, accepted = true, no_screen = true, why = "the server sent no picture link" } end } }, CONNECT); eq(D.account and D.account.key, KEY, "no screen yet: connected"); eq(D.message, "Connected to trmnl.com.\n\ntrmnl.com has no screen for this Kindle yet. Add one to its playlist there, then tap Sync with TRMNL.", "no screen yet: says what to do")
D = menu("no picture, another reason", { connect = { setup = GOOD, picture = function() return { ok = false, accepted = true, why = "the picture is not a PNG" } end } }, CONNECT); eq(D.message, "Connected to trmnl.com.\n\nIt has no screen for you yet: the picture is not a PNG.", "another reason: its own"); eq(D.store.deskclock.myday_picture, nil, "no screen yet: no picture for today"); eq(D.store.deskclock.trmnl_on, true, "no screen yet: on, and shows once there is one")
D = menu("key not accepted", { connect = { setup = GOOD, picture = UNKNOWN } }, CONNECT); eq(D.account, nil, "key not accepted: nothing saved")
D = menu("can't save", { cant_save = true, connect = { setup = GOOD, picture = PICTURE } }, CONNECT); has(D.message, "can't be saved", "can't save: says so"); eq(D.store.deskclock.trmnl_on, nil, "can't save: nothing changed")
D = menu("no Wi-Fi", { offline = true, connect = { setup = GOOD } }, CONNECT); has(D.message, "Couldn't connect to Wi-Fi", "no Wi-Fi: says so"); eq(#D.online, 0, "no Wi-Fi: nothing sent")
D = menu("no address", { no_address = true, connect = { setup = GOOD } }, CONNECT); eq(D.message, "The Kindle's Wi-Fi address can't be read.", "no address: says so"); eq(#D.online, 0, "no address: nothing sent")
D = menu("no place for the clock", { connect = { setup = GOOD, picture = PICTURE, no_box = true } }, CONNECT); eq(D.store.deskclock.trmnl_on, true, "no box: on, never shown without one"); eq(D.message, "Connected to trmnl.com.\n\nYour TRMNL screen has no place for the clock yet, so you see only the clock. It shows by itself once it has one.", "no box: says so")
D = menu("no place for the clock, whole", { settings = { trmnl_whole = true }, connect = { setup = GOOD, picture = PICTURE, no_box = true } }, CONNECT); eq(D.message, "Connected to trmnl.com.\n\nYour TRMNL screen shows all day, in place of the clock: press the power button to see the clock. At night you see only the clock.", "no box, whole screens: says so")
D = menu("upright", { upright = true, connect = { setup = GOOD, picture = PICTURE } }, CONNECT); eq(D.store.deskclock.trmnl_on, true, "upright: the box is looked for on the clock's sideways screen"); has(D.message, "It shows with the Kindle on its side.", "upright: says which way")
D = menu("switched on before", { settings = { trmnl_on = true }, connect = { setup = GOOD, picture = PICTURE, no_box = true } }, CONNECT); eq(D.store.deskclock.trmnl_on, true, "on before: stays on"); eq(D.message, "Connected to trmnl.com.\n\nYour TRMNL screen has no place for the clock yet, so you see only the clock. It shows by itself once it has one.", "on before: says so")
D = menu("switched off before", { settings = { trmnl_on = false }, connect = { setup = GOOD, picture = PICTURE } }, CONNECT); eq(D.store.deskclock.trmnl_on, false, "off before: stays off"); eq(D.message, "Connected to trmnl.com.\n\nYour TRMNL screen has a place for the clock. To see it, tap Show TRMNL screen.", "off before: says so")
D = menu("old hours", { settings = { trmnl_from = 8, trmnl_to = 9 }, connect = { setup = GOOD, picture = PICTURE } }, CONNECT); eq(D.store.deskclock.trmnl_from, nil, "old hours: gone"); eq(D.store.deskclock.trmnl_to, nil, "old hours: both"); eq(D.store.deskclock.trmnl_on, true, "old hours: Connect decides")
D = menu("a plan with a grid", { plan = plan(function(t) t.grid = { { from = "10:00", to = "11:00" } } end), connect = { setup = GOOD, picture = PICTURE } }, CONNECT); eq(D.message, "Connected to trmnl.com.\n\nYour list says when the TRMNL screen shows.", "a plan with a grid decides")

-- a list that names screen hours for today only decides, too
local TODAY = plan(function(t) t.dates = { [MON] = { grid = { { from = "10:00", to = "11:00" } } } } end)
D = menu("a plan with today's grid", { plan = TODAY, connect = { setup = GOOD, picture = PICTURE } }, CONNECT); eq(D.message, "Connected to trmnl.com.\n\nYour list says when the TRMNL screen shows.", "today's grid decides")
D = menu("check now, today's grid", { plan = TODAY, net = { picture = PICTURE, no_plan = true } }, { at("12:21"), tap("Sync with TRMNL") }, { at("12:23"), function() end }); eq(D.message, "Up to date.", "check now: today's grid counts")


-- stopped in every way
local function over(name, x, when) eq(x.account, nil, name .. ": nothing saved"); eq(x.open(x.dialog), false, name .. ": no box left"); eq(x.message, nil, name .. ": no message"); for _, q in ipairs(x.online) do eq(q.t <= at(when), true, name .. ": no request after it") end end
local function stops(name, connect, when, how, o) o = o or {}; o.connect = connect; local x = menu(name, o, CONNECT, { at(when), function(d) d.seen = d.child; how(d) end }); over(name, x, when); return x end
local function plugin(event) return function(x) x.plugin[event](x.plugin) end end
stops("box closed", { setup = UNKNOWN }, "12:21:08", function(x) package.loaded["ui/uimanager"]:close(x.dialog) end)
stops("cancelled", { setup = UNKNOWN }, "12:21:01", function(x) x.tap("Cancel") end)
stops("power button", { setup = from_try(3, UNKNOWN), picture = PICTURE }, "12:21:08", plugin("onSuspend"))
eq(stops("power button while the key is tried", { setup = GOOD, picture = PICTURE }, "12:21:07", plugin("onSuspend")).seen, "picture", "(the key was being tried)")
stops("KOReader closes", { setup = UNKNOWN }, "12:21:08", plugin("onCloseWidget"))
eq(stops("the clock starts", { setup = from_try(3, UNKNOWN), picture = PICTURE }, "12:21:08", function(x) x.ctl:start() end, { hours = 0.2 }).active, true, "the clock starts: and runs")
D = menu("connect twice", { connect = { setup = from_try(2, UNKNOWN), picture = PICTURE } }, CONNECT, { at("12:21:02"), tap("Connect") }); eq(D.account and D.account.key, KEY, "tapped twice: still connects")

-- something is set up already
local OLD = { plan = function() return plan() end, id = "AA:BB:CC:99:99:99", log = true }
local function ok(x) x.before_ok, x.asked_first, x.text = x.account and x.account.key, #x.online, x.message; x.confirm.ok_callback() end
D = menu("replace", { net = OLD, settings = { trmnl_server = "http://new.example", myday_checks = { day = MON, checks = 1, last = at("07:50"), ok_at = at("07:50"), fails = 0 } }, connect = { setup = GOOD, picture = PICTURE } }, CONNECT, { at("12:21:30"), ok })
eq(D.asked_first, 0, "replace: asks first"); has(D.text, "old.example", "replace: names what is there"); has(D.text, "new.example", "replace: and what comes instead"); eq(D.online[1].server, "http://new.example", "replace: the server that was typed"); eq(D.online[1].id, nil, "replace: with this Kindle's own address"); eq(D.account.key, KEY, "replace: the new key"); eq(D.account.id, nil, "replace: the other address is gone"); eq(D.account.plan, "http://old.example/plan", "replace: the plan stays"); eq(D.account.log, true, "replace: log stays")
D = menu("replace, but it fails", { net = OLD, settings = { trmnl_server = "http://new.example", myday_picture = MON }, connect = { setup = GOOD, picture = UNKNOWN } }, CONNECT, { at("12:21:30"), ok }); eq(D.account.key, "OLD", "replace fails: the old key stays"); eq(D.writes, nil, "replace fails: the file wasn't touched"); eq(D.store.deskclock.myday_picture, MON, "replace fails: so does today's picture")
-- a list from a plugin on the old server goes with it; any other address stays. The
-- same server written another way keeps it, at the new address, and all else of that server
for _, c in ipairs({
    { "the old server's plugin", "http://new.example", "http://old.example/api/custom_plugins/SECRET-id", true },
    { "the same server", nil, "http://old.example/api/custom_plugins/SECRET-id" },
    { "the new server's plugin", "http://new.example", "http://new.example/api/custom_plugins/SECRET-id" },
    { "another address on the old server", "http://new.example", "http://old.example/plan" },
    { "a server whose name starts the same", "http://new.example", "http://old.example.org/api/custom_plugins/SECRET-id" },
    { "now https", "https://old.example", "http://old.example/api/custom_plugins/SECRET-id", nil, "https://old.example/api/custom_plugins/SECRET-id" },
    { "capitals, a port", "http://Old.Example:80", "http://old.example/api/custom_plugins/SECRET-id", nil, "http://Old.Example:80/api/custom_plugins/SECRET-id" },
    { "now https, a list elsewhere on it", "https://old.example", "http://old.example/lists/api/custom_plugins/SECRET-id" },
    { "now capitals, a list typed whole", "http://Old.Example", "https://old.example/api/custom_plugins/SECRET-id" },
    { "another path on the same host", "http://old.example/b", "http://old.example/api/custom_plugins/SECRET-id", true },
    { "the list's address written another way", "http://new.example", "https://OLD.example:443/api/custom_plugins/SECRET-id", true },
}) do
    D = menu("the list, " .. c[1], { net = OLD, connect = { setup = GOOD, picture = PICTURE } }, { at("12:21"), function(x) x.account.plan = c[3]; x.account.server = "http://old.example/"; x.store.deskclock.trmnl_server = c[2]; x.message = nil
        if c[2] then tap("Connect")(x) else tap("Type the API key")(x) end end }, { at("12:21:10"), ok }, { at("12:21:30"), function(x) if not c[2] then x.type("TYPEDkey", "Connect") end end })
    eq(D.account.key ~= "OLD", true, "the list, " .. c[1] .. ": connected"); eq(D.account.plan, c[5] or not c[4] and c[3] or nil, "the list, " .. c[1] .. ": kept or not")
    eq(D.message:find("Your list was on old.example. Set the Plugin ID again, under Advanced.", 1, true) ~= nil, c[4] == true, "the list, " .. c[1] .. ": says so or not: " .. D.message)
end
D = menu("now https, with the rest", { net = { plan = OLD.plan, upright_key = "UP", turn = 0 }, settings = { trmnl_server = "https://old.example" }, connect = { setup = GOOD, picture = PICTURE } }, CONNECT, { at("12:21:30"), ok })
eq(D.text, "The clock is connected to old.example already. Connect again?\n\nUntil that has worked, nothing changes.", "now https: the question"); eq(D.account.server, "https://old.example", "now https: connected"); eq(D.account.upright_key, "UP", "now https: the upright screen stays"); eq(D.account.turn, 0, "now https: turn 0 stays"); has(D.message, "no place for the clock", "now https: and holds for the first picture, a tall one")
D = menu("the list's line, once", { net = OLD, settings = { trmnl_server = "http://new.example" }, connect = { setup = GOOD, picture = PICTURE } }, { at("12:21"), function(x) x.account.plan = "http://old.example/api/custom_plugins/SECRET-id"; tap("Connect")(x) end }, { at("12:21:10"), ok }, { at("12:22"), function(x) x.said = x.message; tap("Type the API key")(x) end }, { at("12:22:10"), ok }, { at("12:22:20"), function(x) x.type("TYPEDkey", "Connect") end })
has(D.said, "Your list was on", "the list's line: said"); eq(D.account.key, "TYPEDkey", "the list's line: connected again"); eq(D.message:find("Your list was on", 1, true), nil, "the list's line: not said again")
-- the server's upright entry: Connect keeps it and stays sideways, its pictures are fetched again
local UPNET = { plan = OLD.plan, upright_key = "UP", upright_id = "AA:BB:CC:00:11:23" }
local UPDAY = { myday_upright_picture = MON, myday_upright_picture_is = { name = "u-1.png", bytes = 9 } }
D = menu("replace, with an upright entry", { upright = true, net = UPNET, settings = { trmnl_server = "http://new.example", myday_upright_picture = MON, myday_upright_picture_is = UPDAY.myday_upright_picture_is }, connect = { setup = GOOD, picture = PICTURE } }, CONNECT, { at("12:21:30"), ok })
eq(D.account.key, KEY, "upright entry: the new key"); eq(D.account.upright_key, nil, "upright entry, another server: its key is the old server's, so it goes"); eq(D.account.upright_id, nil, "upright entry, another server: its id too")
for _, q in ipairs(D.online) do eq(q.key ~= "UP" and q.id ~= "AA:BB:CC:00:11:23", true, "upright entry: Connect stays sideways (" .. q.what .. ")") end
eq(D.store.deskclock.myday_upright_picture, nil, "upright entry: its day is fetched again"); eq(D.store.deskclock.myday_upright_picture_is, nil, "and its picture")
D = menu("only a plan so far",{ connect = { setup = GOOD, picture = PICTURE } }, { at("12:21"), function(x) x.account = { plan = "http://old.example/plan" }; tap("Connect")(x) end }); eq(D.account.key, KEY, "only a plan so far: nothing to replace, so no question"); eq(D.account.plan, "http://old.example/plan", "only a plan so far: kept")
D = menu("a file that can't be read", { connect = { setup = GOOD, picture = PICTURE } }, { at("12:21"), function(x) local f = assert(io.open(x.dir .. "/deskclock-account.json", "wb")); f:write("{"); f:close(); x.unreadable = "unreadable"; tap("Connect")(x) end }, { at("12:21:30"), ok }); eq(D.asked_first, 0, "a file that can't be read: asks first"); has(D.text, "can't be read", "a file that can't be read: says so"); has(D.text, "plugin", "and what that costs"); eq(D.text:find("stays", 1, true), nil, "and promises nothing"); eq(D.account and D.account.key, KEY, "a file that can't be read: replaced")
D = menu("a file with a wrong value", { connect = { setup = GOOD, picture = PICTURE } }, { at("12:21"), function(x) local f = assert(io.open(x.dir .. "/deskclock-account.json", "wb")); f:write("{}"); f:close(); tap("Connect")(x) end }, { at("12:21:30"), ok }); eq(D.asked_first, 0, "a file with a wrong value: asks first"); has(D.text, "mistake", "a file with a wrong value: says so"); has(D.text, "What is right in it stays", "and what is kept")

-- ---- a typed key
local TYPE = { at("12:21"), tap("Type the API key") }
local function typed(text, button) return function(x) x.n, x.prefilled, x.hidden = #x.online, x.dialog.input, x.dialog.text_type; x.type(text, button); x.still = x.open(x.dialog) end end
D = menu("type a key", { connect = { setup = GOOD, picture = PICTURE } }, TYPE, { at("12:21:30"), typed(" TYPEDkey ", "Connect") })
eq(D.hidden, "password", "typed: not shown while typing"); eq(D.prefilled, nil, "typed: nothing filled in"); eq(count(D, "setup"), 0, "typed: the server isn't asked for one"); eq(D.online[1].key, "TYPEDkey", "typed: tried"); eq(D.account and D.account.key, "TYPEDkey", "typed: saved"); eq(D.account and D.account.paired, nil, "typed: not paired"); eq(D.store.deskclock.trmnl_on, true, "typed: the screen, too")
D = menu("type a wrong key", { net = OLD, connect = { picture = UNKNOWN } }, TYPE, { at("12:21:10"), ok }, { at("12:21:30"), typed("WRONG", "Connect") }); eq(D.message, "Couldn't connect to old.example: the server doesn't accept the key.\n\nNothing was changed.", "wrong key: says so"); eq(D.account.key, "OLD", "wrong key: the old one stays"); eq(D.online[1].id, "AA:BB:CC:99:99:99", "typed: the address written by hand stays")
D = menu("type a key, same server, upright entry", { upright = true, net = UPNET, connect = { picture = PICTURE } }, TYPE, { at("12:21:10"), ok }, { at("12:21:30"), typed("TYPEDkey", "Connect") })
eq(D.account.key, "TYPEDkey", "same server: the new key"); eq(D.account.upright_key, "UP", "same server: the upright entry stays"); eq(D.account.upright_id, "AA:BB:CC:00:11:23", "same server: its id too"); eq(D.message:find("on its side", 1, true), nil, "same server, upright entry: not told to turn it: " .. D.message)
for _, q in ipairs(D.online) do if q.t >= at("12:21:30") then eq(q.key, "TYPEDkey", "same server: Connect tries only the new key (" .. q.what .. ")") end end
D = menu("type nonsense", { connect = { picture = PICTURE } }, TYPE, { at("12:21:30"), typed("two words SECRET", "Connect") }); eq(D.message, "That isn't a key: it's one word, without spaces.", "nonsense: says so"); eq(D.still, true, "nonsense: the keyboard stays"); eq(#D.online, 0, "nonsense: nothing sent")
D = menu("type instead", { connect = { setup = UNKNOWN, picture = PICTURE } }, CONNECT, { at("12:21:08"), function(x) x.tap("Type the key instead") end }, { at("12:21:40"), typed("TYPEDkey", "Connect") }); eq(D.n, 1, "type instead: the questions stop"); eq(D.account and D.account.key, "TYPEDkey", "type instead: works")

D = menu("type instead of connecting again", { net = OLD, settings = { trmnl_server = "http://new.example" }, connect = { setup = UNKNOWN, picture = PICTURE } }, CONNECT, { at("12:21:10"), ok }, { at("12:21:18"), function(x) x.confirm = nil; x.tap("Type the key instead") end }, { at("12:21:40"), function(x) x.again = x.confirm; if not x.again then x.type("TYPEDkey", "Connect") end end }); eq(D.again, nil, "type instead: not asked a second time"); eq(D.account.key, "TYPEDkey", "type instead: replaces it")

-- ---- server, plan, hours, disconnect
D = menu("server", {}, { at("12:21"), tap("Server:") }, { at("12:21:10"), function(x) x.was = x.dialog.input; x.type("10.0.0.9:4567", "Save"); x.why = x.message; x.type("http://10.0.0.9:4567/", "Save"); x.now = label(x, "Server:") end })
eq(D.was, "https://trmnl.com", "server: the official one to start with"); eq(D.why, "The server must be an address that starts with http:// or https://", "server: says what's wrong"); eq(D.now, "Server: 10.0.0.9:4567", "server: kept"); eq(D.open(D.dialog), false, "server: closed")
D = menu("server while connected", { net = OLD }, { at("12:21"), tap("Server:") }, { at("12:21:10"), typed("https://trmnl.example", "Save") }); eq(D.account.server, "http://old.example", "server while connected: the old connection stays until Connect"); eq(D.writes, nil, "its key never goes to another server"); has(D.message, "Tap Connect", "and it says so")
D = menu("damaged settings", { settings = { trmnl_server = {}, trmnl_on = "yes", myday_picture_is = 5 }, connect = { setup = GOOD, picture = PICTURE } }, { at("12:21"), function(x) x.labels = label(x, "Server:") .. " " .. label(x, "Show TRMNL screen") .. " " .. tostring(item(x, "Show TRMNL screen").checked_func()); tap("Connect")(x) end }); eq(D.labels, "Server: trmnl.com Show TRMNL screen false", "damaged settings: the usual server, the screen off"); eq(D.account and D.account.server, "https://trmnl.com", "damaged settings: connects")
local PLAN = { at("12:21"), tap("Plugin ID:") }
local function plan_typed(text) return function(x) typed(text, "Save")(x); x.label = label(x, "Plugin ID:") end end
D = menu("plan by ID", { net = { no_plan = true } }, PLAN, { at("12:21:10"), plan_typed("SECRET-id") }); eq(D.account.plan, "http://old.example/api/custom_plugins/SECRET-id", "plan: from the plugin's ID"); eq(D.account.key, "OLD", "plan: the rest stays"); eq(D.label, "Plugin ID: set", "plan: not shown")
D = menu("plan removed", { net = OLD }, PLAN, { at("12:21:10"), plan_typed("") }); eq(D.prefilled, nil, "plan: the old one isn't shown"); eq(D.account.plan, nil, "plan: empty removes it"); eq(D.account.key, "OLD", "plan removed: still connected"); eq(D.label, "Plugin ID: none", "plan: none")
D = menu("plan, nonsense", { net = OLD }, PLAN, { at("12:21:10"), plan_typed("SECRET/x") }); eq(D.writes, nil, "plan, nonsense: nothing changed"); has(D.message, "http://", "plan, nonsense: says what it should be"); eq(D.still, true, "plan, nonsense: the keyboard stays")
D = menu("show the screen", {}, { at("12:21"), function(x)
    local it = item(x, "Show TRMNL screen"); x.l = { tostring(it.checked_func()) }
    it.callback(); x.l[2] = tostring(it.checked_func()) .. " " .. tostring(x.store.deskclock.trmnl_on)
    it.callback(); x.l[3] = tostring(it.checked_func()) .. " " .. tostring(x.store.deskclock.trmnl_on); x.help = it.help_text end })
eq(table.concat(D.l, " | "), "false | true true | false false", "show the screen: one tap on, one off"); eq(D.help, "Shows your TRMNL screen all day, with the clock in it. A screen without a place for the clock is never shown. At night you see only the clock; Quiet at night says when night is.", "show the screen: help")
D = menu("disconnect", { net = OLD, settings = { myday_picture = MON, trmnl_on = true } }, { at("12:21"), function(x) x.can = item(x, "Disconnect") ~= nil; tap("Disconnect")(x) end }, { at("12:21:10"), function(x) ok(x); x.l = label(x, "TRMNL") .. " " .. label(x, "Server:"); x.can_again = item(x, "Disconnect") ~= nil end })
eq(D.text, "Disconnect from old.example?\n\nThe clock forgets its key and today's screen. What's next stays.", "disconnect: in words"); eq(D.can, true, "disconnect: possible"); eq(D.before_ok, "OLD", "disconnect: asks first"); eq(D.account.key, nil, "disconnect: no key"); eq(D.account.server, nil, "disconnect: no server"); eq(D.account.plan, "http://old.example/plan", "disconnect: the plan stays"); eq(D.l, "TRMNL: only what's next Server: old.example", "disconnect: the server is kept for next time"); eq(D.store.deskclock.myday_picture, nil, "disconnect: no picture left"); eq(D.can_again, false, "disconnect: once")
local function up_file(x) local f = assert(io.open("/tmp/deskclock-picture-upright.png", "wb")); f:write("UP"); f:close() end
D = menu("disconnect, with an upright entry", { net = UPNET, settings = UPDAY }, { at("12:21"), function(x) up_file(x); tap("Disconnect")(x) end }, { at("12:21:10"), function(x) ok(x); x.left = io.open("/tmp/deskclock-picture-upright.png") ~= nil end })
eq(D.account.upright_key, nil, "disconnect: no upright key"); eq(D.account.upright_id, nil, "disconnect: no upright id"); eq(D.store.deskclock.myday_upright_picture, nil, "disconnect: no upright day"); eq(D.store.deskclock.myday_upright_picture_is, nil, "disconnect: no upright record"); eq(D.left, false, "disconnect: no upright picture left")

-- ---- the upright screen: a second entry on the same server, for the Kindle upright
local PAIRED = { plan = OLD.plan, paired = true }
local UPSET = { trmnl_on = true, myday_picture = MON, myday_checks = { day = MON, checks = 1, last = at("12:15"), ok_at = at("12:15"), fails = 0 } }
local function upright(name, o) o.net = o.net or PAIRED; o.settings = o.settings or UPSET
    return menu(name, o, { at("12:21"), function(x) x.was = label(x, "Upright screen"); tap("Upright screen")(x) end }, { at("12:21:10"), function(x) if x.dialog then look(x) end end }, { at("12:27"), function(x) x.now = label(x, "Upright screen") end }) end
D = upright("upright screen", { connect = { setup = GOOD, picture = PICTURE } })
eq(D.online[1].what .. " " .. tostring(D.online[1].key) .. " " .. D.online[1].id .. " " .. D.online[1].server, "setup nil AA:BB:CC:00:11:23 http://old.example", "upright screen: asks the same server, as a second device")
eq(D.online[2].what .. " " .. D.online[2].key .. " " .. D.online[2].id, "picture " .. KEY .. " AA:BB:CC:00:11:23", "upright screen: tries what it got")
eq(D.account.upright_key, KEY, "upright screen: saved"); eq(D.account.upright_id, "AA:BB:CC:00:11:23", "upright screen: with its id"); eq(D.account.key .. " " .. tostring(D.account.id) .. " " .. tostring(D.account.paired), "OLD nil true", "upright screen: the first device stays as it was")
s = D.store.deskclock; eq(s.myday_upright_picture, MON, "upright screen: its picture is today's upright one"); eq(s.myday_upright_picture_is and s.myday_upright_picture_is.name, "p-1.png", "upright screen: known by name"); eq(D.files.pictures["/tmp/deskclock-picture-upright.png"] ~= nil, true, "upright screen: in its own file"); eq(s.myday_picture, MON, "upright screen: the sideways one stays")
eq(s.myday_checks.ok_at, at("12:15"), "upright screen: no sync of the list")
eq(D.was .. " | " .. D.now, "Upright screen: none | Upright screen: set", "upright screen: the menu knows"); eq(D.message, "Connected to old.example for upright.\n\nIt shows with the Kindle upright.", "upright screen: says so")
-- what it says, and whether anything was saved
local LATER = "Connected to old.example for upright.\n\nIts screen didn't come yet. The clock asks again at its next check with the Kindle upright."
local NOT = "old.example didn't connect the upright screen. Nothing was changed."
local KNOWN = function() return { ok = false, final = true, no_key = true, why = "type it here" } end
for _, c in ipairs({
    { "stands upright", { upright = true, connect = { setup = GOOD, picture = PICTURE } }, KEY, "Connected to old.example for upright." },
    { "switched off", { settings = { trmnl_on = false, myday_checks = UPSET.myday_checks }, connect = { setup = GOOD, picture = PICTURE } }, KEY, "Connected to old.example for upright.\n\nTo see your TRMNL screen, tap Show TRMNL screen." },
    { "no place for the clock", { net = { plan = OLD.plan, no_box = true }, connect = { setup = GOOD, picture = PICTURE } }, KEY, "Connected to old.example for upright.\n\nThat screen has no place for the clock yet, so upright you see only the clock." },
    { "no screen yet", { connect = { setup = GOOD, picture = function() return { ok = false, accepted = true, no_screen = true, why = "no link" } end } }, KEY, "Connected to old.example for upright.\n\nIt has no upright screen yet. Add one to that device's playlist there." },
    { "the picture fails", { connect = { setup = GOOD, picture = function() return nil, "the server can't be reached" end } }, KEY, LATER },
    { "the picture fails, switched off", { settings = { trmnl_on = false, myday_checks = UPSET.myday_checks }, connect = { setup = GOOD } }, KEY, "Connected to old.example for upright.\n\nIts screen didn't come yet. To see your TRMNL screen, tap Show TRMNL screen." },
    { "the picture refused", { connect = { setup = GOOD, picture = UNKNOWN } }, nil, NOT, true },
    { "a broken key", { connect = { setup = function() return { ok = false, final = true, bad_key = true, why = "no usable key" } end } }, nil, NOT },
    { "moved meanwhile", { connect = { setup = function(x) x.account.server = "http://new.example"; return GOOD() end, picture = PICTURE } }, nil, "Couldn't connect to old.example: the clock isn't connected to it any more.\n\nNothing was changed." },
    { "disconnected meanwhile", { connect = { setup = function(x) x.account = nil; return GOOD() end, picture = PICTURE } }, nil, "Couldn't connect to old.example: the clock isn't connected to it any more.\n\nNothing was changed." },
    { "can't save", { cant_save = true, connect = { setup = GOOD, picture = PICTURE } }, nil, "Couldn't connect to old.example: the account file can't be saved.\n\nNothing was changed." },
    { "the server gives none", { connect = { setup = KNOWN } }, nil, "old.example didn't connect the upright screen. If it lists an old one for this Kindle, delete that there and try again." },
    { "the same as the first", { connect = { setup = function() return { ok = true, body = "OLD" } end, picture = PICTURE } }, nil, "Couldn't connect to old.example: it doesn't tell the upright screen from the first one.\n\nNothing was changed." },
    { "never registered", { connect = { setup = UNKNOWN } }, nil, "Couldn't connect to old.example: the server doesn't know this Kindle yet.\n\nNothing was changed." },
    { "no Wi-Fi", { offline = true, connect = { setup = GOOD } }, nil, "Couldn't connect to Wi-Fi. Connect in KOReader's or the Kindle's Wi-Fi settings, then try again." },
}) do D = upright("upright screen, " .. c[1], c[2]); eq(D.account and D.account.upright_key, c[3], c[1] .. ": saved or not"); eq(D.message, c[4], c[1] .. ": what it says"); if not c[3] and not c[5] then eq(D.writes, nil, c[1] .. ": nothing changed") end
    if c[5] then eq(D.account.upright_id, nil, c[1] .. ": its id too"); eq(D.now, "Upright screen: none", c[1] .. ": the menu"); eq(D.account.key, "OLD", c[1] .. ": the first one stays") end end
-- while it waits: the second address, and no way to type a key, which would be the first device's
D = upright("upright screen, waiting", { connect = { setup = UNKNOWN } }); has(D.title, "AA:BB:CC:00:11:23", "waiting for upright: the second address"); eq(D.title:find("AA:BB:CC:00:11:22", 1, true), nil, "waiting for upright: not the first"); eq(#D.dialog.buttons[1], 1, "waiting for upright: only Cancel")
D = upright("upright screen, an address by hand", { net = { plan = OLD.plan, id = "00:11:22:33:44:55" }, connect = { setup = GOOD, picture = PICTURE } }); eq(D.account.upright_id, "02:11:22:33:44:55", "upright screen: made from the address in use"); eq(D.account.id, "00:11:22:33:44:55", "which stays")
D = upright("upright screen, no address in the file", { net = { plan = OLD.plan, id = "my clock" }, connect = { setup = GOOD, picture = PICTURE } }); eq(D.account.upright_id, "AA:BB:CC:00:11:23", "no address in the file: made from the Kindle's own")
D = upright("upright screen, an older upright picture", { settings = { myday_checks = UPSET.myday_checks, myday_upright_picture = MON, myday_upright_picture_is = UPDAY.myday_upright_picture_is }, net = { no_plan = true }, connect = { setup = GOOD } }); eq(D.store.deskclock.myday_upright_picture, nil, "an older upright picture: not this one's"); eq(D.store.deskclock.myday_upright_picture_is, nil, "an older upright picture: nor its record"); eq(D.store.deskclock.myday_checks.ok_at, at("12:15"), "no picture: no sync")
D = upright("upright screen, no list", { net = { no_plan = true }, connect = { setup = GOOD, picture = PICTURE } }); eq(hm(D.store.deskclock.myday_checks.ok_at), "12:21", "no list: the picture is all a sync gets, so it is one")
-- closed once the key is there (it came at 12:21:04): the screen stays, and it says so; before that, nothing does
for name, c in pairs({ cancelled = { "12:21:06", function(x) x.tap("Cancel") end, KEY }, ["box closed"] = { "12:21:06", function(x) package.loaded["ui/uimanager"]:close(x.dialog) end, KEY }, ["cancelled early"] = { "12:21:02", function(x) x.tap("Cancel") end }, ["power button"] = { "12:21:06", plugin("onSuspend"), KEY, true } }) do
    D = menu("upright screen, " .. name, { net = PAIRED, settings = UPSET, connect = { setup = GOOD, picture = PICTURE } }, { at("12:21"), tap("Upright screen") }, { at(c[1]), function(x) x.seen = x.child; c[2](x) end })
    eq(D.seen, c[3] and "picture" or "setup", name .. ": what was under way"); eq(D.account.upright_key, c[3], name .. ": saved or not"); eq(D.message, c[3] and not c[4] and LATER or nil, name .. ": what it says"); eq(D.open(D.dialog), false, name .. ": no box left") end
-- Wi-Fi takes its time: it still goes to the server it was tapped for, or nowhere
for name, c in pairs({ ["another server typed"] = { function(x) x.store.deskclock.trmnl_server = "http://new.example" end, KEY }, ["an upright screen meanwhile"] = { function(x) x.account.upright_key = "UP" end, nil, "UP" }, ["another key meanwhile"] = { function(x) x.account.key = "TYPEDkey" end }, ["another connection meanwhile"] = { function(x) x.account = { server = "http://new.example", key = "OLD" } end }, ["disconnected meanwhile"] = { function(x) x.account = nil end } }) do
    local o = { net = PAIRED, settings = UPSET, offline = true, connect = { setup = GOOD, picture = PICTURE } }
    D = menu("upright, Wi-Fi late, " .. name, o, { at("12:21"), tap("Upright screen") }, { at("12:21:02"), function(x) c[1](x); o.offline = false end }, { at("12:21:05"), function(x) x.title = x.dialog and x.dialog.title end })
    eq(D.account and D.account.upright_key, c[2] or c[3], "Wi-Fi late, " .. name .. ": connected or not"); for _, q in ipairs(D.online) do eq(c[2] and q.server, "http://old.example", "Wi-Fi late, " .. name .. ": where it went") end
    if c[2] then eq(D.title, "Connecting to old.example…", "Wi-Fi late, " .. name .. ": and says so"); eq(D.store.deskclock.trmnl_server, "http://new.example", "Wi-Fi late: what was typed stays") else eq(D.message, "The clock's connection changed meanwhile, so nothing was sent.", "Wi-Fi late, " .. name .. ": says so") end end
for name, c in pairs({ ["not connected"] = { {}, false }, connected = { { net = PAIRED }, true }, ["another server typed"] = { { net = PAIRED, settings = { trmnl_server = "http://new.example" } }, false } }) do
    D = menu("upright screen offered, " .. name, c[1], { at("12:21"), function(x) x.can = item(x, "Upright screen").enabled_func() end }); eq(D.can, c[2], "upright screen offered: " .. name) end
D = menu("upright screen removed", { net = UPNET, settings = { myday_picture = MON, myday_upright_picture = MON, myday_upright_picture_is = UPDAY.myday_upright_picture_is } }, { at("12:21"), function(x) up_file(x); tap("Upright screen")(x) end }, { at("12:21:10"), function(x) x.first = x.account.upright_key; ok(x); x.left = io.open("/tmp/deskclock-picture-upright.png") ~= nil; x.now = label(x, "Upright screen") end })
eq(D.text, "Remove the upright screen?\n\nIts device stays on old.example.", "upright screen removed: in words"); eq(D.first, "UP", "upright screen removed: asks first"); eq(D.account.upright_key, nil, "upright screen removed"); eq(D.account.upright_id, nil, "upright screen removed: its id"); eq(D.account.key, "OLD", "upright screen removed: still connected"); eq(D.left, false, "upright screen removed: no picture left")
eq(D.store.deskclock.myday_upright_picture, nil, "upright screen removed: its day"); eq(D.store.deskclock.myday_upright_picture_is, nil, "upright screen removed: its record"); eq(D.store.deskclock.myday_picture, MON, "upright screen removed: the sideways one stays"); eq(D.now, "Upright screen: none", "upright screen removed: the menu knows")

-- ---- "Sync with TRMNL" without a plan's address
local function check(name, net, o) o = o or {}; o.net = net; net.no_plan = true; return menu(name, o, { at("12:21"), tap("Sync with TRMNL") }, { at("12:23"), function(x) x.l = label(x, "Sync with TRMNL") end }) end
D = check("check now", { picture = PICTURE, no_box = true }, { settings = { trmnl_on = true } }); eq(D.message, "Up to date. Your TRMNL screen has no space for the clock, so it isn't shown. The README shows how to add it. To see the screen without the clock, tick Show screens without the clock.", "check now: no box"); eq(count(D, "plan"), 0, "check now: no plan asked for"); eq(D.l, "Sync with TRMNL (last: 12:21)", "check now: that it worked"); eq(D.store.deskclock.myday_picture, MON, "check now: it's today's")
D = check("check now, no box, whole", { picture = PICTURE, no_box = true }, { settings = { trmnl_on = true, trmnl_whole = true } }); eq(D.message, "Up to date.", "check now: no box, and that's fine")
D = check("check now, with a box", { picture = PICTURE }, { settings = { trmnl_on = true } }); eq(D.message, "Up to date.", "check now: a box")
D = menu("check now, 12-hour", { start = at("13:20"), store = { twelve_hour_clock = true }, net = { picture = PICTURE, no_plan = true } }, { at("13:21"), tap("Sync with TRMNL") }, { at("13:23"), function(x) x.l = label(x, "Sync with TRMNL") end }); eq(D.l, "Sync with TRMNL (last: 1:21)", "check now: in 12 hours, too")
D = check("check now, off, a box", { picture = PICTURE }); eq(D.message, "Up to date. To see your TRMNL screen, tap Show TRMNL screen.", "check now, off: a box"); eq(D.store.deskclock.trmnl_on, nil, "check now, off: never switches it on by itself")
D = check("check now, off, no box", { picture = PICTURE, no_box = true }, { settings = { trmnl_on = false } }); eq(D.message, "Up to date. Your TRMNL screen has no space for the clock, so it isn't shown. The README shows how to add it. To see the screen without the clock, tick Show screens without the clock.", "check now, off: no box"); eq(D.store.deskclock.trmnl_on, false, "check now, off: stays off")
D = check("check now, no screen", { picture = function() return { ok = false, accepted = true, no_screen = true, why = "the server sent no picture link" } end }); eq(D.message, "old.example has no screen for this Kindle yet. Add one to its playlist there.", "check now: no screen yet")
D = check("check now, fails", {}); eq(D.message, "Couldn't get your TRMNL screen: no answer.", "check now: failed"); eq(D.l, "Sync with TRMNL", "check now: never worked")
D = check("check now, damaged", { picture = PICTURE, damaged = true }, { settings = { trmnl_on = true, myday_picture_is = { name = "p-0.png", bytes = 9 } } }); eq(D.message, "Couldn't get your TRMNL screen: the picture is damaged.", "check now: damaged"); eq(D.store.deskclock.myday_picture_is, nil, "check now, damaged: downloaded again next time")
D = check("check now, upright", { picture = PICTURE }, { upright = true, settings = { trmnl_on = true } }); eq(D.message, "Up to date. Turn the Kindle on its side to see your TRMNL screen.", "check now, upright: says which way"); eq(D.store.deskclock.myday_picture, MON, "check now, upright: no entry, so the sideways one"); eq(D.store.deskclock.myday_upright_picture, nil, "check now, upright: not the upright one")
D = check("check now, upright, own entry", { picture = PICTURE, upright_key = "UP" }, { upright = true, settings = { trmnl_on = true } }); eq(D.message, "Up to date.", "own entry: nothing to turn")
local last = D.online[#D.online]; eq(hm(last.t), "12:21", "own entry: the menu's download"); eq(last.key, "UP", "own entry: its key"); eq(last.path, "/tmp/deskclock-picture-upright.png", "own entry: its file"); eq(D.store.deskclock.myday_upright_picture, MON, "own entry: today's"); eq(D.store.deskclock.myday_upright_picture_is ~= nil, true, "own entry: known"); eq(D.store.deskclock.myday_picture, nil, "own entry: the sideways one untouched"); eq(D.store.deskclock.myday_picture_is, nil, "own entry: nor its record")
D = menu("check now, turned before the answer", { upright = true, settings = { trmnl_on = true }, net = { picture = PICTURE, upright_key = "UP", no_plan = true } }, { at("12:21"), tap("Sync with TRMNL") }, { at("12:21:02"), function(x) x.upright = false end })
eq(D.online[#D.online].key, "UP", "turned before the answer: asked upright"); eq(D.message, "Up to date.", "turned before the answer: still fine"); eq(D.store.deskclock.myday_upright_picture, MON, "turned before the answer: kept for upright")
D = check("check now, upright, wide", { picture = PICTURE, upright_key = "UP", wide = true }, { upright = true, settings = { trmnl_on = true } }); eq(D.message, "Couldn't get your TRMNL screen: the picture has the wrong size.", "own entry, wide: refused upright"); eq(D.store.deskclock.myday_upright_picture_is ~= nil, true, "own entry, wide: kept, not downloaded again"); eq(D.store.deskclock.myday_upright_picture, MON, "own entry, wide: stamped for today")
D = check("check now, sideways, own entry", { picture = PICTURE, upright_key = "UP" }, { settings = { trmnl_on = true } }); eq(hm(D.online[#D.online].t) .. " " .. D.online[#D.online].key, "12:21 OLD", "own entry, sideways: the main key"); eq(D.store.deskclock.myday_picture, MON, "own entry, sideways: today's"); eq(D.store.deskclock.myday_upright_picture, nil, "own entry, sideways: the upright one untouched")
-- one entry drawn either way (turn 0): the picture's shape picks its place, and what is said
local function shaped(shape) return function() return { ok = true, bytes = 9, body = "p-1.png", shape = shape } end end
D = check("check now, one entry, upright, tall", { picture = shaped("tall"), turn = 0 }, { upright = true, settings = { trmnl_on = true } }); eq(D.message, "Up to date.", "one entry, upright, tall: nothing to turn")
eq(D.online[#D.online].key, "OLD", "one entry: the one key"); eq(D.store.deskclock.myday_upright_picture, MON, "one entry, tall: today's upright"); eq(D.store.deskclock.myday_picture, nil, "one entry, tall: the sideways one untouched")
D = check("check now, one entry, upright, wide", { picture = shaped("wide"), turn = 0 }, { upright = true, settings = { trmnl_on = true } }); eq(D.message, "Up to date. Turn the Kindle on its side to see your TRMNL screen.", "one entry, upright, wide: says which way")
eq(D.store.deskclock.myday_picture, MON, "one entry, wide: kept for sideways"); eq(D.store.deskclock.myday_upright_picture, nil, "one entry, wide: not upright")
D = check("check now, one entry, sideways, tall", { picture = shaped("tall"), turn = 0 }, { settings = { trmnl_on = true } }); eq(D.message, "Up to date. Stand the Kindle upright to see your TRMNL screen.", "one entry, sideways, tall: says which way")
eq(D.store.deskclock.myday_upright_picture, MON, "one entry, sideways, tall: kept for upright"); eq(D.store.deskclock.myday_picture, nil, "one entry, sideways, tall: not sideways")
D = check("check now, one entry, sideways, wide", { picture = shaped("wide"), turn = 0 }, { settings = { trmnl_on = true } }); eq(D.message, "Up to date.", "one entry, sideways, wide: fine")
-- Connect keeps turn 0, and puts its test picture where its shape says
-- (A new key for the same server: turn 0 belongs to that server.)
local ONE = { plan = function() return plan() end, turn = 0 }
local function one_entry(o, name) o.net = ONE; return menu(name, o, { at("12:21"), tap("Type the API key") }, { at("12:21:10"), ok }, { at("12:21:30"), typed("TYPEDkey", "Connect") }) end
D = one_entry({ upright = true, connect = { setup = GOOD, picture = shaped("tall") } }, "connect, one entry, upright, tall")
eq(D.account and D.account.turn, 0, "connect, one entry: turn 0 kept"); eq(D.store.deskclock.myday_upright_picture, MON, "connect, one entry, tall: today's upright"); eq(D.store.deskclock.myday_picture, nil, "connect, one entry, tall: not sideways")
eq(D.message, "Connected to old.example.\n\nYour TRMNL screen shows all day, with the clock in it. At night you see only the clock.", "connect, one entry, upright, tall: nothing to turn")
D = one_entry({ connect = { setup = GOOD, picture = shaped("tall") } }, "connect, one entry, sideways, tall"); has(D.message, "It shows with the Kindle upright.", "connect, one entry, sideways, tall: says which way"); eq(D.store.deskclock.myday_upright_picture, MON, "connect, sideways, tall: for upright")
D = one_entry({ upright = true, connect = { setup = GOOD, picture = shaped("wide") } }, "connect, one entry, upright, wide"); has(D.message, "It shows with the Kindle on its side.", "connect, one entry, upright, wide: says which way"); eq(D.store.deskclock.myday_picture, MON, "connect, upright, wide: for sideways")
D = one_entry({ connect = { setup = GOOD, picture = shaped("wide") } }, "connect, one entry, sideways, wide"); eq(D.message:find("It shows with", 1, true), nil, "connect, one entry, sideways, wide: nothing to turn: " .. D.message)
-- turn 0 belongs to its server: Connect to another one drops it, the same one keeps it
D = menu("replace, turn 0", { net = { plan = OLD.plan, turn = 0 }, settings = { trmnl_server = "http://new.example" }, connect = { setup = GOOD, picture = shaped("tall") } }, CONNECT, { at("12:21:30"), ok })
eq(D.account.key, KEY, "replace, turn 0: connected"); eq(D.account.turn, nil, "replace, turn 0: the other server's promise goes"); eq(D.store.deskclock.myday_picture, MON, "replace, turn 0: the picture is sideways, turned as usual"); eq(D.store.deskclock.myday_upright_picture, nil, "replace, turn 0: not upright")
D = menu("type a key, same server, turn 0", { net = { plan = OLD.plan, turn = 0 }, connect = { picture = shaped("tall") } }, TYPE, { at("12:21:10"), ok }, { at("12:21:30"), typed("TYPEDkey", "Connect") })
eq(D.account.key, "TYPEDkey", "same server, turn 0: the new key"); eq(D.account.turn, 0, "same server: turn 0 stays")
D = menu("disconnect, turn 0", { net = { plan = OLD.plan, turn = 0 } }, { at("12:21"), tap("Disconnect") }, { at("12:21:10"), ok })
eq(D.account.plan ~= nil, true, "disconnect, turn 0: the plan stays"); eq(D.account.turn, nil, "disconnect, turn 0: turn 0 goes")
-- Disconnect removes a picture left aside
D = menu("disconnect, a picture left aside", { net = OLD }, { at("12:21"), function(x) local f = assert(io.open("/tmp/deskclock-picture-new.png", "wb")); f:write("x"); f:close(); tap("Disconnect")(x) end }, { at("12:21:10"), function(x) ok(x); x.left = io.open("/tmp/deskclock-picture-new.png") ~= nil end })
eq(D.left, false, "disconnect: no picture left aside")
D = menu("the checkbox, with a list's hours", { plan = TODAY }, { at("12:21"), tap("Show TRMNL screen: when your list says") }); eq(D.message, "Your list says when the TRMNL screen shows. Change it there.", "by the list: says where to change it")

-- ---- connected, and then the clock: the whole way
D = menu("all the way", { hours = 12.5, connect = { setup = from_try(2, UNKNOWN), picture = PICTURE } }, CONNECT, { at("12:30"), function(x) x.ctl:start() end })
local times, shown = {}, nil
for _, x in ipairs(D.online) do if x.what == "picture" then times[#times + 1] = hm(x.t) end end
for _, f in ipairs(D.frames) do if f.t <= at("18:10") then shown = f end end
eq(table.concat(times, " "), "12:21 12:30 13:00 14:00 15:00 16:00 17:00 18:00 19:00 20:00 21:00 22:00 23:00", "all the way: the test picture, then hourly until the quiet hours"); eq(shown.view and shown.view.picture ~= nil, true, "all the way: shown"); eq(D.shown_of, KEY, "all the way: it's the new device's")

Sim.clean()
print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
