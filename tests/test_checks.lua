-- My day: when the clock goes online (deskclock_checks.lua) and the parts of
-- a plan that say so (fetch, grid in deskclock_plan.lua).
-- Run: cd tests && TZ=UTC luajit test_checks.lua
package.path = "./?.lua;../?.lua;" .. package.path
local F = require("myday_fixture")
local P = require("deskclock_plan")
local C = require("deskclock_checks")
local at = F.at
local MON, TUE, WED, SUN = "2026-12-14", "2026-12-15", "2026-12-16", "2026-12-13"

local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else
        fail = fail + 1
        print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b)))
    end
end
local function make(change)
    local t = F.base(); t.dates = nil; change(t)
    return P.check(t, 700)
end
local function plan_of(change) local p, err = make(change); if not p then error("plan refused: " .. tostring(err), 2) end return p end
local function fetch(list, dates) return plan_of(function(t) t.fetch = list; t.dates = dates end) end
local function hm(list) local t = {}; for i, x in ipairs(list) do t[i] = os.date("%H:%M", x) end return table.concat(t, " ") end
local OPTS = { quiet_from = 0, quiet_to = 7 }
local function times(plan, date, opts) return hm(C.times(plan, date or MON, opts or OPTS)) end

-- the list in the plan
local DEFAULT = "07:50 12:30 16:50 20:30"
eq(times(nil), DEFAULT, "no plan yet: the usual times"); eq(times(fetch(nil)), DEFAULT, "nothing said: the usual times")
eq(times(fetch({ "16:50", "08:00" })), "08:00 16:50", "exact minutes, sorted")
eq(times(fetch({ "07:50", "12:30", { from = "16:30", to = "17:10", every = 20 }, "20:30" })), "07:50 12:30 16:30 16:50 17:10 20:30", "a repeat, its end included")
eq(times(fetch({ { from = "16:30", to = "17:05", every = 20 } })), "16:30 16:50", "a repeat that doesn't meet its end")
local wd = fetch({ "12:30", { from = "16:30", to = "16:50", every = 20, days = "mon-fri" } })
eq(times(wd), "12:30 16:30 16:50", "weekday repeat on Monday"); eq(times(wd, SUN), "12:30", "and on Sunday")
local dated = fetch({ "12:30" }, { [WED] = { fetch = { "15:15" } }, [TUE] = { items = { run = { off = true } } } })
eq(times(dated, WED), "15:15", "one date: its list instead"); eq(times(dated), "12:30", "other dates unchanged"); eq(times(dated, TUE), "12:30", "a date without a list keeps the usual one")

-- the clock's own limits win
eq(times(fetch({})), "07:50", "none asked for: still one"); eq(times(fetch({ "03:00", "00:30", "06:59" })), "07:50", "only in quiet hours: still one")
eq(times(fetch({ "06:59", "07:00", "23:59", "00:00" })), "07:00 23:59", "none in quiet hours")
eq(times(fetch({}), MON, { quiet_from = 0, quiet_to = 9 }), "09:50", "that one waits for the end of quiet hours")
eq(times(fetch({ "01:00" }), MON, { quiet_from = 3, quiet_to = 3 }), "01:00", "no quiet hours")
eq(times(fetch({ "12:00", "12:10", "12:15", "12:29", "12:30" })), "12:00 12:15 12:30", "at least 15 minutes apart")

-- grid windows
local grid = plan_of(function(t) t.grid = { { from = "08:00", to = "09:00" }, { from = "22:00", to = "05:00", days = "mon" } }; t.dates = { [WED] = { grid = { { from = "15:00", to = "16:00" } } }, [TUE] = { grid = {} } } end)
local function on(date, t) return P.grid_on(grid, at(date, t)) end
eq(on(MON, "07:59"), false, "before"); eq(on(MON, "08:00"), true, "starts"); eq(on(MON, "08:59:59"), true, "last second"); eq(on(MON, "09:00"), false, "over")
eq(on(TUE, "03:00"), true, "over midnight"); eq(on(TUE, "04:30"), true, "and over 4 am"); eq(on(SUN, "23:00"), false, "not on Sunday")
eq(on(WED, "08:30"), false, "one date: its list instead"); eq(on(WED, "15:30"), true, "its window"); eq(on(TUE, "08:30"), false, "an empty list: none that day")
eq(P.grid_on(plan_of(function() end), at(MON, "08:30")), false, "a plan without a grid")
local ch = {}; for _, t in ipairs(P.grid_changes(grid, at(MON, "12:00"))) do ch[os.date("%d %H:%M", t)] = true end
eq(ch["14 08:00"] and ch["14 09:00"] and ch["14 22:00"], true, "when it can change")
eq(P.grid_between(grid, at(MON, "07:50"), at(MON, "12:30")), true, "one starts before the next check")
eq(P.grid_between(grid, at(MON, "08:30"), at(MON, "12:30")), true, "one is running"); eq(P.grid_between(grid, at(MON, "12:30"), at(MON, "16:50")), false, "none until the next check")
eq(P.grid_between(grid, at(MON, "07:00"), at(MON, "08:00")), false, "one that starts with the next check can wait for it")

-- hours picked in the menu are a window, too, on days the plan has none of its own
local function with(plan, from, to) return P.with_hours(plan, from, to) end
local function kind(plan, date, t) return plan and P.grid_at(plan, at(date, t)) or "-" end
do
    local none = with(nil, 8, 9); eq(kind(none, MON, "07:59:59"), "-", "hours: before"); eq(kind(none, MON, "08:00"), "hours", "hours: without any plan"); eq(kind(none, SUN, "08:59"), "hours", "hours: every day"); eq(kind(none, MON, "09:00"), "-", "hours: over")
    eq(with(nil, 8, 8), nil, "the same hour twice: off"); eq(with(nil, nil, nil), nil, "never set: off")
    for _, bad in ipairs({ "8", -1, 24, 8.5, 0 / 0, {}, true }) do eq(with(nil, bad, 9), nil, "damaged: off " .. tostring(bad)); eq(with(nil, 9, bad), nil, "damaged end: off " .. tostring(bad)) end
    eq(with(grid, 8, 8), grid, "off: the plan as it is"); eq(with(grid, "x", 9), grid, "damaged: the plan as it is")
    local night = with(nil, 23, 1); eq(kind(night, MON, "23:00"), "hours", "over midnight"); eq(kind(night, TUE, "00:59"), "hours", "over midnight: after it"); eq(kind(night, TUE, "01:00"), "-", "over midnight: over"); eq(kind(night, MON, "22:59"), "-", "over midnight: before")
    eq(kind(with(nil, 0, 1), TUE, "00:30"), "hours", "from 0:00"); eq(kind(with(nil, 0, 1), MON, "23:59"), "-", "from 0:00: before"); eq(kind(with(nil, 22, 0), MON, "23:59"), "hours", "to 0:00"); eq(kind(with(nil, 22, 0), TUE, "00:00"), "-", "to 0:00: over")
    local over = with(nil, 23, 5); eq(kind(over, TUE, "03:59"), "hours", "over 4 am"); eq(kind(over, TUE, "04:59"), "hours", "over 4 am: after it"); eq(kind(over, TUE, "05:00"), "-", "over 4 am: over")
    local both = with(grid, 8, 10); eq(kind(both, MON, "08:30"), "plan", "a plan with a grid: only that counts"); eq(kind(both, MON, "09:30"), "-", "not the hours"); eq(kind(both, WED, "08:30"), "-", "a date's grid: too"); eq(kind(both, TUE, "08:30"), "-", "an empty one: no pictures that day")
    local dated_grid = with(plan_of(function(t) t.dates = { [WED] = { grid = { { from = "15:00", to = "16:00" } } } } end), 8, 9); eq(kind(dated_grid, MON, "08:30"), "hours", "only one date has a grid: the hours on the others"); eq(kind(dated_grid, WED, "08:30"), "-", "but not on that one"); eq(kind(dated_grid, WED, "15:30"), "plan", "its own window")
    eq(kind(with(plan_of(function(t) t.grid = {} end), 8, 9), MON, "08:30"), "-", "an empty grid says: none")
    eq(P.grid_between(both, at(MON, "07:00"), at(MON, "12:00"), "hours"), false, "asked for the hours alone: none here"); eq(P.grid_between(none, at(MON, "07:00"), at(MON, "12:00"), "hours"), true, "here they are")
    eq(#P.day_items(with(plan_of(function() end), 8, 9), MON), 6, "the rest of the plan is still there")
end
-- without a plan's address there's only the picture to fetch: shortly before the window, then every half hour
local PIC = { quiet_from = 0, quiet_to = 7, pictures_only = true }
local FREE = { quiet_from = 3, quiet_to = 3, pictures_only = true }
eq(times(with(nil, 8, 9), MON, PIC), "07:50 08:20 08:50", "pictures: around the hours"); eq(times(nil, MON, PIC), "", "no hours: nothing to fetch"); eq(times(plan_of(function() end), MON, PIC), "", "a plan without a grid: nothing either")
eq(times(with(nil, 8, 9)), DEFAULT, "a plan's address, but no server: the usual times"); eq(times(with(fetch({ "08:00" }), 8, 9), MON, PIC), "08:00 08:20 08:50", "times given in a plan file count, too"); eq(times(grid, MON, PIC), "07:50 08:20 08:50 21:50 22:20 22:50 23:20 23:50", "a plan's grid: the same, but not in quiet hours")
eq(times(with(nil, 7, 8), MON, PIC), "07:00 07:30", "quiet just before: at its start"); eq(times(with(nil, 6, 8), MON, PIC), "07:00 07:30", "quiet at first: when that ends"); eq(times(with(nil, 1, 3), MON, PIC), "", "quiet all the time: none")
eq(times(with(nil, 23, 1), MON, FREE), "22:50 23:20 23:50 00:20 00:50", "over midnight"); eq(times(with(nil, 0, 1), MON, FREE), "23:50 00:20 00:50", "from 0:00"); eq(times(with(nil, 4, 5), MON, FREE), "04:00 04:30", "from 4:00: not on the day before, its picture wouldn't count")
eq(times(with(nil, 23, 5), MON, FREE), "04:00 04:30 22:50 23:20 23:50 00:20 00:50 01:20 01:50 02:20 02:50 03:20 03:50", "over 4 am: a new day needs a new picture")
do local long = C.times(with(nil, 7, 23), MON, PIC); eq(os.date("%H:%M", long[1]), "07:00", "a long window"); eq(#long, 16, "a long window: every hour, so the day's 24 last"); eq(#C.times(with(nil, 8, 7), MON, FREE) <= 24, true, "a very long one") end
eq(C.next(nil, nil, at(MON, "07:00"), PIC), nil, "nothing to fetch: never online")
-- the hours Connect starts with, 6 PM to midnight: right up to the quiet hours
do
    local evening = with(nil, 18, 0)
    eq(kind(evening, MON, "17:59:59"), "-", "evening: before"); eq(kind(evening, MON, "18:00"), "hours", "evening: from 18:00"); eq(kind(evening, MON, "23:59:59"), "hours", "evening: up to midnight"); eq(kind(evening, TUE, "00:00"), "-", "evening: over at 0:00"); eq(kind(evening, TUE, "04:00"), "-", "evening: not again after 4 am")
    local HALF = "17:50 18:20 18:50 19:20 19:50 20:20 20:50 21:20 21:50 22:20 22:50 23:20 23:50"
    eq(times(evening, MON, PIC), HALF, "evening: a picture every half hour, none in the quiet hours from 0:00"); eq(times(evening, MON, FREE), HALF, "evening: none from 0:00 on without quiet hours, either")
    eq(times(evening, MON, { quiet_from = 0, quiet_to = 7, pictures = true }), "07:50 12:30 16:50 17:50 18:20 18:50 19:20 19:50 20:30 20:50 21:20 21:50 22:20 22:50 23:20 23:50", "evening: with the plan's checks, 16 a day")
    eq(C.next(evening, { day = MON, checks = 13, last = at(MON, "23:50") }, at(TUE, "00:05"), PIC), at(TUE, "17:50"), "evening: after midnight the next one is in the afternoon")
end
-- with a plan's address as well: hours picked in the menu get their own pictures, between the plan's times
do
    local BOTH, OPEN = { quiet_from = 0, quiet_to = 7, pictures = true }, { quiet_from = 3, quiet_to = 3, pictures = true }
    eq(times(with(nil, 14, 15), MON, BOTH), "07:50 12:30 13:50 14:20 14:50 16:50 20:30", "both: the usual times, and around the hours")
    eq(times(with(nil, 8, 9), MON, BOTH), "07:50 08:20 08:50 12:30 16:50 20:30", "both: one check does for two")
    eq(times(with(fetch({ "14:00", "14:25" }), 14, 15), MON, BOTH), "14:00 14:25 14:50", "both: the plan's own times stay exact, 15 minutes around them free")
    eq(times(with(nil, 5, 7), MON, OPEN), "04:50 05:20 05:50 06:20 06:50 07:50 12:30 16:50 20:30", "both: hours before the first usual check")
    eq(times(with(nil, 1, 3), MON, BOTH), DEFAULT, "both: hours in quiet hours add nothing"); eq(times(nil, MON, BOTH), DEFAULT, "both: no hours, nothing more")
    eq(times(with(plan_of(function(t) t.grid = { { from = "10:00", to = "11:00" } } end), 14, 15), MON, BOTH), DEFAULT, "both: a plan that says when to show the screen decides, hours don't count")
    local long = C.times(with(nil, 8, 18), MON, BOTH); eq(#long <= 22, true, "both: long hours, room left for second tries: " .. #long); eq(hm(long):find("20:30", 1, true) ~= nil, true, "both: the evening's check still comes")
    local many = {}; for h = 0, 23 do many[#many + 1] = ("%02d:40"):format(h) end
    local full = C.times(with(fetch(many), 8, 20), MON, OPEN); eq(#full, 24, "both: never more than 24"); eq(os.date("%H:%M", full[24]), "03:40", "both: and the plan's own are all there")
    local sorted = true; for i = 2, #full do sorted = sorted and full[i] - full[i - 1] >= 900 end; eq(sorted, true, "both: in order, 15 minutes apart")
end
-- Show TRMNL screen on: from the end of Quiet at night to its start; without quiet hours, all day
do
    local function on(plan, qf, qt) return P.with_screen(plan, qf, qt) end
    local day = on(nil, 0, 7)
    eq(kind(day, MON, "06:59:59"), "-", "screen on: not in the quiet hours"); eq(kind(day, MON, "07:00"), "hours", "screen on: from Quiet's end"); eq(kind(day, MON, "23:59:59"), "hours", "screen on: up to Quiet's start"); eq(kind(day, TUE, "00:00"), "-", "screen on: over when Quiet starts")
    eq(times(day, MON, PIC), "07:00 08:00 09:00 10:00 11:00 12:00 13:00 14:00 15:00 16:00 17:00 18:00 19:00 20:00 21:00 22:00 23:00", "screen on: hourly, 17 a day")
    local late = on(nil, 22, 6); eq(kind(late, MON, "06:00"), "hours", "screen on: other quiet hours"); eq(kind(late, MON, "21:59"), "hours", "up to them"); eq(kind(late, MON, "22:00"), "-", "then quiet")
    local all = on(nil, 3, 3)
    for _, t in ipairs({ "04:00", "12:00", "23:59" }) do eq(kind(all, MON, t), "hours", "no quiet hours: all day, " .. t) end
    eq(kind(all, TUE, "03:59:59"), "hours", "no quiet hours: up to 4 am"); eq(kind(all, TUE, "04:00"), "hours", "and on the next day")
    for _, bad in ipairs({ "x", -1, 24, 7.5, {} }) do eq(kind(on(nil, bad, 7), MON, "02:00"), "hours", "damaged quiet hours: all day " .. tostring(bad)) end
    eq(kind(on(grid, 3, 3), MON, "09:30"), "-", "a plan's grid still decides"); eq(kind(on(grid, 3, 3), MON, "08:30"), "plan", "its own window")
    local whole = C.times(all, MON, FREE); eq(#whole, 24, "all day: 24 pictures"); eq(hm(whole):sub(1, 11), "04:00 05:00", "all day: from the start of the day")
    local apart = true; for i = 2, #whole do apart = apart and whole[i] - whole[i - 1] >= 900 end; eq(apart, true, "all day: never twice at once")
    local many = {}; for h = 0, 23 do many[#many + 1] = ("%02d:40"):format(h) end
    eq(#C.times(on(fetch(many), 3, 3), MON, { quiet_from = 3, quiet_to = 3, pictures = true }), 24, "all day with a plan's 24: still 24")
    eq(#C.times(on(nil, 3, 3), MON, { quiet_from = 3, quiet_to = 3, pictures = true }) <= 24, true, "all day with the usual checks: at most 24")
    -- a day's checks, if check i works when works(i) says so
    local function count(works)
        local st, t, n = nil, at(MON, "04:00"), 0
        while true do
            local nx = C.next(all, st, t, FREE)
            if not nx or P.day_of(nx) ~= MON then return n end
            n = n + 1; t = nx; st = C.began(st, t); st = C.ended(st, t + 60, works(n)); t = t + 60
        end
    end
    eq(count(function(i) return i % 2 == 0 end), 24, "all day, only second tries work: the limit of 24 holds")
    eq(count(function() return false end), 11, "all day, every check failing: two with their second tries, then every 3 hours")
end

-- mistakes
local function bad(want, change) local p, err = make(change); eq(p, nil, "refused: " .. want); eq(tostring(err):find(want, 1, true) ~= nil, true, want .. " <- " .. tostring(err)) end
bad("fetch: must be a list", function(t) t.fetch = "07:50" end); bad("fetch: must be a list", function(t) t.fetch = { from = "07:50" } end)
bad("fetch 2: must be a time like 18:10", function(t) t.fetch = { "07:50", "7:50" } end); bad("fetch 1: must be a time like 18:10", function(t) t.fetch = { 750 } end)
bad("fetch 1: to must be a time", function(t) t.fetch = { { from = "07:50", every = 20 } } end); bad("fetch 1: every must be a whole number from 15 to 720", function(t) t.fetch = { { from = "07:50", to = "08:50", every = 5 } } end)
bad("fetch 1: every must", function(t) t.fetch = { { from = "07:50", to = "08:50" } } end); bad("fetch 1: to must be later than from", function(t) t.fetch = { { from = "09:00", to = "08:00", every = 20 } } end)
bad('fetch 1: unknown key "at"', function(t) t.fetch = { { at = "09:00" } } end); bad("fetch: more than 24", function(t) t.fetch = {}; for i = 1, 25 do t.fetch[i] = "07:50" end end)
bad("grid: must be a list", function(t) t.grid = true end); bad("grid 1: from must be a time", function(t) t.grid = { { to = "08:00" } } end)
bad('grid 1: unknown key "face"', function(t) t.grid = { { from = "07:00", to = "08:00", face = "serif" } } end); bad("grid: more than 10", function(t) t.grid = {}; for i = 1, 11 do t.grid[i] = { from = "07:00", to = "08:00" } end end)
bad("grid 1: from and to are the same", function(t) t.grid = { { from = "08:00", to = "08:00" } } end)
bad("2026-12-16 fetch 1: must be a time", function(t) t.dates = { [WED] = { fetch = { "x" } } } end); bad("2026-12-16 grid: must be a list", function(t) t.dates = { [WED] = { grid = 1 } } end)

-- when the next check is due, with the memory of the ones so far
local PLAN = fetch({ "07:50", "12:30", "16:50" })
local function due(st, date, t, opts, plan) local x = C.next(plan or PLAN, st, at(date, t), opts or OPTS); return x and os.date("%d %H:%M", x) end
local function tried(date, t, ok, st) st = C.began(st, at(date, t)); return C.ended(st, at(date, t) + 25, ok) end
eq(due(nil, MON, "07:00"), "14 07:50", "the first of the day"); eq(due(nil, MON, "07:50:01"), "14 07:50", "due now")
local st = tried(MON, "07:50:01", true)
eq(due(st, MON, "07:50:40"), "14 12:30", "done: the next one"); eq(due(st, MON, "12:30:01"), "14 12:30", "due")
eq(due(st, MON, "14:00"), "14 12:30", "missed while the clock was closed: due when it opens"); eq(due(st, MON, "18:00"), "14 12:30", "two missed ...")
st = tried(MON, "18:00", true, st); eq(due(st, MON, "18:01"), "15 07:50", "... are one check"); eq(st.checks, 2, "counted")
eq(due(nil, TUE, "00:30"), "15 07:50", "yesterday evening's is not made up for at night"); eq(due(nil, TUE, "03:59"), "15 07:50", "nor just before 4"); eq(due(st, TUE, "05:00"), "15 07:50", "nor early in the morning")
st = tried(MON, "12:40", true); eq(due(st, MON, "12:41", nil, fetch({ "12:30", "12:50" })), "14 12:55", "15 minutes after a late one")
-- failures: once more after 5 minutes, then the next planned one
st = tried(MON, "12:30:01", false); eq(st.fails, 1, "failed"); eq(due(st, MON, "12:31"), "14 12:35", "again after 5 minutes"); eq(due(st, MON, "13:00"), "14 12:35", "also when that was missed")
st = tried(MON, "12:35:01", false, st); eq(st.fails, 2, "twice"); eq(due(st, MON, "12:36"), "14 16:50", "then the next planned one")
st = tried(MON, "16:50:01", false, st); eq(st.fails, 3, "three"); eq(due(st, MON, "16:51"), "14 16:55", "each planned one gets its second try")
st = tried(MON, "16:55:01", true, st); eq(st.fails, 0, "worked again"); eq(os.date("%H:%M", st.ok_at), "16:55", "when it last worked"); eq(due(st, MON, "16:56"), "15 07:50", "tomorrow")
st = tried(MON, "23:58", false); eq(due(st, MON, "23:59"), "15 07:50", "no second try in quiet hours")
st = tried(MON, "16:50", false); st = C.began(st, at(TUE, "07:50")); eq(st.checks, 1, "a new day counts from zero"); eq(st.fails, 1, "failures in a row go on over days")
-- the server stays away: from the fourth failure in a row, planned times 3 hours apart and no second try
do
    local HOURLY = fetch({ "07:00", "08:00", "09:00", "10:00", "11:00", "12:00", "13:00", "22:00" })
    local function away(fails, t, date) return { day = date or MON, checks = 4, fails = fails, last = at(date or MON, t) } end
    for _, c in ipairs({
        { 3, "08:05", "08:06", "14 09:00", "three failures: as planned" },
        { 4, "08:05", "08:06", "14 12:00", "four: the first planned time 3 hours on" },
        { 4, "09:00", "09:01", "14 12:00", "3 hours exactly is enough" },
        { 4, "08:05", "09:30", "14 12:00", "opened again in between: still not before" },
        { 4, "08:05", "12:40", "14 12:00", "that one missed: due" },
        { 4, "13:00", "13:01", "14 22:00", "never at an unplanned time" },
        { 9, "22:00", "22:01", "15 07:00", "then the next morning" },
    }) do eq(due(away(c[1], c[2]), MON, c[3], nil, HOURLY), c[4], "away, " .. c[5]) end
    local NIGHT = { quiet_from = 0, quiet_to = 0 }
    eq(due(away(4, "23:30"), MON, "23:31", NIGHT, fetch({ "04:00", "05:00", "23:30" })), "15 04:00", "away, over the end of the day")
    eq(due(away(4, "03:30", MON), TUE, "03:31", NIGHT, fetch({ "04:00", "05:00", "07:00" })), "14 07:00", "away, nor too soon in the new day")
    local s = tried(MON, "09:00", false, away(3, "08:05")); eq(s.fails, 4, "the fourth"); eq(s.again, nil, "gets no second try")
    s = C.ended(C.began(away(4, "08:05"), at(MON, "12:00")), at(MON, "12:01"), nil); eq(due(s, MON, "12:02", nil, HOURLY), "14 12:05", "away, cut short: that one still does")
    s = tried(MON, "12:00", true, away(9, "08:05")); eq(due(s, MON, "12:01", nil, HOURLY), "14 13:00", "it worked: as planned again")
    eq(due(away(9, "07:50"), MON, "07:51"), "14 12:30", "the usual times are far enough apart already")
end
-- pictures alone: one that was missed is only made up for while it would still show
do
    local plan = with(nil, 8, 9)
    local function pic(st_, t, date) local x = C.next(plan, st_, at(date or MON, t), PIC); return x and os.date("%d %H:%M", x) end
    eq(pic(nil, "07:00"), "14 07:50", "pictures: the first"); eq(pic(nil, "07:55"), "14 07:50", "opened just before the window: due"); eq(pic(nil, "08:40"), "14 07:50", "opened in it: due"); eq(pic(nil, "15:00"), "15 07:50", "opened long after it: tomorrow"); eq(pic(nil, "09:00"), "15 07:50", "opened at its end: tomorrow")
    local x = tried(MON, "07:50:01", false); eq(pic(x, "07:51"), "14 07:55", "a failed one: again after 5 minutes"); x = tried(MON, "07:50:01", true); eq(pic(x, "07:51"), "14 08:20", "then in the window"); x = tried(MON, "08:50:01", true, x); eq(pic(x, "08:51"), "15 07:50", "then tomorrow")
    eq(os.date("%d %H:%M", C.next(plan, x, at(MON, "08:51"), { quiet_from = 0, quiet_to = 7, pictures_only = true, low = true })), "15 07:50", "low battery: one a day")
end
-- battery
local LOW = { quiet_from = 0, quiet_to = 7, low = true }
eq(due(nil, MON, "07:00", LOW), "14 07:50", "low battery: one a day"); st = tried(MON, "07:50", false); eq(due(st, MON, "07:56", LOW), "15 07:50", "and no second try"); eq(due(st, TUE, "07:51", LOW), "15 07:50", "tomorrow again")
-- 24 in all, also with second tries
st = { day = MON, checks = 24, fails = 1, last = at(MON, "12:30"), again = at(MON, "12:35") }; eq(due(st, MON, "12:36"), "15 07:50", "24 a day, then tomorrow")
eq(C.paused(st, at(MON, "12:36"), {}), "limit", "and says so"); eq(C.paused(st, at(TUE, "07:00"), {}), nil, "a new day"); eq(C.paused({ day = MON, checks = 23 }, at(MON, "12:36"), {}), nil, "23: one is left"); eq(C.paused(nil, at(MON, "12:36"), {}), nil, "none so far")
eq(C.paused({ day = MON, checks = 1 }, at(MON, "12:36"), { low = true }), "low", "low battery: today's was used"); eq(C.paused(nil, at(MON, "12:36"), { low = true }), nil, "low battery: today's is left"); eq(C.paused({ day = MON, checks = 1 }, at(MON, "12:36"), {}), nil, "battery fine: goes on"); eq(C.paused("x", at(MON, "12:36"), {}), nil, "paused: junk memory")
-- odd memory and odd clocks
eq(due({ day = MON, checks = 1, last = at(TUE, "12:00") }, MON, "12:30"), "14 07:50", "a last check in the future is ignored"); eq(due("x", MON, "07:00"), "14 07:50", "junk memory"); eq(due({ day = 5, checks = "x" }, MON, "07:00"), "14 07:50", "more junk")
st = C.began(nil, at(MON, "07:50")); eq(due(st, MON, "07:51"), "14 12:30", "KOReader died in the middle of a check: not again at once")
-- cut short (the Kindle went to sleep, the clock closed): not the server's fault
st = C.ended(C.began(nil, at(MON, "07:50")), at(MON, "07:51"), nil); eq(st.fails, 0, "cut short: not a failure"); eq(due(st, MON, "07:52"), "14 07:55", "but one more try")
st = C.ended(C.began(st, at(MON, "07:55")), at(MON, "07:56"), nil); eq(due(st, MON, "07:57"), "14 12:30", "only one")
-- more than 24 a day is a mistake in the plan, not silently cut off
local function says(list, dates) local _, why = P.check({ v = 1, items = {}, fetch = list, dates = dates }, 100); return why end
eq(says({ { from = "07:00", to = "18:30", every = 30 } }), nil, "24 times are fine")
eq(says({ { from = "07:00", to = "19:00", every = 30 } }), "fetch: more than 24 times in a day", "25 are refused")
eq(says({ { from = "07:00", to = "18:30", every = 30, days = "mon-fri" }, { from = "07:00", to = "18:30", every = 30, days = "sat,sun" } }), nil, "counted for each day of the week")
eq(says(nil, { ["2026-12-14"] = { fetch = { { from = "07:00", to = "19:00", every = 30 } } } }), "2026-12-14 fetch: more than 24 times in a day", "also for a date")
eq(says({ { from = "07:00", to = "18:30", every = 30 }, "07:30", "12:00" }), nil, "the same time twice counts once")
-- a check today that the plan adds later
st = tried(MON, "12:30", true); eq(due(st, MON, "12:31", nil, fetch({ "12:30", "15:15" })), "14 15:15", "a new time counts from then on")

print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
