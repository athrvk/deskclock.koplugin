-- My day with a TRMNL server but no address for a plan, and pictures without a
-- box for the clock, in the hours picked in the menu: the real main.lua on a
-- pretend Kindle with a pretend server (sim.lua).
-- Run: cd tests && TZ=UTC luajit test_pictures.lua
package.path = "./?.lua;../?.lua;" .. package.path
local F = require("myday_fixture")
local Sim = require("sim")
local Plan = require("deskclock_plan")
local MON, TUE = "2026-12-14", "2026-12-15"
local function at(hm, date) return F.at(date or MON, hm) end

local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else
        fail = fail + 1
        print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b)))
    end
end
local function dump(v)   -- a table as Lua text: what the pretend plan file holds
    if type(v) ~= "table" then return type(v) == "string" and ("%q"):format(v) or tostring(v) end
    local t = {}
    for k, x in pairs(v) do t[#t + 1] = ("[%s]=%s"):format(type(k) == "string" and ("%q"):format(k) or k, dump(x)) end
    return "{" .. table.concat(t, ",") .. "}"
end
local function plan(change) local t = F.base(); if change then change(t) end; return dump(t) end
local function hm(t) return t and os.date("%H:%M", t) end
local function asked(D, what)
    local t = {}; for _, x in ipairs(D.online) do if not what or x.what == what then t[#t + 1] = hm(x.t) end end
    return table.concat(t, " ")
end
local function frame(D, t) local last; for _, f in ipairs(D.frames) do if f.t <= t then last = f end end return last end
-- what shows: a picture with the clock in it, one by itself, or neither
local function shows(D, t) local v = frame(D, t).view; local p = v and v.picture; return p and (p.box and "box" or "whole") or "-" end
local function line(D, t) local v = frame(D, t).view; return v and v.line and v.line.label or "" end

local PICTURE = function() return { ok = true, bytes = 9, body = "p-1.png" } end
-- The screen switched on: it shows from `from` to `to`, the hours that aren't quiet.
local function hours(from, to, t) t = t or {}; t.trmnl_on, t.quiet_from, t.quiet_to = true, to, from; return t end
-- A server and its key, no plan's address, 8 to 9 unless the test says otherwise.
local function clock(name, o)
    if o.net.no_plan == nil then o.net.no_plan = true end
    o.settings = o.settings or hours(8, 9)
    local D = Sim.run(o)
    if not o.errors then eq(#D.errors, 0, name .. ": no errors " .. tostring(D.errors[1])) end
    eq(D.slept_busy, nil, name .. ": never asleep with a download running"); eq(D.child, nil, name .. ": no download left")
    return D
end

-- Without a place for the clock a picture never shows: the clock is never hidden.
local D = clock("no box", { start = at("07:30"), hours = 2, net = { picture = PICTURE, no_box = true } })
eq(asked(D), "08:00 08:30", "no box: still looked for"); eq(shows(D, at("08:10")), "-", "no box: never shown"); eq(shows(D, at("08:40")), "-", "no box: nor later"); eq(frame(D, at("08:10")).view, nil, "no box: the plain clock"); eq(D.store.deskclock.myday_checks.fails, 0, "no box: not a failure"); eq(D.store.deskclock.myday_picture_is ~= nil, true, "no box: not downloaded again"); eq(D.pictures, 0, "no box: memory given back")
D = clock("pictures only", { start = at("07:30"), hours = 26, net = { picture = PICTURE } })
eq(asked(D), "08:00 08:30 08:00 08:30", "pictures only: in the hours, both days (before them is quiet)"); eq(asked(D, "plan"), "", "pictures only: never a plan")
eq(shows(D, at("07:59:30")), "-", "pictures only: not before"); eq(shows(D, at("08:00:30")), "box", "pictures only: with the clock in it"); eq(shows(D, at("08:59:30")), "box", "to the end"); eq(shows(D, at("09:00:30")), "-", "then the clock"); eq(frame(D, at("09:10")).view, nil, "without a line's empty space"); eq(frame(D, at("07:40")).view, nil, "before, too")
eq(frame(D, at("08:00:30")).mode, "full", "comes with a full refresh"); eq(frame(D, at("09:00:30")).mode, "full", "goes with one"); eq(frame(D, at("08:10:30")).mode, "ui", "no flashing in between"); eq(D.store.deskclock.myday_checks.fails, 0, "no failures"); eq(hm(D.store.deskclock.myday_checks.ok_at), "08:30", "last worked: the picture"); eq(D.switched, nil, "Wi-Fi left alone")
eq(shows(D, at("08:10", TUE)), "box", "the next day's picture"); eq(D.pictures, 0, "memory given back")
eq(frame(D, at("08:10")).view.look.line, "off", "all of it: there's no line")
D = clock("closed on it", { start = at("07:30"), hours = 1, net = { picture = PICTURE }, at = { { at("08:10"), function(x) x.ctl:stop() end } } }); eq(D.pictures, 0, "closed: memory given back")

local NONE = function() return { ok = false, accepted = true, no_screen = true, why = "the server sent no picture link" } end
D = clock("no screen on the server", { start = at("07:30"), hours = 2, net = { picture = NONE } }); eq(asked(D), "08:00 08:30", "no screen: asked once at each time, no second tries")
local n = 0; D = clock("no box, new each time", { start = at("07:30"), hours = 2, net = { picture = function() n = n + 1; return { ok = true, bytes = 9, body = "p-" .. n .. ".png" } end, no_box = true } }); eq(frame(D, at("08:30:50")).mode, "ui", "no box: no flash for a picture that isn't shown")

-- the user switched on "Show screens without the clock": then it takes the clock's place, until the power button
local WHOLE = function() return hours(8, 9, { trmnl_whole = true }) end
D = clock("whole", { settings = WHOLE(), start = at("07:30"), hours = 2, net = { picture = PICTURE, no_box = true }, at = { { at("08:10:10"), "press" } } })
eq(shows(D, at("08:05")), "whole", "whole: shown by itself"); eq(frame(D, at("08:00:30")).mode, "full", "whole: comes with a full refresh"); eq(frame(D, at("08:05:30")).mode, "ui", "whole: no flashing in between"); eq(shows(D, at("09:00:30")), "-", "whole: then the clock"); eq(D.pictures, 0, "whole: memory given back")
eq(frame(D, at("08:10:12")).controls, true, "whole: the power button shows the clock and its buttons"); eq(frame(D, at("08:10:12")).mode, "full", "whole: with a full refresh"); eq(frame(D, at("08:10:30")).controls, false, "whole: for a few seconds"); eq(frame(D, at("08:10:30")).mode, "full", "whole: and one back"); eq(frame(D, at("08:12:30")).mode, "ui", "whole: then none")
D = clock("whole, with a box", { settings = WHOLE(), start = at("07:30"), hours = 1, net = { picture = PICTURE }, at = { { at("08:10:10"), "press" } } }); eq(shows(D, at("08:05")), "box", "whole, a box: the clock is in it as ever"); eq(frame(D, at("08:10:12")).mode, "ui", "whole, a box: no flash for the buttons")
D = clock("whole, damaged", { settings = WHOLE(), start = at("07:30"), hours = 1, net = { picture = PICTURE, no_box = true, damaged = true } }); eq(shows(D, at("08:10")), "-", "whole, damaged: a broken file never shows")
D = clock("whole, upright", { settings = WHOLE(), upright = true, start = at("07:30"), hours = 1, net = { picture = PICTURE, no_box = true, upright_key = "UP" } }); eq(shows(D, at("08:10")), "whole", "whole, upright: its own entry's");

-- a Kindle that stands upright
local function GRID(from, to) return plan(function(t) t.grid = { { from = from or "08:00", to = to or "09:00" } } end) end
D = clock("upright", { upright = true, start = at("07:30"), hours = 2, net = { picture = PICTURE, no_box = true } }); eq(asked(D), "", "upright: nothing is fetched, it wouldn't show"); eq(shows(D, at("08:10")), "-", "upright: the clock")
D = clock("upright, with a plan's address", { upright = true, plan = plan(), start = at("07:30"), hours = 2, net = { no_plan = false, plan = function() return plan() end, picture = PICTURE, no_box = true } }); eq(asked(D, "picture"), "", "upright, hours: no picture is fetched"); eq(asked(D, "plan") ~= "", true, "upright, hours: the list still is"); eq(shows(D, at("08:10")), "-", "upright, hours: the clock")
D = clock("upright, a plan's grid", { upright = true, plan = GRID(), start = at("07:30"), hours = 2, net = { no_plan = false, plan = function() return GRID() end, picture = PICTURE } }); eq(asked(D, "picture"), "", "upright, a plan's grid: as before, not fetched"); eq(shows(D, at("08:10")), "-", "nor shown")

-- upright with the server's second entry: each direction has its own picture
local function turn(up) return function(x) x.upright = up end end
local function keys(D) local t = {}; for _, x in ipairs(D.online) do if x.what == "picture" then t[#t + 1] = hm(x.t) .. " " .. tostring(x.key) end end return table.concat(t, ", ") end
local function whose(D, t) local v = frame(D, t).view; return v and v.picture and v.picture.whose or "-" end
local UPPATH = "/tmp/deskclock-picture-upright.png"
D = clock("upright, own entry", { upright = true, start = at("07:30"), hours = 2, net = { picture = PICTURE, upright_key = "UP" } })
eq(keys(D), "08:00 UP, 08:30 UP", "own entry: fetched upright, with its key"); eq(D.online[1].path, UPPATH, "own entry: into its own file"); eq(whose(D, at("08:10")), "UP", "own entry: shown"); eq(whose(D, at("09:00:30")), "-", "own entry: then the clock")
eq(D.store.deskclock.myday_upright_picture, MON, "own entry: today's"); eq(D.store.deskclock.myday_upright_picture_is and D.store.deskclock.myday_upright_picture_is.name, "p-1.png", "own entry: known by name"); eq(D.store.deskclock.myday_picture, nil, "own entry: the sideways day untouched"); eq(D.store.deskclock.myday_picture_is, nil, "own entry: the sideways record untouched"); eq(D.pictures, 0, "own entry: given back")
D = clock("upright, a sideways record", { upright = true, settings = hours(8, 9, { myday_picture = MON, myday_picture_is = { name = "p-1.png", bytes = 9 } }), start = at("07:30"), hours = 1.1, net = { picture = PICTURE, upright_key = "UP" } })
eq(D.online[1].have, nil, "a sideways record: not taken for the upright one"); eq(D.online[2].have and D.online[2].have.name, "p-1.png", "a sideways record: then its own")
-- the upright entry was taken out of the file: today's upright picture doesn't show any more
D = clock("upright entry gone", { upright = true, settings = hours(8, 9, { myday_upright_picture = MON, myday_upright_picture_is = { name = "p-1.png", bytes = 9 } }), start = at("07:30"), hours = 1, net = { picture = PICTURE },
    before = function() local f = assert(io.open(UPPATH, "wb")); f:write("UP"); f:close() end })
eq(whose(D, at("08:10")), "-", "upright entry gone: its picture isn't shown"); eq(keys(D), "", "upright entry gone: nothing fetched")
D = clock("closed in an upright download", { upright = true, start = at("07:30"), hours = 0.6, net = { picture = PICTURE, upright_key = "UP" }, at = { { at("08:00:03"), function(x) x.ctl:stop() end } } })
eq(D.online[1] and D.online[1].path, UPPATH, "closed: an upright download ran"); eq(D.kills, UPPATH .. " ", "closed: that one is stopped")
-- a square screen: as before, the screen's hours show, a list's own grid doesn't
D = clock("square", { square = true, start = at("07:30"), hours = 1, net = { picture = PICTURE } }); eq(whose(D, at("08:10")), "OLD", "square: the screen's hours")
D = clock("square, a plan's grid", { square = true, plan = GRID(), start = at("07:30"), hours = 2, net = { no_plan = false, plan = function() return GRID() end, picture = PICTURE } }); eq(asked(D, "picture"), "08:50", "square, a plan's grid: fetched as before"); eq(whose(D, at("08:51")), "-", "square, a plan's grid: not shown, as before")
D = clock("upright, own entry and id", { upright = true, start = at("07:30"), hours = 1, net = { picture = PICTURE, upright_key = "UP", upright_id = "AA:BB:CC:00:11:23" } }); eq(D.online[1].id, "AA:BB:CC:00:11:23", "own entry: its own id")
-- the spec's test: a sideways picture in the sideways slot never shows upright (it would pass the box)
D = clock("turned upright, no entry", { start = at("07:30"), hours = 2, net = { picture = PICTURE }, at = { { at("08:10"), turn(true) } } })
eq(whose(D, at("08:05")), "OLD", "no entry: sideways it shows"); eq(whose(D, at("08:11")), "-", "no entry: turned upright, never the sideways picture"); eq(whose(D, at("08:50")), "-", "no entry: nor later"); eq(keys(D), "08:00 OLD", "no entry: no pictures fetched upright, as before")
D = clock("turned both ways", { start = at("07:30"), hours = 2, net = { picture = PICTURE, upright_key = "UP" }, at = { { at("08:10"), turn(true) }, { at("08:40"), turn(false) } } })
eq(keys(D), "08:00 OLD, 08:30 UP", "turned: each check only the way it stands, none on turning")
eq(D.online[1].path, "/tmp/deskclock-picture.png", "turned: sideways into its own file"); eq(D.online[2].path, UPPATH, "turned: upright into its own")
eq(whose(D, at("08:05")), "OLD", "turned: sideways first"); eq(whose(D, at("08:11")), "-", "turned: never the sideways picture upright"); eq(frame(D, at("08:11")).view, nil, "turned: the normal view until a check")
eq(whose(D, at("08:31")), "UP", "turned: then its own"); eq(whose(D, at("08:41")), "OLD", "turned back: today's sideways one again, without a download"); eq(D.pictures, 0, "turned: given back")
D = clock("turned in a download", { start = at("07:30"), hours = 1.1, net = { picture = PICTURE, upright_key = "UP" }, at = { { at("08:00:03"), turn(true) } } })
eq(D.online[1].t < at("08:00:03"), true, "turned in a download: it had begun"); eq(keys(D), "08:00 OLD, 08:30 UP", "turned in a download: that one was sideways"); eq(D.store.deskclock.myday_picture, MON, "turned in a download: kept for sideways"); eq(D.store.deskclock.myday_picture_is ~= nil, true, "turned in a download: its record too")
eq(whose(D, at("08:01")), "-", "turned in a download: not shown upright")
D = clock("upright, a wide picture", { upright = true, start = at("07:30"), hours = 1.1, net = { picture = PICTURE, upright_key = "UP", wide = true } }); eq(whose(D, at("08:10")), "-", "wide: would have to be turned, so not upright"); eq(D.store.deskclock.myday_checks.fails, 0, "wide: not a failure"); eq(D.store.deskclock.myday_upright_picture_is ~= nil, true, "wide: kept, as one without a box"); eq(D.online[2] and D.online[2].have and D.online[2].have.name, "p-1.png", "wide: the next check knows it")
D = clock("sideways, a wide picture", { start = at("07:30"), hours = 1, net = { picture = PICTURE, upright_key = "UP", wide = true } }); eq(whose(D, at("08:10")), "OLD", "wide: fine sideways")
D = clock("upright, a plan's grid, own entry", { upright = true, plan = GRID(), start = at("07:30"), hours = 2, net = { no_plan = false, plan = function() return GRID() end, picture = PICTURE, upright_key = "UP", log = true, status = function() return "" end } })
eq(asked(D, "picture"), "08:50", "a plan's grid, own entry: fetched at the plan's time"); eq(whose(D, at("08:51")), "UP", "a plan's grid, own entry: shown")
for _, x in ipairs(D.online) do eq(x.key, x.what == "picture" and "UP" or "OLD", "a plan's grid, own entry: only pictures with the upright key (" .. x.what .. ")") end

-- one entry, either way up (turn 0): the server draws each picture as it shows, so its shape says which way it is for
local NEWPATH, SIDEPATH = "/tmp/deskclock-picture-new.png", "/tmp/deskclock-picture.png"
local function shaped(shape, name) return function() return { ok = true, bytes = 9, body = name or "p-1.png", shape = shape } end end
local function shape(D, t) local v = frame(D, t).view; return v and v.picture and v.picture.shape or "-" end
local function pics(D) local t = {}; for _, x in ipairs(D.online) do if x.what == "picture" then t[#t + 1] = hm(x.t) end end return table.concat(t, " ") end
-- without the opt-in nothing changes
D = clock("no opt-in, tall, sideways", { start = at("07:30"), hours = 1, net = { picture = shaped("tall") } }); eq(shape(D, at("08:10")), "tall", "no opt-in: a tall picture is turned for sideways, as before")
D = clock("no opt-in, upright", { upright = true, start = at("07:30"), hours = 2, net = { picture = shaped("tall") } }); eq(pics(D), "", "no opt-in: upright fetches nothing, as before"); eq(shape(D, at("08:10")), "-", "no opt-in: upright shows none")
-- a tall picture fetched upright shows
D = clock("one entry, upright, tall", { upright = true, start = at("07:30"), hours = 2, net = { picture = shaped("tall"), turn = 0 } })
eq(keys(D), "08:00 OLD, 08:30 OLD", "one entry, upright: the one key is asked"); eq(D.online[1] and D.online[1].path, NEWPATH, "one entry: downloaded aside first")
eq(shape(D, at("08:10")), "tall", "one entry, upright: the tall picture shows"); eq(whose(D, at("08:10")), "OLD", "one entry, upright: the one fetched")
eq(D.store.deskclock.myday_upright_picture, MON, "one entry, tall: stamped upright"); eq(D.store.deskclock.myday_picture, nil, "one entry, tall: the sideways day untouched"); eq(D.store.deskclock.myday_picture_is, nil, "one entry, tall: nor its record"); eq(D.pictures, 0, "one entry: given back")
-- a wide picture fetched upright is kept for sideways, and shows after turning back the same day
D = clock("one entry, upright, wide", { upright = true, start = at("07:30"), hours = 1.2, net = { picture = shaped("wide"), turn = 0 }, at = { { at("08:40"), turn(false) } } })
eq(shape(D, at("08:10")), "-", "upright, wide: not shown upright"); eq(D.store.deskclock.myday_picture, MON, "upright, wide: kept for sideways"); eq(D.store.deskclock.myday_upright_picture, nil, "upright, wide: not stamped upright")
eq((D.store.deskclock.myday_checks or {}).fails, 0, "upright, wide: not a failure"); eq(shape(D, at("08:41")), "wide", "turned back the same day: it shows"); eq(pics(D), "08:00 08:30", "turned back: no download for it")
-- a tall one never shows sideways
D = clock("one entry, sideways, tall", { start = at("07:30"), hours = 1, net = { picture = shaped("tall"), turn = 0 } })
eq(shape(D, at("08:10")), "-", "sideways, tall: never shown, never turned"); eq(D.store.deskclock.myday_picture, nil, "sideways, tall: not stamped sideways"); eq(D.store.deskclock.myday_upright_picture, MON, "sideways, tall: kept for upright")
D = clock("one entry, sideways, wide", { start = at("07:30"), hours = 1, net = { picture = shaped("wide"), turn = 0 } }); eq(shape(D, at("08:10")), "wide", "sideways, wide: shows"); eq(D.store.deskclock.myday_upright_picture, nil, "sideways, wide: the upright day untouched")
-- each slot keeps today's picture across turns
local n = 0
local function as_stands(x) n = n + 1; return { ok = true, bytes = 9, body = "p-" .. n .. ".png", shape = x.upright and "tall" or "wide" } end
D = clock("one entry, turned", { start = at("07:30"), hours = 2, net = { picture = as_stands, turn = 0 }, at = { { at("08:10"), turn(true) }, { at("08:40"), turn(false) }, { at("08:50"), turn(true) } } })
eq(shape(D, at("08:05")), "wide", "turned: sideways first"); eq(shape(D, at("08:11")), "-", "turned: upright has none yet"); eq(shape(D, at("08:31")), "tall", "turned: upright's own after its check")
eq(shape(D, at("08:41")), "wide", "turned back: the sideways one is still there"); eq(shape(D, at("08:51")), "tall", "and up again: the upright one too"); eq(pics(D), "08:00 08:30", "turned: no download on turning")
eq((D.store.deskclock.myday_picture_is or {}).name, "p-1.png", "turned: the sideways record"); eq((D.store.deskclock.myday_upright_picture_is or {}).name, "p-2.png", "turned: the upright record"); eq(D.pictures, 0, "turned: given back")
-- a day-old or missing picture in the other slot is never today's
local function side_file() local f = assert(io.open(SIDEPATH, "wb")); f:write(Sim.png(1648, 1236) .. "OLD"); f:close() end
D = clock("one entry, yesterday's sideways", { upright = true, settings = hours(8, 9, { myday_picture = "2026-12-13", myday_picture_is = { name = "p-0.png", bytes = 27 } }), start = at("07:30"), hours = 1.2, before = side_file, net = { picture = shaped("tall"), turn = 0 }, at = { { at("08:40"), turn(false) } } })
eq(shape(D, at("08:10")), "tall", "yesterday's: today's upright one shows"); eq(shape(D, at("08:41")), "-", "yesterday's: turned, the old sideways one never shows"); eq(D.store.deskclock.myday_picture, "2026-12-13", "yesterday's: not stamped as today's")
D = clock("one entry, sideways missing", { upright = true, settings = hours(8, 9, { myday_picture = MON, myday_picture_is = { name = "p-0.png", bytes = 27 } }), start = at("07:30"), hours = 1.2, net = { picture = shaped("tall"), turn = 0 }, at = { { at("08:40"), turn(false) } } })
eq(shape(D, at("08:41")), "-", "missing: none shows"); eq(D.active, true, "missing: goes on")
-- the same picture: known in its own slot, and that slot's day only
local function same_any(x) local h = x.online[#x.online].have; if h and h.name == "p-1.png" then return { ok = true, same = true, bytes = h.bytes, body = h.name } end return shaped("tall")() end
D = clock("one entry, the same", { upright = true, start = at("07:30"), hours = 26, net = { picture = same_any, turn = 0 } })
eq(D.online[2] and D.online[2].have and D.online[2].have.name, "p-1.png", "the same: known by name"); eq(shape(D, at("08:10", TUE)), "tall", "the same: today's the day after"); eq(D.store.deskclock.myday_picture, nil, "the same: the sideways day untouched")
D = clock("one entry, the same, sideways", { start = at("07:30"), hours = 26, net = { picture = same_any, turn = 0 } })
eq(D.store.deskclock.myday_upright_picture, TUE, "the same, sideways: its own slot's day, the upright one"); eq(D.store.deskclock.myday_picture, nil, "the same, sideways: never the sideways day"); eq(shape(D, at("08:10", TUE)), "-", "the same, sideways: still never shown sideways")
-- a square picture is for the way it stands; one whose size can't be read is a failure
D = clock("one entry, square", { upright = true, start = at("07:30"), hours = 1, net = { picture = shaped("square"), turn = 0 } }); eq(D.store.deskclock.myday_upright_picture, MON, "square, upright: for upright"); eq(D.store.deskclock.myday_picture, nil, "square: not sideways")
D = clock("one entry, unreadable", { upright = true, start = at("07:30"), hours = 1, net = { picture = function() return { ok = true, bytes = 9, body = "p-1.png", raw = true } end, turn = 0 } })
eq(D.store.deskclock.myday_upright_picture, nil, "unreadable: no upright day"); eq(D.store.deskclock.myday_picture, nil, "unreadable: no sideways day"); eq(((D.store.deskclock.myday_checks or {}).fails or 0) > 0, true, "unreadable: a failure")
-- the plan's own grid upright, and the strip's Sync, are no longer blocked
D = clock("one entry, upright, a plan's grid", { upright = true, plan = GRID(), start = at("07:30"), hours = 2, net = { no_plan = false, plan = function() return GRID() end, picture = shaped("tall"), turn = 0 } })
eq(asked(D, "picture"), "08:50", "one entry, a plan's grid: fetched upright"); eq(shape(D, at("08:51")), "tall", "one entry, a plan's grid: shown")
D = clock("one entry, closed in a download", { upright = true, start = at("07:30"), hours = 0.6, net = { picture = shaped("tall"), turn = 0 }, at = { { at("08:00:03"), function(x) x.ctl:stop() end } } })
eq(D.kills, NEWPATH .. " ", "one entry, closed: that download is stopped"); eq(D.store.deskclock.myday_upright_picture, nil, "one entry, closed: nothing stamped")
-- a new picture for the other way: kept, without a flash or reload of the one that shows
local m = 0
D = clock("one entry, the other way's picture", { start = at("07:30"), hours = 1.2, net = { picture = function() m = m + 1; return shaped(m == 1 and "wide" or "tall", "p-" .. m .. ".png")() end, turn = 0 } })
eq(frame(D, at("08:30:50")).mode, "ui", "the other way's picture: no flash"); eq(shape(D, at("08:31")), "wide", "the other way's picture: the shown one stays"); eq(D.loads, 1, "the other way's picture: the shown one isn't read again"); eq(D.store.deskclock.myday_upright_picture, MON, "the other way's picture: kept for upright")
-- a picture left aside is cleared when a download is stopped
D = clock("one entry, left aside", { upright = true, start = at("07:30"), hours = 0.6, net = { picture = shaped("tall"), turn = 0 }, before = function() local f = assert(io.open(NEWPATH, "wb")); f:write("x"); f:close() end, at = { { at("08:00:03"), function(x) x.ctl:stop() end } } })
eq(D.files.pictures[NEWPATH], nil, "left aside: removed when the download is stopped")
-- two entries and turn 0: the keys pick the slot; only turning stops
D = clock("two entries, turn 0, sideways tall", { start = at("07:30"), hours = 1.1, net = { picture = shaped("tall"), upright_key = "UP", turn = 0 } })
eq(keys(D), "08:00 OLD, 08:30 OLD", "two entries, turn 0: the main key sideways"); eq(D.online[1] and D.online[1].path, SIDEPATH, "two entries, turn 0: straight into its file"); eq(shape(D, at("08:10")), "-", "two entries, turn 0: a tall picture isn't turned for sideways"); eq(D.store.deskclock.myday_picture, MON, "two entries, turn 0: the key's slot")
D = clock("two entries, turn 0, upright", { upright = true, start = at("07:30"), hours = 1.1, net = { picture = shaped("tall"), upright_key = "UP", turn = 0 } }); eq(keys(D), "08:00 UP, 08:30 UP", "two entries, turn 0, upright: its key"); eq(whose(D, at("08:10")), "UP", "two entries, turn 0, upright: shown")

-- quiet from midnight to 6 PM: the screen to midnight, over the end of the date
D = clock("evening", { settings = hours(18, 0), start = at("17:30"), hours = 7.5, net = { picture = PICTURE } })
eq(asked(D), "18:00 18:30 19:00 19:30 20:00 20:30 21:00 21:30 22:00 22:30 23:00 23:30", "evening: checks"); eq(shows(D, at("17:59:30")), "-", "evening: not before"); eq(shows(D, at("18:00:30")), "box", "evening: shown"); eq(shows(D, at("23:59:30")), "box", "evening: to midnight"); eq(shows(D, at("00:00:30", TUE)), "-", "evening: gone at midnight"); eq(D.pictures, 0, "evening: given back")

-- when it shows
D = clock("never set", { settings = {}, start = at("07:30"), hours = 14, net = { picture = PICTURE } }); eq(asked(D), "", "never switched on: never online"); eq(#D.wakes > 800, true, "and it sleeps")
D = clock("off", { settings = { trmnl_on = false }, start = at("07:30"), hours = 3, net = { picture = PICTURE } }); eq(asked(D), "", "switched off: never online")
D = clock("damaged", { settings = { trmnl_on = "yes" }, start = at("07:30"), hours = 2, net = { picture = PICTURE } }); eq(asked(D), "", "damaged: off")
D = clock("opened in the afternoon", { start = at("15:00"), hours = 3, net = { picture = PICTURE } }); eq(asked(D), "", "opened in the afternoon: nothing to make up for")
D = clock("opened in the hours", { start = at("08:10"), hours = 0.4, net = { picture = PICTURE } }); eq(asked(D), "08:10 08:30", "opened in the hours: at once, then on the half hour"); eq(shows(D, at("08:12")), "box", "and shown")
D = clock("over midnight", { settings = hours(23, 1), start = at("22:30"), hours = 3, net = { picture = PICTURE } }); eq(asked(D), "23:00 23:30 00:00 00:30", "over midnight: checks"); eq(shows(D, at("22:59:30")), "-", "over midnight: before"); eq(shows(D, at("23:30")), "box", "over midnight: shown"); eq(shows(D, at("00:30", TUE)), "box", "after it, too"); eq(shows(D, at("01:00:30", TUE)), "-", "over midnight: over")
D = clock("from 0:00", { settings = hours(0, 1), start = at("23:30"), hours = 2, net = { picture = PICTURE } }); eq(asked(D), "00:00 00:30", "from 0:00: checks"); eq(shows(D, at("23:59:30")), "-", "from 0:00: before"); eq(shows(D, at("00:00:30", TUE)), "box", "from 0:00: shown"); eq(shows(D, at("01:00:30", TUE)), "-", "from 0:00: over")
D = clock("over 4 am", { settings = hours(3, 5), start = at("02:30", TUE), hours = 3, net = { picture = PICTURE } }); eq(shows(D, at("03:30", TUE)), "box", "over 4 am: before it"); eq(shows(D, at("04:30", TUE)), "box", "over 4 am: after it, with a new picture"); eq(shows(D, at("05:00:30", TUE)), "-", "over 4 am: over")
-- as it comes: Quiet at night from 0:00 to 7:00
D = clock("the usual quiet hours", { settings = { trmnl_on = true }, start = at("06:30"), hours = 18, net = { picture = PICTURE } })
eq(asked(D), "07:00 08:00 09:00 10:00 11:00 12:00 13:00 14:00 15:00 16:00 17:00 18:00 19:00 20:00 21:00 22:00 23:00", "usual: hourly from 7:00 to midnight, 17 a day"); eq(shows(D, at("06:59:30")), "-", "usual: not in the quiet hours"); eq(shows(D, at("07:00:30")), "box", "usual: from their end"); eq(shows(D, at("23:59:30")), "box", "usual: to their start"); eq(shows(D, at("00:00:30", TUE)), "-", "usual: then the clock"); eq(D.pictures, 0, "usual: given back")
-- Quiet at night off: all day, and never more than 24 checks in a day
-- Checks per plan day: the requests of one check (its tries, a plan and a picture) come within a minute.
local function per_day(D)
    local n, last = {}, -math.huge
    for _, x in ipairs(D.online) do
        if x.t - last > 60 then local d = Plan.day_of(x.t); n[d] = (n[d] or 0) + 1 end
        last = x.t
    end
    local most = 0; for _, c in pairs(n) do most = math.max(most, c) end; return most, n[MON] or 0
end
D = clock("quiet off", { settings = hours(8, 8), start = at("04:00"), hours = 24.5, net = { picture = PICTURE } })
local most, mon = per_day(D); eq(mon, 24, "quiet off: hourly, all day"); eq(most <= 24, true, "quiet off: never more than 24 a day: " .. most)
for _, t in ipairs({ at("04:00:30"), at("12:00"), at("23:59:30"), at("02:00", TUE), at("03:59:30", TUE), at("04:00:40", TUE) }) do eq(shows(D, t), "box", "quiet off: shown at " .. os.date("%d %H:%M", t)) end
D = clock("quiet off, server away", { settings = hours(8, 8), start = at("04:00"), hours = 24.5, net = {} })
most, mon = per_day(D); eq(mon, 11, "quiet off, away: 11 checks, not 24")
D = clock("quiet off, with a plan's address", { settings = hours(8, 8), plan = plan(), start = at("04:00"), hours = 24.5, net = { no_plan = false, plan = function() return plan() end, picture = PICTURE } })
most, mon = per_day(D); eq(most <= 24, true, "quiet off, plan too: never more than 24 a day: " .. most); eq(mon > 20, true, "quiet off, plan too: about hourly: " .. mon)
D = clock("battery low", { battery = 10, start = at("07:30"), hours = 2, net = { picture = PICTURE } }); eq(asked(D), "08:00", "battery low: one a day")
D = clock("Wi-Fi was off", { wifi = 0, start = at("07:30"), hours = 2, net = { picture = PICTURE } }); eq(asked(D), "", "Wi-Fi was off: never online"); eq(D.ctl:onlineText(D.wall), "no updates: Wi-Fi was off", "Wi-Fi was off: says so")

-- failures are about the picture
D = clock("server away", { settings = hours(8, 12), start = at("07:30"), hours = 2, net = {} }); eq(D.store.deskclock.myday_checks.fails >= 4, true, "server away: counted"); eq(D.ctl:onlineText(D.wall), "screen not updated", "server away: the strip says so"); eq(shows(D, at("08:30")), "-", "server away: the clock")
local n = 0; D = clock("server away later", { settings = hours(8, 12), start = at("07:30"), hours = 2, net = { picture = function() n = n + 1; if n == 1 then return PICTURE() end end } }); eq(D.ctl:onlineText(D.wall), "screen from 08:00", "away later: since when"); eq(shows(D, at("09:10")), "box", "away later: the one it has stays")
D = clock("log", { start = at("07:30"), hours = 0.6, net = { log = true, picture = PICTURE, status = function() return "" end } }); eq(asked(D, "status"), "08:00", "log: told"); for _, x in ipairs(D.online) do if x.what == "status" then eq(x.result.pictures_only and x.result.ok, true, "log: about the picture") end end
D = clock("closed in a check", { start = at("07:30"), hours = 0.6, net = { picture = PICTURE, connect = 10 }, at = { { at("08:00:12"), function(x) x.ctl:stop() end } } }); eq(D.switched, nil, "closed in a check: Wi-Fi left alone"); eq(D.store.deskclock.myday_checks.fails, 0, "closed in a check: not a failure")
D = clock("closed after the picture", { start = at("07:30"), hours = 0.6, net = { picture = PICTURE }, at = { { at("08:00:20"), function(x) x.ctl:stop() end } } }); eq(hm(D.store.deskclock.myday_checks.ok_at), "08:00", "closed after the picture: it worked")

-- the same picture again isn't downloaded, and counts for today
local function same(x) local h = x.online[#x.online].have; if h and h.name == "p-1.png" then return { ok = true, same = true, bytes = h.bytes, body = h.name } end return PICTURE() end
D = clock("the same picture", { start = at("07:30"), hours = 26, net = { picture = same } }); eq(D.online[1].have, nil, "the same: none at first"); eq(D.online[2].have and D.online[2].have.name, "p-1.png", "the same: then it's known by name"); eq(D.online[2].have and D.online[2].have.bytes, 9, "the same: and size"); eq(frame(D, at("08:20:50")).mode, "ui", "the same: no flash for it"); eq(D.loads, 2, "the same: read once a day"); eq(shows(D, at("08:10", TUE)), "box", "the same: counts as today's the day after")
D = clock("another picture", { start = at("07:30"), hours = 1.45, net = { picture = PICTURE } }); eq(D.loads, 2, "another one: shown each time")
D = clock("a damaged picture", { start = at("07:30"), hours = 1.2, net = { picture = same, damaged = true } }); eq(shows(D, at("08:10")), "-", "damaged: the clock"); eq(D.online[2].have, nil, "damaged: not taken for the same"); eq(D.active, true, "damaged: goes on")
D = clock("damaged memory", { settings = hours(8, 9, { myday_picture_is = "x", myday_picture = 5 }), start = at("07:30"), hours = 1, net = { picture = same } }); eq(D.online[1].have, nil, "damaged memory: none"); eq(shows(D, at("08:10")), "box", "damaged memory: no harm")

-- plans and reminders
local function bus(t) t.items.bus = { at = "08:40", text = "Bus", remind = { before = 10, text = "Bus!" } } end
D = clock("a reminder", { settings = { trmnl_on = true }, plan = plan(bus), start = at("07:30"), hours = 1.7, net = { picture = PICTURE } }); eq(shows(D, at("08:29:30")), "box", "a reminder: the picture before"); eq(frame(D, at("08:35")).view.reminder ~= nil, true, "a reminder wins"); eq(shows(D, at("08:35")), "-", "a reminder takes the whole screen"); eq(shows(D, at("08:41")), "box", "then the picture again"); eq(shows(D, at("09:05")), "box", "a plan file by hand works, too")
D = clock("a plan with a grid", { settings = { trmnl_on = true }, plan = GRID("10:00", "11:00"), start = at("07:30"), hours = 4, net = { picture = PICTURE, no_box = true } }); eq(shows(D, at("08:10")), "-", "a plan with a grid: the switch doesn't count"); eq(shows(D, at("10:10")), "-", "there a picture without a box is never shown"); eq(line(D, at("10:10")), "Lunch", "but the normal clock"); eq(asked(D), "09:50 10:20 10:50", "fetched around the plan's window")
D = clock("plan's address and the screen", { settings = { trmnl_on = true }, plan = plan(), start = at("07:30"), hours = 6, net = { no_plan = false, plan = function() return plan() end, picture = PICTURE } }); eq(asked(D, "plan"), "07:30 07:50 09:00 10:00 11:00 12:00 12:30 13:00", "with a plan's address: its times, and hourly for the screen"); eq(asked(D, "picture"), asked(D, "plan"), "and the picture each time"); eq(shows(D, at("08:10")), "box", "full size")
D = clock("by hand, hours never set", { settings = {}, plan = plan(), start = at("07:30"), hours = 2, net = { no_plan = false, plan = function() return plan() end, picture = PICTURE } }); eq(asked(D, "picture"), "", "written by hand, no hours: nothing new"); eq(shows(D, at("08:10")), "-", "nothing new to see")
D = clock("a mistake in the plan", { plan = "{ v = 1 }", start = at("07:52"), hours = 0.4, net = { picture = PICTURE } }); eq(line(D, at("07:59:10")), "New list has a mistake", "a mistake in the plan is still said"); eq(shows(D, at("08:10")), "box", "and the picture shows")
-- the window changes hands at 4 am: a picture without a box must not stay for the plan's own window
D = clock("from the hours to the plan's grid", { settings = hours(3, 5), plan = plan(function(t) t.dates = { [TUE] = { grid = { { from = "04:00", to = "06:00" } } } } end), start = at("02:30", TUE), hours = 2.5, net = { picture = PICTURE, no_box = true } }); eq(shows(D, at("03:30", TUE)), "-", "the hours: not without a box either"); eq(shows(D, at("04:30", TUE)), "-", "then the plan's window: not without a box"); eq(D.pictures, 0, "given back")

-- taps, and code that breaks
D = clock("tapped", { start = at("07:30"), hours = 1, net = { picture = PICTURE }, at = { { at("08:10:02"), "press" }, { at("08:10:20"), "tap" }, { at("08:10:22"), function(x) x.strip = x.ctl:controlsVisible() end } } }); eq(D.strip, true, "tapped: the controls show over it")
D = clock("picture code breaks", { errors = true, start = at("07:30"), hours = 1, net = { picture = PICTURE }, before = function(m) m.deskclock_picture.load = function() error("boom") end end }); eq(D.active, true, "picture code breaks: the clock goes on"); eq(#D.errors, 1, "said once")

Sim.clean()
print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
