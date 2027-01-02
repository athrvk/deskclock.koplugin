-- My day going online, and the clock in a TRMNL screen: the real main.lua on a
-- pretend Kindle with a pretend server (sim.lua).
-- Run: cd tests && TZ=UTC luajit test_myday_online.lua
package.path = "./?.lua;../?.lua;" .. package.path
local F = require("myday_fixture")
local Sim = require("sim")
local MON = "2026-12-14"
local function at(hm, date) return F.at(date or MON, hm) end

local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else
        fail = fail + 1
        print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b)))
    end
end
-- A table as Lua text: what the pretend plan file holds.
local function dump(v)
    if type(v) ~= "table" then return type(v) == "string" and ("%q"):format(v) or tostring(v) end
    local t = {}
    for k, x in pairs(v) do t[#t + 1] = ("[%s]=%s"):format(type(k) == "string" and ("%q"):format(k) or k, dump(x)) end
    return "{" .. table.concat(t, ",") .. "}"
end
local function plan(change) local t = F.base(); if change then change(t) end; return dump(t) end
local function run(o)
    if o.plan == nil then o.plan = plan() end
    o.settings = o.settings or {}
    -- Opened after the morning's check, unless the test says otherwise (missed).
    if not o.store and not o.missed and o.start >= at("12:00") then
        o.settings.myday_checks = { day = MON, checks = 1, last = at("07:50"), fails = 0, ok_at = at("07:50") }
    end
    local D = Sim.run(o)
    local n = (o.name or "run") .. ": "
    if not o.errors then eq(#D.errors, 0, n .. "no errors " .. tostring(D.errors[1])) end
    eq(D.slept_busy, nil, n .. "never asleep with a download running"); eq(D.child, nil, n .. "no download left")
    eq(D.switched, nil, n .. "no Wi-Fi switch turned")
    return D
end
local function hm(t) return t and os.date("%H:%M", t) end
-- when it downloaded plans ("what" = "picture": pictures)
local function asked(D, what)
    local t = {}; for _, x in ipairs(D.online) do if x.what == (what or "plan") then t[#t + 1] = hm(x.t) end end
    return table.concat(t, " ")
end
local function frame(D, t) local last; for _, f in ipairs(D.frames) do if f.t <= t then last = f end end return last end
local function line(D, t) local v = frame(D, t).view; return v and v.line and v.line.label or "" end
local function same() return plan() end   -- a server whose plan never changes

-- a day with the usual times
local D = run{ name = "day", start = at("07:40"), hours = 15, net = { plan = same } }
eq(asked(D), "07:50 12:30 16:50 20:30", "four checks"); eq(D.active, true, "still running")
eq(#D.wakes > 800, true, "deep sleep between the checks: " .. #D.wakes); eq(D.store.deskclock.myday_checks.fails, 0, "all worked")
eq(line(D, at("12:30:30")), "Lunch", "the clock goes on during a check")

eq(D.online[1].on_disk, at("07:50"), "remembered on disk before anything goes out: a crash in a check doesn't repeat it"); eq(D.flushes, 4, "once for each check")

-- a new plan
D = run{ name = "new plan", start = at("12:20"), hours = 1, net = { plan = function() return plan(function(t) t.items.lunch.at = "13:10"; t.items.lunch.text = "Late lunch" end) end } }
eq(line(D, at("12:29:30")), "Lunch", "before the check"); eq(line(D, at("12:31")), "Late lunch", "after it, without waiting for the next minute"); eq(D.saves > 0, true, "saved")
-- the plan moves its own next check
D = run{ name = "own times", start = at("12:20"), hours = 3, net = { plan = function() return plan(function(t) t.fetch = { "12:30", "14:15" } end) end } }
eq(asked(D), "12:30 14:15", "the new plan's times count at once")

-- missed while the clock was closed, and then not twice
D = run{ name = "late", missed = true, start = at("13:05"), hours = 1, net = { plan = same } }; eq(asked(D), "13:05", "made up for when the clock opens")
D = run{ name = "opened again", store = D.store, files = D.files, plan = false, start = at("14:10"), hours = 1, net = { plan = same } }; eq(asked(D), "", "once, also over a restart")
-- without any plan yet
D = run{ name = "first plan", plan = false, start = at("12:29"), hours = 0.1, net = { plan = same } }; eq(line(D, at("12:31")), "Lunch", "the first plan comes from the server")

-- failures
D = run{ name = "server down", start = at("12:20"), hours = 5, net = {} }
eq(asked(D), "12:30 12:30 12:30 12:35 12:35 12:35 16:50 16:50 16:50 16:55 16:55 16:55", "3 downloads, 5 minutes later again, then the next time"); eq(D.store.deskclock.myday_checks.fails, 4, "counted")
D = run{ name = "no network", start = at("12:20"), hours = 1, net = { plan = same, connect = 1e9 } }; eq(asked(D), "", "no connection: no download"); eq(#D.wakes > 50, true, "and it sleeps")
local wrong = plan(function(t) t.items.lunch.at = "1 pm" end)
D = run{ name = "bad plan", start = at("12:20"), hours = 1, net = { plan = function() return wrong end } }
eq(line(D, at("12:31")), "New list has a mistake", "says so"); eq(asked(D), "12:30 12:35", "a refused plan isn't downloaded 3 times"); eq(line(D, at("12:42")), "Lunch", "for 10 minutes; the last good plan stays")
-- Wi-Fi as it was: the clock never switches it
D = run{ name = "wifi was off", start = at("12:20"), hours = 1, wifi = 0, net = { plan = same }, at = { { at("13:00"), function(x) x.ctl:stop() end } } }
eq(asked(D), "", "Wi-Fi was off: never goes online"); eq(D.wifi, 0, "and stays off")
D = run{ name = "wifi on", start = at("12:20"), hours = 1, net = { plan = same }, at = { { at("12:25:30"), function(x) x.state_wifi = x.state.wifi end }, { at("13:00"), function(x) x.ctl:stop() end } } }
eq(asked(D), "12:30", "Wi-Fi on: checks"); eq(D.state_wifi, nil, "nothing for a crash to put back"); eq(#D.wakes > 30, true, "and it sleeps between the minutes")
D = run{ name = "not set up", start = at("12:20"), hours = 1 }; eq(D.wifi, 1, "not set up: Wi-Fi is left alone"); eq(asked(D), "", "not set up: no checks")
-- The Kindle gives its network up while the clock sleeps (2026-12-14)
local function asks(D) local t = {}; for _, x in ipairs(D.asks) do t[#t + 1] = hm(x) end return table.concat(t, " ") end
D = run{ name = "Kindle gives up", gives_up = true, start = at("12:20"), hours = 5, net = { plan = same } }
eq(asked(D), "12:30 16:50", "asks the Kindle to connect, and every check works"); eq(asks(D), "12:30 16:50", "once per check, and never in between"); eq(D.switched, nil, "without switching Wi-Fi"); eq(#D.wakes > 200, true, "and it sleeps between the minutes")
D = run{ name = "gives up, no network", gives_up = true, no_network = true, start = at("12:20"), hours = 1, net = { plan = same } }
eq(asked(D), "", "no network: no download"); eq(asks(D), "12:30 12:30 12:35 12:35", "no network: two requests in each of two checks, no more"); eq(#D.wakes > 50, true, "no network: and it sleeps")
-- closing the clock: connected again, as before it started
local function closed(name, o, when)
    o.name, o.gives_up, o.start, o.hours = name, true, at("12:20"), 1
    o.at = { { at("12:24:30"), "press" }, { at("12:24:40"), function(x) x.was = x.linked(); x.ctl:stop() end }, { at("12:24:41"), function(x) if when then when(x) end end } }
    return run(o)
end
D = closed("closed, gave up", { net = { plan = same } }); eq(D.was, false, "(it had lost the connection)"); eq(D.linked(), true, "closed: connected again"); eq(#D.asks, 1, "closed: asked once")
D = closed("closed, not set up", {}); eq(D.linked(), true, "closed: also without going online itself"); eq(#D.asks, 1, "closed, not set up: asked once")
D = closed("closed, no network", { no_network = true, net = { plan = same } }); eq(#D.asks, 2, "closed, no network: twice, then it's left alone"); eq(D.asks[2] - D.asks[1] >= 10, true, "closed, no network: 10 s apart")
D = closed("closed, Wi-Fi was off", { wifi = 0, net = { plan = same } }); eq(#D.asks, 0, "closed: Wi-Fi that was off isn't asked for"); eq(D.wifi, 0, "closed: and stays off")
D = closed("closed, switched off since", { net = { plan = same } }, function(x) x.wifi = 0 end); eq(#D.asks, 0, "switched off right after closing: not asked for"); eq(D.wifi, 0, "and stays off")
D = closed("opened again at once", { no_network = true, net = { plan = same } }, function(x) x.start() end); eq(#D.asks, 4, "opened again at once: only the checks ask (12:30 and 12:35)"); eq(asks(D), "12:30 12:30 12:35 12:35", "opened again: when")
D = closed("opened again, closed before", { net = { plan = same } }, function(x) x.start(); x.at_start = #x.asks end); eq(D.at_start, 0, "(opened before the first request)"); eq(asks(D), "12:30", "opened again: the old request doesn't come")
D = closed("still says connected", { stale = 13, net = { plan = same } }); eq(#D.asks, 1, "closed while it still says connected: asked a little later")
-- KOReader itself is closed: no time for later
local function quit(name, o, how) o.name, o.gives_up, o.start, o.hours = name, true, at("12:20"), 0.2; o.net = { plan = same }; o.at = how; return run(o) end
D = quit("KOReader quits", {}, { { at("12:24:30"), "press" }, { at("12:24:40"), function(x) x.plugin:onExit(); x.now = #x.asks end } }); eq(D.now, 1, "KOReader quits: asked at once")
D = quit("KOReader restarts", {}, { { at("12:24:30"), "press" }, { at("12:24:40"), function(x) x.plugin:onRestart(); x.now = #x.asks end } }); eq(D.now, 1, "KOReader restarts: the same")
D = quit("quits after closing", {}, { { at("12:24:30"), "press" }, { at("12:24:40"), function(x) x.ctl:stop() end }, { at("12:24:41"), function(x) x.plugin:onExit(); x.now = #x.asks end } }); eq(D.now, 1, "KOReader quits just after the clock: asked at once")
D = quit("quits, Wi-Fi was off", { wifi = 0 }, { { at("12:24:30"), "press" }, { at("12:24:40"), function(x) x.plugin:onExit() end } }); eq(#D.asks, 0, "quits, Wi-Fi was off: not asked for")
-- closed in the middle of a check that has just asked: not again right away
D = run{ name = "closed while connecting", gives_up = true, no_network = true, start = at("12:20"), hours = 1, net = { plan = same }, at = { { at("12:30:05"), function(x) x.ctl:stop() end } } }
eq(D.asks[1] and D.asks[2] and D.asks[2] - D.asks[1] >= 10, true, "closed while connecting: the next request keeps its distance")
-- interrupted (connect = 10: the Kindle needs a moment to connect again)
D = run{ name = "closed in a check", start = at("12:20"), hours = 1, net = { plan = same, connect = 10 }, at = { { at("12:30:08"), function(x) x.ctl:stop() end } } }
eq(D.active, false, "closed"); eq(asked(D), "", "closed before the download")
D = run{ name = "opened after that", store = D.store, files = D.files, plan = false, start = at("12:40"), hours = 0.5, net = { plan = same } }; eq(asked(D), "12:40", "its second try")
D = run{ name = "closed after the plan came", start = at("12:20"), hours = 1, net = { plan = same, connect = 10, log = true, status = function() return "" end }, at = { { at("12:30:17"), function(x) x.seen, x.had = #x.online, x.child; x.ctl:stop() end } } }
eq(D.seen, 2, "(after the download)"); eq(D.had, "status", "(and before the check is over)"); eq(D.store.deskclock.myday_checks.again, nil, "the plan came before closing: no second try"); eq(hm(D.store.deskclock.myday_checks.ok_at), "12:30", "and that's when it last worked")
D = run{ name = "sleeps after the plan came", start = at("12:20"), hours = 1, net = { plan = same, connect = 10, log = true, status = function() return "" end }, at = { { at("12:30:17"), function(x) x.had = x.child; x.screen:onSuspend() end }, { at("12:45"), function(x) x.screen:onResume() end } } }
eq(asked(D), "12:30", "the same when the Kindle goes to sleep"); eq(D.had, "status", "(it was still busy)")
D = run{ name = "Kindle sleeps in a check", start = at("12:20"), hours = 1, net = { plan = same, connect = 10 }, at = {
    { at("12:30:14"), function(x) x.had = x.child; x.screen:onSuspend(); x.before = tostring(x.child) end }, { at("12:45"), function(x) x.screen:onResume() end } } }
eq(D.had, "plan", "(in the middle of the download)"); eq(D.before, "nil", "the download is stopped"); eq(D.active, true, "goes on after it"); eq(asked(D), "12:30 12:45", "and tries again")

-- telling the server how the Kindle is
local function told(D) local t = {}; for _, x in ipairs(D.online) do if x.what == "status" then t[#t + 1] = x end end return t end
D = run{ name = "log not asked for", start = at("12:20"), hours = 1, net = { plan = same } }; eq(#told(D), 0, "off unless the account file asks for it"); eq(D.store.deskclock.myday_unsent, nil, "and nothing is kept")
D = run{ name = "log", start = at("12:20"), hours = 5, net = { plan = same, status = function() return "" end, log = true } }
eq(asked(D, "status"), "12:30 16:50", "one line per check"); eq(told(D)[1].result.ok, true, "says the plan came"); eq(told(D)[1].unsent, nil, "no failures before"); eq(D.store.deskclock.myday_checks.fails, 0, "the checks worked")
D = run{ name = "failures are told later", start = at("12:20"), hours = 9, net = { log = true, status = function() return "" end, plan = function(x) if x.wall > at("16:52") then return plan() end return nil, "the server can't be reached" end } }
eq(asked(D, "status"), "16:55 20:30", "nothing while the server is away"); eq(told(D)[1].unsent and told(D)[1].unsent.n, 3, "then all failures since"); eq(told(D)[1].unsent and told(D)[1].unsent.why, "the server can't be reached", "with the reason"); eq(told(D)[2].unsent, nil, "and only once"); eq(D.store.deskclock.myday_unsent, nil, "forgotten")
D = run{ name = "log refused", start = at("12:20"), hours = 1, net = { plan = same, log = true, status = function() return nil, "HTTP 500" end } }; eq(asked(D), "12:30", "a refused line isn't a failed check"); eq(D.store.deskclock.myday_checks.fails, 0, "nor counted as one")

-- battery
D = run{ name = "battery low", start = at("07:40"), hours = 10, battery = 14, net = { plan = same } }; eq(asked(D), "07:50", "below 15 %: one a day")
D = run{ name = "battery ok", start = at("07:40"), hours = 6, battery = 15, net = { plan = same } }; eq(asked(D), "07:50 12:30", "at 15 %: as planned")
-- a check and a reminder in the same minute: the alert comes first, then Wi-Fi
D = run{ name = "with a reminder", start = at("17:45"), hours = 0.3, net = { plan = function() return plan(function(t) t.fetch = { "17:50" } end) end }, plan = plan(function(t) t.fetch = { "17:50" } end) }
eq(asked(D), "17:50", "both"); eq(D.flashes, 1, "the alert was given")
-- at night: on time
D = run{ name = "night", start = at("01:05"), hours = 2, settings = { quiet_from = 4, quiet_to = 4 }, plan = plan(function(t) t.fetch = { "01:33" } end), net = { plan = function() return plan(function(t) t.fetch = { "01:33" } end) end } }
eq(asked(D), "01:33", "a check at night")

-- the picture
local function grid(t) t.grid = { { from = "08:00", to = "09:00" } } end
local function gridplan() return plan(grid) end
local function picture() return true end
local function pic(D, t) local v = frame(D, t).view; return v and v.picture ~= nil end
D = run{ name = "grid", start = at("07:40"), hours = 6, plan = gridplan(), net = { plan = gridplan, picture = picture } }
eq(asked(D, "picture"), "07:50", "only when a window comes before the next check"); eq(pic(D, at("07:59:30")), false, "not before its window")
eq(pic(D, at("08:00:30")), true, "in its window"); eq(pic(D, at("08:59:30")), true, "to the end"); eq(pic(D, at("09:00:30")), false, "then the calm view"); eq(D.loads, 1, "read once"); eq(D.pictures, 0, "memory given back")
eq(frame(D, at("08:00:30")).mode, "full", "comes with a full refresh"); eq(frame(D, at("09:00:30")).mode, "full", "goes with one"); eq(frame(D, at("08:10:30")).mode, "ui", "no flashing in between")
D = run{ name = "grid from a new plan", start = at("07:40"), hours = 1, net = { plan = gridplan, picture = picture } }; eq(asked(D, "picture"), "07:50", "the new plan's window counts at once"); eq(pic(D, at("08:10")), true, "shows")
D = run{ name = "window already open", start = at("08:20"), hours = 0.5, plan = gridplan(), net = { plan = gridplan, picture = picture } }; eq(asked(D, "picture"), "08:20", "missed check: made up for"); eq(pic(D, at("08:22")), true, "shows as soon as it's there")
local kept = D
D = run{ name = "opened again in the window", store = kept.store, files = kept.files, plan = false, start = at("08:52"), hours = 0.1, net = { plan = gridplan, picture = picture } }; eq(pic(D, at("08:52:30")), true, "today's picture is used again"); eq(asked(D), "", "without going online")
D = run{ name = "yesterday's", store = kept.store, files = kept.files, plan = false, start = at("08:00", "2026-12-15"), hours = 0.4, net = { } }; eq(pic(D, at("08:10", "2026-12-15")), false, "yesterday's picture never")
D = run{ name = "no box", start = at("07:40"), hours = 1, plan = gridplan(), net = { plan = gridplan, picture = picture, no_box = true } }; eq(pic(D, at("08:10")), false, "no box: the calm view"); eq(line(D, at("08:10")), "Lunch", "with its line"); eq(D.loads, 1, "tried once")
D = run{ name = "picture failed", start = at("07:40"), hours = 1, plan = gridplan(), net = { plan = gridplan } }; eq(pic(D, at("08:10")), false, "no picture: the calm view"); eq(D.store.deskclock.myday_checks.fails, 0, "the check itself worked")
D = run{ name = "reminder over a picture", start = at("07:40"), hours = 1.2, plan = plan(function(t) grid(t); t.items.bus = { at = "08:40", text = "Bus", remind = { before = 10, text = "Bus!" } } end),
    net = { plan = function() return plan(function(t) grid(t); t.items.bus = { at = "08:40", text = "Bus", remind = { before = 10, text = "Bus!" } } end) end, picture = picture } }
eq(pic(D, at("08:29:30")), true, "picture"); eq(pic(D, at("08:35")), false, "a reminder takes the whole screen"); eq(pic(D, at("08:41")), true, "then the picture again"); eq(D.loads, 1, "kept in memory meanwhile")
D = run{ name = "closed on a picture", start = at("07:40"), hours = 1, plan = gridplan(), net = { plan = gridplan, picture = picture }, at = { { at("08:20"), function(x) x.ctl:stop() end } } }; eq(D.pictures, 0, "closed: memory given back")
D = run{ name = "picture code breaks", errors = true, start = at("07:40"), hours = 1.5, plan = gridplan(), net = { plan = gridplan, picture = picture }, before = function(m) m.deskclock_picture.load = function() error("boom") end end }
eq(D.active, true, "picture code breaks: the clock goes on"); eq(line(D, at("08:10")), "Lunch", "with My day"); eq(#D.errors, 1, "said once in the log")

-- the cover of the book, in the same place
do
    local function covered(change) return plan(function(t) t.looks = { { from = "08:00", to = "09:00", cover = true } }; if change then change(t) end end) end
    local function shows(D, t) local v = frame(D, t).view; local p = v and v.picture; return p and (p.cover and "cover " .. p.box.x or "picture") or "-" end
    local function go(o) o.plan = o.plan or covered(); if o.cover == nil then o.cover = true end; o.start = o.start or at("07:55:20"); o.hours = o.hours or 1.2; return run(o) end
    D = go{ name = "cover" }
    eq(shows(D, at("07:59:30")), "-", "cover: not before its window"); eq(shows(D, at("08:00:30")), "cover 0", "cover: in it"); eq(shows(D, at("08:59:30")), "cover 0", "cover: to the end"); eq(shows(D, at("09:00:30")), "-", "cover: then gone")
    eq(D.covers_loaded, "left ", "cover: made once"); eq(D.covers, 0, "cover: memory given back"); eq(line(D, at("08:10")), "Lunch", "cover: with the line")
    eq(frame(D, at("08:00:30")).mode, "full", "cover: one full refresh when it comes"); eq(frame(D, at("08:01:30")).mode, "ui", "cover: then the usual ones"); eq(frame(D, at("09:00:30")).mode, "full", "cover: and one when it goes")
    eq(D.online[1], nil, "cover: no Wi-Fi needed"); eq(D.flushes >= 1, true, "cover: its memory is put on the disk")
    D = go{ name = "cover on the left", plan = covered(function(t) t.looks[1].clock = "right" end) }; eq(shows(D, at("08:10")), "cover 824", "cover: the clock on the right")
    D = go{ name = "cover changes sides", plan = covered(function(t) t.looks[1].to = "08:30"; t.looks[2] = { from = "08:30", to = "09:00", cover = true, clock = "right" } end) }
    eq(shows(D, at("08:29:30")), "cover 0", "cover: one side"); eq(shows(D, at("08:30:30")), "cover 824", "cover: then the other"); eq(D.covers_loaded, "left right ", "cover: made for each"); eq(D.covers, 0, "cover: both given back")
    D = go{ name = "no cover", cover = false }; eq(shows(D, at("08:10")), "-", "no cover: the look without it"); eq(frame(D, at("08:10")).view.look.clock, "full", "no cover: the clock doesn't make room for nothing"); eq(frame(D, at("08:00:30")).mode, "clean", "no cover: nothing changes, only the hourly clean"); eq(frame(D, at("09:00:30")).mode, "clean", "nor at the end"); eq(D.covers_loaded, "left ", "no cover: tried once")
    D = go{ name = "no cover, clock put left", cover = false, plan = covered(function(t) t.looks[1].clock = "left" end) }; eq(frame(D, at("08:10")).view.look.clock, "left", "no cover: a place the plan chose stays")
    D = go{ name = "the look breaks meanwhile", errors = true, at = { { at("08:20"), function(x) x.ctl:lookFailed("boom") end } } }; eq(shows(D, at("08:25")), "-", "the look breaks: no cover"); eq(D.covers, 0, "and its memory given back")
    D = go{ name = "cover breaks", cover = function() error("boom") end, errors = true }; eq(D.active, true, "cover breaks: the clock goes on"); eq(line(D, at("08:10")), "Lunch", "cover breaks: with My day"); eq(#D.errors, 1, "cover breaks: said once"); eq(D.covers_loaded, "left ", "cover breaks: not tried again")
    D = go{ name = "closed on a cover", at = { { at("08:20"), function(x) x.ctl:stop() end } } }; eq(D.covers, 0, "closed on a cover: memory given back")
    D = go{ name = "reminder over a cover", plan = covered(function(t) t.items.bus = { at = "08:40", text = "Bus", remind = { before = 10, text = "Bus!" } } end) }
    eq(shows(D, at("08:29:30")), "cover 0", "cover: before a reminder"); eq(shows(D, at("08:35")), "-", "a reminder takes the whole screen"); eq(shows(D, at("08:41")), "cover 0", "then the cover again"); eq(D.covers_loaded, "left ", "cover: kept meanwhile")
    -- upright: the clock in the top half ("left"), or the bottom one ("right")
    local function where(D, t) local v = frame(D, t).view; local p = v and v.picture; return p and p.cover and ("%d,%d %dx%d"):format(p.box.x, p.box.y, p.box.w, p.box.h) or "-" end
    D = go{ name = "cover upright", upright = true }; eq(where(D, at("08:10")), "0,0 1236x824", "upright: the cover below the clock"); eq(line(D, at("08:10")), "Lunch", "upright: with the line"); eq(D.covers, 0, "upright: memory given back")
    D = go{ name = "cover upright, clock right", upright = true, plan = covered(function(t) t.looks[1].clock = "right" end) }; eq(where(D, at("08:10")), "0,824 1236x824", "upright: the clock below the cover")
    D = go{ name = "cover turned", at = { { at("08:20"), function(x) x.upright = true end }, { at("08:40"), function(x) x.upright = false end } } }
    eq(where(D, at("08:10")), "0,0 824x1236", "turned: sideways first"); eq(where(D, at("08:21")), "0,0 1236x824", "turned: made anew upright"); eq(where(D, at("08:41")), "0,0 824x1236", "turned back: sideways again")
    eq(D.covers_loaded, "left left left ", "turned: made for each way"); eq(D.covers, 0, "turned: memory given back"); eq(D.cover_files.side:match("/deskclock%-cover%.png$") ~= nil, true, "turned: the sideways page: " .. D.cover_files.side); eq(D.cover_files.up:match("/deskclock%-cover%-upright%.png$") ~= nil, true, "turned: the upright page: " .. D.cover_files.up)
    -- a TRMNL picture goes first, and hands over with a full refresh
    local both = function() return covered(function(t) t.grid = { { from = "08:10", to = "08:30" } } end) end
    D = go{ name = "picture before cover", start = at("07:40"), hours = 1.5, plan = both(), net = { plan = both, picture = picture } }
    eq(shows(D, at("08:09:30")), "cover 0", "cover: until the picture"); eq(shows(D, at("08:10:30")), "picture", "the picture goes first"); eq(shows(D, at("08:30:30")), "cover 0", "then the cover")
    eq(frame(D, at("08:10:30")).mode, "full", "picture for cover: a full refresh"); eq(frame(D, at("08:30:30")).mode, "full", "cover for picture: too"); eq(D.covers + D.pictures, 0, "both given back")
    -- painting breaks: without the cover, with the rest
    D = go{ name = "painting a cover breaks", errors = true, at = { { at("08:10"), function(x) eq(x.ctl:gridFailed("boom"), false, "not the picture's fault"); eq(x.ctl:coverFailed("boom"), true, "the cover is left out"); eq(x.ctl:coverFailed("boom"), false, "once") end } } }
    eq(shows(D, at("08:20")), "-", "left out from then on"); eq(line(D, at("08:20")), "Lunch", "the line stays"); eq(D.covers, 0, "and given back")
end

-- what the control strip says
local function status(D) return D.ctl:onlineText(D.wall) end
D = run{ name = "status ok", start = at("12:20"), hours = 1, net = { plan = same } }; eq(status(D), nil, "all well: says nothing")
D = run{ name = "status offline", start = at("12:20"), hours = 0.1, wifi = 0, net = { plan = same } }; eq(status(D), "no updates: Wi-Fi was off", "Wi-Fi was off")
local n = 0
D = run{ name = "status failing", start = at("07:40"), hours = 9.5, net = { plan = function() n = n + 1; if n == 1 then return plan() end end } }; eq(D.store.deskclock.myday_checks.fails, 4, "failing"); eq(status(D), "list from 07:50", "three failures: since when")
D = run{ name = "status never", start = at("07:40"), hours = 9.5, net = {} }; eq(status(D), "list not updated", "never worked")

-- the menu
local function item(D, name, list)
    for _, it in ipairs(list or D.menu()) do
        local t = it.text or it.text_func and it.text_func()
        if t and t:find(name, 1, true) == 1 then return it end
        if name ~= "TRMNL" and it.sub_item_table then local x = item(D, name, it.sub_item_table); if x then return x end end
    end
end
local function label(D, name) local it = item(D, name); return it and (it.text or it.text_func()) end
local function check_now(name, net, wifi, p, checks)   -- the clock is closed, then "Sync with TRMNL"
    return run{ name = name, start = at("12:20"), hours = 1, plan = p, net = net, missed = checks ~= nil, settings = checks and { myday_checks = { day = MON, checks = checks, last = at("12:10"), ok_at = at("12:10"), fails = 0 } }, wifi = wifi and 1 or 0,
        before = function(m) m.deskclock_location = { online = function() return wifi end, stale = function() return false end } end,
        at = { { at("12:21:30"), function(x) x.ctl:stop() end }, { at("12:22"), function(x) x.message = nil; item(x, "Sync with TRMNL").callback() end }, { at("12:24"), function(x) x.online_label = label(x, "Sync with TRMNL") end } } }
end
D = check_now("check now", { plan = function() return plan(function(t) t.items.tea = nil end) end, picture = picture }, true)
eq(D.message, "Up to date. To see your TRMNL screen, tap Show TRMNL screen.", "check now: what came"); eq(D.online_label, "Sync with TRMNL (last: 12:22)", "and the menu knows"); eq(D.pictures, 0, "check now: memory given back"); eq(D.wifi, 1, "check now leaves Wi-Fi alone")
D = check_now("check now, same plan", { plan = same }, true); eq(D.message, "Your list is up to date.\n\nCouldn't get your TRMNL screen: no answer.", "check now: nothing new, no picture")
D = check_now("check now, no box", { plan = same, picture = picture, no_box = true }, true); eq(D.message, "Up to date. Your TRMNL screen has no space for the clock, so it isn't shown. The README shows how to add it. To see the screen without the clock, tick Show screens without the clock.", "check now: a picture without a box")
D = check_now("check now, mistake", { plan = function() return plan(function(t) t.items.tea.at = "x" end) end }, true); eq(D.message:find("Your new list has a mistake, so the last one is still used: tea: at must be a time", 1, true), 1, "check now: names the mistake: " .. D.message)
D = check_now("check now, first list wrong", { plan = function() return plan(function(t) t.items.tea.at = "x" end) end }, true, false); eq(D.message:find("Your new list has a mistake: tea: at must be a time", 1, true), 1, "no list before: nothing is said to be still used: " .. D.message)
D = check_now("check now, list not got", { picture = picture }, true); eq(D.message:find("Couldn't get your list: ", 1, true) ~= nil and D.message:find("The last one is still used.", 1, true) ~= nil, true, "list not got: " .. D.message); eq(D.message:find("Your TRMNL screen is up to date. To see your TRMNL screen, tap Show TRMNL screen.", 1, true), 1, "list not got: the screen came: " .. D.message)
D = check_now("check now, no Wi-Fi", { plan = same }, false); eq(D.message, "Turn on Wi-Fi first.", "check now: needs Wi-Fi")
D = check_now("check now, not set up", nil, true); eq(D.message, "To see your TRMNL screen on the clock, tap Connect.", "check now: says what to do"); eq(label(D, "Sync with TRMNL"), "Sync with TRMNL", "nothing to tell yet")
-- Wi-Fi is on, but the Kindle isn't connected: asked to, like the clock does
local function not_connected(name, takes, more)
    local up, asks = nil, 0
    local d = run{ name = name, start = at("12:20"), hours = 0.15, net = { plan = same, picture = picture },
        before = function(m)
            m.deskclock_location = { online = function() return up ~= nil and os.time() >= up end, stale = function() return false end }
            m.deskclock_wifi.ask = function() asks = asks + 1; up = up or takes and os.time() + takes; return true end
        end,
        at = { { at("12:21:30"), function(x) x.ctl:stop(); x.ctl.rejoin, asks = nil, 0 end }, { at("12:22"), function(x) x.message = nil; item(x, "Sync with TRMNL").callback(); x.first = x.message end }, more } }
    d.asked_wifi = asks
    return d
end
D = not_connected("check now, not connected", 3); eq(D.first, "Connecting to Wi-Fi…", "not connected: says what it does"); eq(D.message, "Up to date. To see your TRMNL screen, tap Show TRMNL screen.", "not connected: then checks"); eq(D.asked_wifi, 1, "not connected: asked once"); eq(D.wifi, 1, "not connected: the switch isn't touched")
D = not_connected("check now, no network", nil); eq(D.message, "Couldn't connect to Wi-Fi. Connect in KOReader's or the Kindle's Wi-Fi settings, then try again.", "no network: says so"); eq(asked(D), "", "no network: nothing sent"); eq(D.asked_wifi, 2, "no network: asked twice"); eq(D.wifi, 1, "no network: Wi-Fi stays on")
D = not_connected("check now, then the clock, not connected", 20, { at("12:22:05"), function(x) x.message = nil; x.ctl:start() end }); eq(D.active, true, "connecting, then the clock: it runs"); eq(D.message, nil, "connecting, then the clock: no message over it"); eq(asked(D), "", "connecting, then the clock: the check is dropped")
-- Connect, tapped while that still waits: it isn't lost
D = not_connected("connecting, then Connect", 20, { at("12:22:05"), function(x) x.store.deskclock.trmnl_server = "http://new.example"; item(x, "Connect").callback() end }); eq(D.confirm ~= nil, true, "Connect while connecting: goes on with Connect"); eq(asked(D), "", "Connect while connecting: the check is dropped")
-- looking up the location connects first, too
do
    local up, looked
    local d = run{ name = "location", start = at("12:20"), hours = 0.1, settings = { auto_location = true },
        before = function(m)
            m.deskclock_location = { online = function() return up ~= nil and os.time() >= up end, stale = function() return false end,
                lookup = function() looked = os.time(); return { lat = 1.5, lon = 2.5, city = "Sample" } end }
            m.deskclock_wifi.ask = function() up = os.time() + 3; return true end
        end,
        at = { { at("12:21:30"), function(x) x.ctl:stop(); up = nil end }, { at("12:22"), function(x)
            item(x, "Location:").callback()
        end } } }
    eq(hm(looked), "12:22", "location: looked up once connected"); eq(d.message, "Found: Sample (1.50, 2.50)", "location: says so"); eq(d.store.deskclock.location.at, looked, "location: kept")
end
-- the day's checks are used up: the menu and the strip say so
local function used(name, checks, battery)
    return run{ name = name, missed = true, start = at("12:20"), hours = 0.05, battery = battery, net = { plan = same, picture = picture }, settings = { myday_checks = { day = MON, checks = checks, last = at("12:10"), ok_at = at("12:10"), fails = 0 } } }
end
D = used("limit", 24); eq(D.when(function() return label(D, "Sync with TRMNL") end), "Sync with TRMNL (24 checks today, the limit)", "limit: the menu"); eq(D.ctl:onlineText(D.wall), "next check tomorrow", "limit: the strip")
D = check_now("check now, at the limit", { plan = same }, true, nil, 24); eq(D.message:find("The clock won't check by itself again today, to save battery.", 1, true) ~= nil, true, "limit: why: " .. D.message)
D = used("low battery", 1, 12); eq(D.when(function() return label(D, "Sync with TRMNL") end), "Sync with TRMNL (battery low: once a day)", "low battery: the menu"); eq(D.ctl:onlineText(D.wall), nil, "low battery: the strip shows the battery already")
D = used("neither", 5); eq(D.when(function() return label(D, "Sync with TRMNL") end), "Sync with TRMNL (last: 12:10)", "neither: as before"); eq(D.ctl:onlineText(D.wall), nil, "neither: the strip is quiet")
-- tapped twice, and the clock started meanwhile
local function tap(x) item(x, "Sync with TRMNL").callback() end
local online = function(m) m.deskclock_location = { online = function() return true end, stale = function() return false end } end
D = run{ name = "check now twice", start = at("12:20"), hours = 0.5, net = { plan = same, picture = picture }, before = online,
    at = { { at("12:21:30"), function(x) x.ctl:stop() end }, { at("12:22"), tap }, { at("12:22:01"), tap } } }
eq(asked(D), "12:22", "check now twice: one download"); eq(not D.twice, true, "never two at once")
D = run{ name = "check now, then the clock", start = at("12:20"), hours = 0.2, net = { plan = same, picture = picture }, before = online,
    at = { { at("12:21:30"), function(x) x.ctl:stop() end }, { at("12:22"), function(x) tap(x); x.message = nil end }, { at("12:22:01"), function(x) x.ctl:start() end } } }
eq(D.active, true, "the clock started"); eq(D.message, nil, "and no message comes up over it"); eq(asked(D, "picture"), "", "the rest of the check is dropped")

-- "Sync" on the clock itself
local SUN = "2026-12-13"
local function seen(x) local text, busy = x.ctl:checkButton(); return tostring(text) .. (busy and " (busy)" or "") end
local function strip(name, o, events)
    o.name, o.start, o.hours = name, o.start or at("12:20"), o.hours or 0.3
    o.settings = o.settings or {}
    o.settings.myday_checks = o.settings.myday_checks or { day = MON, checks = 1, last = at("12:10"), ok_at = at("12:10"), fails = 0 }
    o.missed, o.net, o.at = true, o.net or { plan = same }, events
    return run(o)
end
local function open(x) x.ctl:showControls() end
local function press(x) x.ctl:showControls(); x.ctl:action("check") end
D = strip("strip: check now", {}, {
    { at("12:21"), function(x) open(x); x.before = seen(x); x.ctl:action("check"); x.ctl:action("check"); x.during = seen(x) end },
    { at("12:21:08"), function(x) x.after, x.shown, x.said = seen(x), x.ctl:controlsVisible(), x.ctl:onlineText(x.wall) end },
    { at("12:21:40"), function(x) x.later = x.ctl:controlsVisible() end },
    { at("12:22"), function(x) x.ctl:showControls(); x.again = x.ctl:onlineText(x.wall) end } })
eq(D.before, "Sync", "strip: offered"); eq(D.during, "Syncing… (busy)", "strip: says it runs"); eq(D.after, "Sync", "strip: offered again")
eq(D.shown, true, "strip: stays open to say what came"); eq(D.said, "Updated 12:21", "strip: what came"); eq(D.later, false, "strip: then hides as usual"); eq(D.again, nil, "strip: not said again next time")
eq(asked(D), "12:21 12:30", "strip: one check for two taps, and the planned one still comes"); eq(D.store.deskclock.myday_checks.checks, 2, "strip: only the planned one counts toward the day's limit")
D = strip("strip: a slow check", { net = { plan = same, connect = 30 } }, { { at("12:21"), press }, { at("12:21:20"), function(x) x.shown, x.during = x.ctl:controlsVisible(), seen(x) end } })
eq(D.shown, true, "slow: still open after 20 s"); eq(D.during, "Syncing… (busy)", "slow: still running")
D = strip("strip: it fails", { net = {}, hours = 0.14 }, { { at("12:21"), press }, { at("12:21:22"), function(x) x.said = x.ctl:onlineText(x.wall) end } })
eq(D.said, "Not updated", "fails: said"); eq(D.store.deskclock.myday_checks.fails, 0, "fails: not counted against the server"); eq(D.store.deskclock.myday_checks.again, nil, "fails: no second try")
eq(D.store.deskclock.myday_checks.checks, 1, "fails: not counted toward the day's limit")
-- at night, with the server off: the morning goes as if nobody had tapped
local function night(name, events) return strip(name, { net = {}, start = at("06:40"), hours = 1.6, settings = { myday_checks = { day = SUN, checks = 3, last = at("06:00"), ok_at = at("06:00"), fails = 0 } } }, events) end
local quiet, tapped = night("morning, untouched", {}), night("morning, tapped at 6:55", { { at("06:55"), press } })
eq(asked(tapped), "06:55 06:55 06:55 " .. asked(quiet), "a tap in quiet hours moves no planned check"); eq(tapped.store.deskclock.myday_checks.fails, quiet.store.deskclock.myday_checks.fails, "nor the count of failures")
D = strip("strip: at the limit", { settings = { myday_checks = { day = MON, checks = 24, last = at("12:10"), ok_at = at("12:10"), fails = 0 } } }, { { at("12:21"), function(x) open(x); x.before, x.why = seen(x), x.ctl:onlineText(x.wall); x.ctl:action("check") end }, { at("12:21:08"), function(x) x.said = x.ctl:onlineText(x.wall) end } })
eq(D.before, "Sync", "limit: still offered"); eq(D.why, "next check tomorrow", "limit: the clock's own are used up"); eq(asked(D), "12:21", "limit: by hand works, the planned 12:30 doesn't come"); eq(D.said, "Updated 12:21", "limit: what came"); eq(D.store.deskclock.myday_checks.checks, 24, "limit: not counted")
-- many by hand take nothing from the planned ones, up to the last of the 24
do
    local taps = {}
    for i = 0, 29 do taps[#taps + 1] = { at("12:20:20") + i * 15, press } end
    D = strip("strip: 30 by hand", { settings = { myday_checks = { day = MON, checks = 23, last = at("12:10"), ok_at = at("12:10"), fails = 0 } } }, taps)
    eq(#D.online, 31, "30 by hand: each one goes out"); eq(asked(D):sub(-5), "12:30", "30 by hand: and the planned one still comes"); eq(D.store.deskclock.myday_checks.checks, 24, "30 by hand: only that one counts")
end
D = strip("strip: low battery", { battery = 12 }, { { at("12:21"), function(x) open(x); x.before = seen(x); x.ctl:action("check") end } })
eq(D.before, "nil", "low battery: no button"); eq(asked(D), "", "low battery: nothing asked")
D = strip("strip: Wi-Fi was off", { wifi = 0 }, { { at("12:21"), function(x) open(x); x.before = seen(x); x.ctl:action("check") end } })
eq(D.before, "nil", "Wi-Fi off: no button"); eq(asked(D), "", "Wi-Fi off: nothing asked")
local alone = { no_plan = true, picture = picture }
D = strip("strip: screen only, sideways", { net = alone, settings = { trmnl_on = true } }, { { at("12:21"), function(x) open(x); x.before = seen(x) end } })
eq(D.before, "Sync", "screen only: offered")
D = strip("strip: screen only, upright", { net = alone, upright = true, settings = { trmnl_on = true } }, { { at("12:21"), function(x) open(x); x.before = seen(x) end } })
eq(D.before, "nil", "screen only, upright: nothing to get, no button")
D = strip("strip: screen only, upright, own entry", { net = { no_plan = true, picture = picture, upright_key = "UP" }, upright = true, settings = { trmnl_on = true } }, { { at("12:21"), function(x) open(x); x.before = seen(x) end } })
eq(D.before, "Sync", "screen only, upright, own entry: offered")
D = strip("strip: screen only, upright, one entry", { net = { no_plan = true, picture = picture, turn = 0 }, upright = true, settings = { trmnl_on = true } }, { { at("12:21"), function(x) open(x); x.before = seen(x) end } })
eq(D.before, "Sync", "screen only, upright, one entry drawn either way: offered")
D = strip("strip: with a list, upright", { upright = true, settings = { trmnl_on = true } }, { { at("12:21"), press } })
eq(asked(D, "plan"):find("12:21", 1, true), 1, "upright: the list is got"); eq(asked(D, "picture"), "", "upright: no picture")
D = strip("strip: closed in the middle", { net = {} }, { { at("12:21"), press }, { at("12:21:05"), function(x) x.ctl:stop() end }, { at("12:21:10"), function(x) x.ctl:start() end },
    { at("12:21:20"), function(x) open(x); x.said = x.ctl:onlineText(x.wall); x.after = seen(x) end } })
eq(D.said, nil, "closed in the middle: nothing said about it"); eq(D.after, "Sync", "closed in the middle: offered again")

-- an old result doesn't come back with a later press of the power button
D = strip("strip: an old result", { net = {} }, { { at("12:21"), press }, { at("12:25:20"), "press" }, { at("12:25:28"), function(x) x.shown, x.said = x.ctl:controlsVisible(), x.ctl:onlineText(x.wall) end } })
eq(D.shown, true, "old result: the press shows the strip"); eq(D.said, nil, "old result: gone")
D = strip("strip: low battery, nothing checked yet", { battery = 12, settings = { myday_checks = { day = SUN, checks = 3, last = at("06:00"), ok_at = at("06:00"), fails = 0 } }, start = at("07:00"), hours = 0.1 }, { { at("07:01"), function(x) open(x); x.before = seen(x); x.ctl:action("check") end } })
eq(D.before, "nil", "low battery: no button, so the day's one check stays for the planned one"); eq(asked(D), "", "low battery, unchecked: nothing asked")
D = strip("strip: the list came, the screen didn't", { net = { plan = same }, settings = { trmnl_on = true }, hours = 0.14 }, { { at("12:21"), press }, { at("12:21:30"), function(x) x.said = x.ctl:onlineText(x.wall) end } })
eq(D.said, "Screen not updated", "half: says which part")

Sim.clean()
print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
