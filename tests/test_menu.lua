-- The Desk clock menu as a whole: every entry and its place, and what became of
-- the settings that are gone (main.lua on a pretend Kindle, sim.lua).
-- Run: cd tests && TZ=UTC luajit test_menu.lua
package.path = "./?.lua;../?.lua;" .. package.path
local F = require("myday_fixture")
local Sim = require("sim")
local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else fail = fail + 1; print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b))) end
end
local function at(hm) return F.at("2026-12-14", hm) end
local function dump(v)
    if type(v) ~= "table" then return type(v) == "string" and ("%q"):format(v) or tostring(v) end
    local t = {}; for k, x in pairs(v) do t[#t + 1] = ("[%s]=%s"):format(type(k) == "string" and ("%q"):format(k) or k, dump(x)) end
    return "{" .. table.concat(t, ",") .. "}"
end
local function plan(change) local t = F.base(); if change then change(t) end; return dump(t) end
local function run(o) o.start, o.hours = o.start or at("12:20"), o.hours or 0.05; local D = Sim.run(o); eq(#D.errors, 0, o.name .. ": no errors " .. tostring(D.errors[1])); return D end

local function text(it) return it.text or it.text_func() end
local function tree(list, depth, out)
    out = out or {}
    for _, it in ipairs(list) do
        out[#out + 1] = ("  "):rep(depth or 0) .. text(it) .. (it.checked_func and " [" .. (it.checked_func() and "x" or " ") .. "]" or "")
        if it.sub_item_table then tree(it.sub_item_table, (depth or 0) + 1, out) end
    end
    return out
end
local function same(D, want, msg)
    local got = tree(D.menu()); local n = 0
    for line in want:gmatch("[^\n]+") do n = n + 1; eq(got[n], line, msg .. ", line " .. n) end
    eq(#got, n, msg .. ": as many entries")
end
local function find(list, name) for _, it in ipairs(list) do if text(it):find(name, 1, true) == 1 then return it end end end

local TOP = [[
Start desk clock
Use as lock screen [ ]
]]
local LOOK = [[
Clock face: Classic
Font: face default
Show the date [ ]
Show the battery [ ]
]]
local REST = [[
Weather and sun
  Find my location automatically [ ]
  Location: not set (look up now)
  Show the weather [ ]
  Temperature in °F [ ]
Quiet at night: 0:00 to 7:00
  From: 0:00
  To: 7:00
More
  Turn the frontlight off while running [ ]
  Charge limit: install Smart charge limit
  Icon in the top bar [x]
  Deep sleep between minutes [x]
  Keep a battery log [ ]
  Clear battery log
]]
same(run{ name = "new", plan = false }, TOP .. LOOK .. [[
TRMNL: not connected
  Connect
  Show TRMNL screen [ ]
  Show screens without the clock [ ]
  Sync with TRMNL
  Advanced
    Type the API key
    Server: trmnl.com
    Plugin ID: none
    Upright screen: none
]] .. REST, "a new Kindle")
-- the lines between the sections, and a page is enough (KOReader shows ten entries)
local function lines(list) local t = {}; for _, it in ipairs(list) do if it.separator then t[#t + 1] = text(it) end end; return table.concat(t, "|") end
local sections = run{ name = "sections", plan = false }; local top = sections.menu()
eq(lines(top), "Use as lock screen|Show the battery", "the sections"); eq(#top, 10, "one page"); eq(lines(find(top, "More").sub_item_table), "Icon in the top bar", "More: what one rarely changes is under a line")
-- the icon in the top bar: a switch (what it does: test_topbar.lua)
local icon = find(find(top, "More").sub_item_table, "Icon in the top bar")
icon.callback(); eq(icon.checked_func(), false, "the icon: off"); eq(sections.store.deskclock.top_icon, false, "the icon: kept"); eq(sections.message, "Next time you open the menu, Desk clock is under Tools.", "the icon: says where to")
icon.callback(); eq(icon.checked_func(), true, "the icon: on again"); eq(sections.message, "Next time you open the menu, Desk clock has an icon in the top bar.", "the icon: says so")
local whole = run{ name = "whole screens", plan = false }; local it = find(find(whole.menu(), "TRMNL").sub_item_table, "Show screens without")
eq(it.checked_func(), false, "whole screens: off unless the user wants it"); it.callback(); eq(it.checked_func(), true, "whole screens: ticked"); eq(whole.store.deskclock.trmnl_whole, true, "whole screens: kept"); it.callback(); eq(whole.store.deskclock.trmnl_whole, nil, "whole screens: off again")
local net = { plan = function() return plan() end }
local D = run{ name = "connected", plan = plan(), net = net, settings = { trmnl_on = true, myday_checks = { day = "2026-12-14", checks = 1, last = at("12:10"), ok_at = at("12:10"), fails = 0 } } }
local t = find(D.menu(), "TRMNL"); eq(text(t), "TRMNL: connected", "connected: the menu")
eq(text(t.sub_item_table[1]), "Disconnect", "connected: can disconnect"); eq(text(t.sub_item_table[2]), "Show TRMNL screen", "connected: the screen"); eq(t.sub_item_table[2].checked_func(), true, "connected: on"); eq(D.when(function() return text(find(t.sub_item_table, "Sync with TRMNL")) end), "Sync with TRMNL (last: 12:10)", "connected: the last check")
eq(text(find(find(t.sub_item_table, "Advanced").sub_item_table, "Plugin ID")), "Plugin ID: set", "connected: the plugin")
-- another server was typed: that takes a new Connect
D.store.deskclock.trmnl_server = "http://10.0.0.9:4567"; eq(text(t.sub_item_table[1]), "Connect", "another server: connect again")
-- a list that says itself when to show the screen: the hours here don't count, and the menu says so
local function screen_line(name, change, o)
    o = o or {}
    local start = o.start or at("12:20")
    local x = run{ name = name, start = start, plan = plan(change), settings = o.settings,
        at = { { start + 60, function(x)
            local it = find(x.menu(), "TRMNL").sub_item_table[2]
            x.said = text(it) .. (it.checked_func and " [" .. (it.checked_func() and "x" or " ") .. "]" or "")
            if o.tap then x.message = nil; it.callback(); x.tapped = tostring(x.message) .. " " .. tostring(x.store.deskclock.trmnl_on) end
        end } } }
    return x.said, x.tapped
end
local BY_LIST, ON = "Show TRMNL screen: when your list says", { trmnl_on = true }
local function grid_on(date) return function(p) p.dates[date] = { grid = { { from = "18:00", to = "19:00" } } } end end
local function every_day(p) p.grid = { { from = "18:00", to = "19:00" } } end
eq(screen_line("list's hours", every_day), BY_LIST, "the list's hours: no checkbox")
eq(screen_line("list's hours, on too", every_day, { settings = ON }), BY_LIST, "the list's hours go before the switch here")
eq(screen_line("list's hours today", grid_on("2026-12-14"), { settings = ON }), BY_LIST, "the list's hours for today")
eq(screen_line("list's hours tomorrow", grid_on("2026-12-15"), { settings = ON }), "Show TRMNL screen [x]", "the list's hours for another day: today the switch here counts")
eq(screen_line("list's hours tomorrow, off", grid_on("2026-12-15")), "Show TRMNL screen [ ]", "the list's hours for another day, off here")
eq(screen_line("no hours at all", function(p) p.grid = {} end, { settings = ON }), BY_LIST, "a list that says never goes first, too")
local night = F.at("2026-12-15", "00:30")   -- a day ends at 4 am
eq(screen_line("after midnight", grid_on("2026-12-14"), { start = night, settings = ON }), BY_LIST, "after midnight it is still the day before")
eq(screen_line("after midnight, next day", grid_on("2026-12-15"), { start = night, settings = ON }), "Show TRMNL screen [x]", "after midnight the next day's hours don't count yet")
local _, tapped = screen_line("the list's, tapped", every_day, { tap = true }); eq(tapped, "Your list says when the TRMNL screen shows. Change it there. nil", "the list's: a tap says where to change it, and changes nothing")
-- a mistake in the list is said at the top, and why under Sync with TRMNL
D = run{ name = "mistake", plan = plan(function(p) p.items.lunch.at = "25:00" end) }
t = find(D.menu(), "TRMNL"); eq(text(t), "TRMNL: your list has a mistake", "mistake: the menu"); find(t.sub_item_table, "Sync with TRMNL").callback(); eq(D.message:find("lunch", 1, true) ~= nil, true, "mistake: which: " .. D.message)
-- connected, but the list is a file of one's own: "Sync with TRMNL" tells about it, too
D = run{ name = "mistake, own file", hours = 0.2, plan = plan(function(p) p.items.lunch.at = "25:00" end), net = { no_plan = true, picture = function() return true end }, at = {
    { at("12:21"), function(x) x.ctl:stop() end }, { at("12:22"), function(x) x.message = nil; find(find(x.menu(), "TRMNL").sub_item_table, "Sync with TRMNL").callback() end } },
    before = function(m) m.deskclock_location = { online = function() return true end, stale = function() return false end } end }
eq(D.message:find("Your TRMNL screen is up to date.", 1, true) ~= nil and D.message:find("lunch", 1, true) ~= nil, true, "own file: both: " .. D.message)
-- and when it can't go online, or the server doesn't answer, too
local function tapped(name, o)
    o.name, o.hours, o.plan = name, 0.2, plan(function(p) p.items.lunch.at = "25:00" end)
    o.at = { { at("12:21"), function(x) x.ctl:stop() end }, { at("12:22"), function(x) x.message = nil; if o.first then o.first(x) end; find(find(x.menu(), "TRMNL").sub_item_table, "Sync with TRMNL").callback() end } }
    o.before = function(m) m.deskclock_location = { online = function() return not o.offline end, stale = function() return false end }; m.deskclock_wifi.ask = function() return true end end
    local x = run(o); return (x.message or ""):gsub("\n", " ")
end
for _, c in ipairs({ { "Wi-Fi off", { offline = true, wifi = 0, net = net }, "Turn on Wi-Fi first." }, { "no network", { offline = true, net = {} }, "Couldn't connect to Wi-Fi." }, { "no answer", { net = {} }, "Couldn't get your list: " } }) do
    local said = tapped("mistake, " .. c[1], c[2]); eq(said:find(c[3], 1, true), 1, c[1] .. ": " .. said); eq(said:find("Your list has a mistake: .*lunch") ~= nil, true, c[1] .. ": and the mistake: " .. said)
end
local said = tapped("mistake, refused", { net = { plan = function() return plan(function(p) p.items.tea.at = "x" end) end } }); eq(said:find("tea", 1, true) ~= nil and not said:find("Your list has a mistake", 1, true), true, "a refused list: said once: " .. said)
said = tapped("both files wrong", { first = function(x) local f = assert(io.open(x.dir .. "/deskclock-account.json", "wb")); f:write("{}"); f:close() end }); eq(said:find("lunch", 1, true) ~= nil and said:find("account file", 1, true) ~= nil, true, "both files wrong: both said: " .. said)
-- not a Kindle: no TRMNL, just the list
D = run{ name = "not a Kindle", not_kindle = true, plan = plan() }
eq(find(D.menu(), "TRMNL"), nil, "not a Kindle: no TRMNL"); eq(text(D.menu()[7]):find("What's next", 1, true), 1, "not a Kindle: the list in TRMNL's place"); t = find(D.menu(), "What's next"); eq(text(t), "What's next: 6 items", "not a Kindle: the list"); eq(table.concat(tree(t.sub_item_table), "|"), "About your list", "not a Kindle: its entries")
t.sub_item_table[1].callback(); eq(D.message:find(D.dir .. "/deskclock-plan.json", 1, true) ~= nil, true, "not a Kindle: says where the file is")

-- a clock started by hand: only a Kindle keeps a timer for it (to say it is in use)
for _, c in ipairs({ { "a Kindle", false, 1 }, { "not a Kindle", true, 0 } }) do
    D = run{ name = "by hand, " .. c[1], not_kindle = c[2], idle = true, plan = false, hours = 0.01 }
    D.store.deskclock.idle_clock = false   -- "idle" only so that the plugin is set up; the setting itself is off
    D.start(); table.remove(D.q).f()
    local n = 0; for _, t in ipairs(D.q) do if t.f == D.plugin.idle_task then n = n + 1 end end
    eq(n, c[3], c[1] .. ": timers after starting by hand")
end

-- settings that are gone: an old one changes nothing
D = run{ name = "old settings", plan = plan(function(p) p.look = { face = "words" }; p.items.run.remind.alert = { flash = 2 } end), start = at("17:45:20"), hours = 0.2,
    settings = { my_day = false, myday_look = false, myday_flash = false, myday_blink = false, wifi_off = true, thin_night = true, pause_apps = true, pause_list = { "x" }, airplane = true } }
eq(D.frames[#D.frames].face, "words", "old settings: the list chooses the face"); eq(D.inverted, 2, "old settings: a reminder flashes"); eq(D.switched, nil, "old settings: Wi-Fi is never switched")
for _, k in ipairs({ "my_day", "myday_look", "myday_flash", "myday_blink", "wifi_off", "thin_night", "pause_apps", "pause_list", "airplane" }) do eq(D.store.deskclock[k], nil, "old settings: forgotten: " .. k) end
D = run{ name = "night", plan = false, start = at("02:00:20"), hours = 1, settings = { thin_night = true } }; eq(#D.wakes > 55, true, "night: every minute: " .. #D.wakes)

Sim.clean()
print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
