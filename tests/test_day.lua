-- My day: what shows now (deskclock_day.lua).
-- Run: cd tests && TZ=UTC luajit test_day.lua
package.path = "./?.lua;../?.lua;" .. package.path
local F = require("myday_fixture")
local P = require("deskclock_plan")
local Day = require("deskclock_day")
local at = F.at
local MON, TUE = "2026-12-14", "2026-12-15"

local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else
        fail = fail + 1
        print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b)))
    end
end
local function plan_with(change) local t = F.base(); if change then change(t) end; return assert(P.check(t, 700)) end
local function options(o)
    local t = { quiet_from = 0, quiet_to = 7, flash = true, blink = true, notice = false }
    for k, v in pairs(o or {}) do t[k] = v end
    return t
end

local plan, st, opts = plan_with(), nil, options()
local function al(r) return r and r.alert and ("%d %d %d"):format(r.alert.flash, r.alert.blink, r.alert.brightness) or "none" end
local function view(hm, date) local now = at(date or MON, hm); st = Day.state(st, now); return Day.view(plan, st, now, opts) end
local function line(hm, date)
    local l = view(hm, date).line
    return l and (l.label .. (l.time and " " .. Day.clock_hm(l.time, true) or "")) or ""
end
local function rem(hm, date) return view(hm, date).reminder end

-- the line
eq(line("06:59"), "", "quiet until 7"); eq(line("07:00"), "Lunch 12:45", "line back at 7")
eq(line("12:44"), "Lunch 12:45", "a minute before"); eq(line("12:45"), "Run 6:10", "moves on when it starts")
eq(line("18:10"), "Supper 7:30", "after the run")
eq(line("20:15"), "Free time until 10:30", "while it lasts"); eq(line("22:29"), "Free time until 10:30", "to its last minute")
eq(line("22:30"), "Lights out 12:30", "next after tea")
eq(line("00:01", TUE), "", "quiet hours")
opts = options{ quiet_from = 1 }
eq(line("00:29", TUE), "Lights out 12:30", "past midnight it's still Monday's plan")
eq(line("00:30", TUE), "", "nothing after the last item"); eq(line("04:00", TUE), "", "quiet")
opts = options{ quiet_from = 5, quiet_to = 5 }
eq(line("04:00", TUE), "Lunch 12:45", "same hour twice = no quiet hours"); eq(line("05:10", TUE), "Lunch 12:45", "none at all")
opts = options{ quiet_from = 22, quiet_to = 6 }
eq(line("22:00"), "", "quiet across midnight"); eq(line("06:00", TUE), "Lunch 12:45", "and its end")
opts = options()

-- a long item never hides a shorter one
plan = plan_with(function(t) t.items.work = { at = "10:00", ["until"] = "18:00", text = "Work" } end)
eq(line("10:30"), "Lunch 12:45", "lunch comes first"); eq(line("12:45"), "Work until 6:00", "then back to work")
eq(line("18:00"), "Run 6:10", "after work")
plan = plan_with(function(t) t.items.work = { at = "10:00", ["until"] = "18:10", text = "Work" } end)
eq(line("13:00"), "Work until 6:10", "an item right at the end doesn't hide it")
plan = plan_with(function(t)
    t.items.work = { at = "10:00", ["until"] = "18:00", text = "Work" }
    t.items.call = { at = "15:00", ["until"] = "16:00", text = "Call" }
end)
eq(line("14:00"), "Call 3:00", "a call during work"); eq(line("15:30"), "Call until 4:00", "the newest one wins")
eq(line("16:00"), "Work until 6:00", "back to work after the call")
plan = plan_with()

-- the notice
opts = options{ notice = true }
eq(line("12:00"), "New list has a mistake", "notice"); eq(line("03:00"), "", "not in quiet hours")
opts = options()

-- the reminder
st = nil
eq(rem("17:49"), nil, "not yet"); local r = rem("17:50")
eq(r.text, "Pack up. Run in 20 min", "starts"); eq(al(r), "3 2 80", "alerts"); local key = r.key
eq(rem("17:50:40").text, "Pack up. Run in 20 min", "minutes are rounded up"); eq(rem("17:51").text, "Pack up. Run in 19 min", "counts down")
eq(rem("18:00").key, key, "same reminder"); eq(al(rem("18:00")), "3 2 80", "opened late: still alerts once")
Day.mark_alerted(st, key); eq(al(rem("18:01")), "none", "only once")
eq(rem("18:09").text, "Pack up. Run in 1 min", "last minute"); eq(rem("18:10"), nil, "gone at the event")
Day.dismiss(st, key); eq(rem("18:02"), nil, "dismissed")
plan = plan_with(function(t) t.dates[MON] = { items = { run = { at = "18:45" } } } end)
eq(rem("18:24"), nil, "moved: not yet"); eq(rem("18:25").text, "Pack up. Run in 20 min", "moved after being dismissed: reminds again")
eq(al(rem("18:25")), "3 2 80", "and alerts again")
plan = plan_with()
eq(rem("17:55", "2026-12-13"), nil, "Sunday: no run, no reminder")

-- alerts: never in quiet hours, with the switch off, or more than 4 a day
st = nil
r = rem("00:15", TUE); eq(r and r.text, "Lights out in 15 min", "shows in quiet hours"); eq(al(r), "none", "its plan has no alert")
plan = plan_with(function(t) t.items.early = { at = "06:50", text = "E", remind = { before = 30, text = "Up", alert = { flash = 1, blink = 1 } } } end)
r = rem("06:30"); eq(r and r.text, "Up", "early reminder shows"); eq(al(r), "none", "no alert in quiet hours")
-- appears at 06:40, and quiet hours end at 07:00
plan = plan_with(function(t) t.items.early = { at = "07:10", text = "E", remind = { before = 30, text = "Up", alert = { flash = 1, blink = 1 } } } end)
eq(rem("07:00").text, "Up", "still showing after quiet hours"); eq(al(rem("07:00")), "none", "its alert is gone, not late")
plan = plan_with(); opts = options{ flash = false }; eq(al(rem("17:50")), "0 2 80", "flash switched off: only blinks")
opts = options{ blink = false }; eq(al(rem("17:50")), "3 0 80", "blink switched off: only flashes")
opts = options{ flash = false, blink = false }; eq(al(rem("17:50")), "none", "both switched off"); opts = options()
st = nil; rem("08:00")
for i = 1, 4 do Day.mark_alerted(st, "other" .. i) end
eq(al(rem("17:50")), "none", "a fifth alert of the day"); eq(rem("17:50").text, "Pack up. Run in 20 min", "it still shows")
eq(al(rem("17:50", TUE)), "3 2 80", "the count starts again the next day")

-- two reminders at once: the sooner event first
plan = plan_with(function(t) t.items.call = { at = "18:00", text = "Call", remind = { before = 15, text = "Call in {min} min" } } end)
st = nil
eq(rem("17:55").text, "Call in 5 min", "sooner event first"); Day.dismiss(st, rem("17:55").key)
eq(rem("17:56").text, "Pack up. Run in 14 min", "then the other")
plan = plan_with()

-- dismissals last for the plan day
st = nil; local now = at(MON, "23:00"); st = Day.state(nil, now); Day.dismiss(st, "x")
eq(Day.state(st, at(TUE, "03:59")).dismissed.x, true, "kept until 03:59"); eq(Day.state(st, at(TUE, "04:00")).dismissed.x, nil, "fresh at 04:00")
eq(Day.state("garbage", now).alerts, 0, "a damaged saved state"); eq(Day.state({ day = MON }, now).alerts, 0, "a partial saved state")
local ok = pcall(Day.view, plan, Day.state({ day = MON }, now), now, opts); eq(ok, true, "and it can be used")

-- text that looks like a pattern
plan = plan_with(function(t) t.items.run.remind.text = "100% {min} %d" end); st = nil
eq(rem("18:00").text, "100% 10 %d", "percent signs are just text"); plan = plan_with()

-- when to wake next
local function nxt(hm, date) local n = at(date or MON, hm); st = Day.state(nil, n); local c = Day.next_change(plan, st, n, opts); return c and os.date("%d %H:%M", c) end
eq(nxt("12:00"), "14 12:45", "next start"); eq(nxt("17:00"), "14 17:50", "a reminder"); eq(nxt("18:00"), "14 18:10", "its end")
eq(nxt("21:00"), "14 22:30", "an end"); eq(nxt("02:00", TUE), "15 07:00", "quiet hours end"); eq(nxt("23:00"), "15 00:00", "quiet hours start")
eq(nxt("07:00"), "14 12:45", "never now")

eq(Day.clock_hm(at(MON, "18:10"), true), "6:10", "12-hour"); eq(Day.clock_hm(at(MON, "18:10"), false), "18:10", "24-hour")
eq(Day.clock_hm(at(MON, "00:30"), true), "12:30", "after midnight"); eq(Day.clock_hm(at(MON, "08:05"), false), "08:05", "24-hour morning")

-- how it looks, and where everything goes
do
    local p = plan_with(function(t) t.looks = { { from = "21:10", to = "21:20", face = "bold" } } end)
    local function nx(hm) return os.date("%H:%M", Day.next_look(p, at(MON, hm))) end
    eq(nx("21:00"), "21:10", "wakes when the look changes"); eq(nx("21:10"), "21:20", "and when it changes back"); eq(Day.next_look(plan, at(MON, "12:00")), nil, "no windows, no wake")

    local function r(a) return a and ("%d,%d %dx%d%s"):format(a.x, a.y, a.w, a.h, a.side and " side" or "") or "none" end
    local function where(clock, line, w, h, rem) local a = Day.areas(clock and { clock = clock, line = line }, w or 1648, h or 1236, rem); return r(a.face) .. " | " .. r(a.text) end
    eq(where(), "0,0 1648x1038 | 0,1038 1648x198", "no look"); eq(where("full", "bottom"), "0,0 1648x1038 | 0,1038 1648x198", "full, line below")
    eq(where("full", "top"), "0,198 1648x1038 | 0,0 1648x198", "full, line above")
    eq(where("full", "off"), "0,0 1648x1236 | none", "full, no line"); eq(where("full", "off", nil, nil, true), "0,0 1648x1038 | 0,1038 1648x198", "a reminder still gets its place")
    eq(where("left", "right"), "0,0 824x1236 | 824,0 824x1236 side", "left"); eq(where("right", "left"), "824,0 824x1236 | 0,0 824x1236 side", "right")
    eq(where("left", "bottom"), "0,0 824x1038 | 0,1038 1648x198", "left, line below"); eq(where("right", "top"), "824,198 824x1038 | 0,0 1648x198", "right, line above")
    eq(where("left", "off"), "0,0 824x1236 | none", "left, no line"); eq(where("left", "off", nil, nil, true), "0,0 824x1236 | 824,0 824x1236 side", "left, no line: a reminder goes beside it")
    eq(where("right", "off", nil, nil, true), "824,0 824x1236 | 0,0 824x1236 side", "right, the same")
    eq(where("left", "right", 1236, 1648), "0,0 1236x1384 | 0,1384 1236x264", "upright: no halves"); eq(where("right", "top", 1236, 1648), "0,264 1236x1384 | 0,0 1236x264", "upright: the line stays on top")
    eq(where("left", "off", 1236, 1648), "0,0 1236x1648 | none", "upright, no line")
    -- in the clock's box of a TRMNL picture, whatever the look says
    local box = { x = 836, y = 10, w = 800, h = 1200 }
    local a = Day.areas({ clock = "left", line = "right" }, 1648, 1236, nil, box)
    eq(r(a.face) .. " | " .. r(a.text), "836,10 800x1008 | 836,1018 800x192", "box: the line under the face, both inside")
    a = Day.areas({ clock = "left", line = "off" }, 1648, 1236, nil, box); eq(r(a.face) .. " | " .. r(a.text), "836,10 800x1200 | none", "box: no line wanted")
end

-- grid windows: when the picture may show, and when that changes
do
    local t = F.base(); t.grid = { { from = "08:00", to = "09:00" } }
    local g = P.check(t, 700)
    eq(Day.next_grid(g, at("2026-12-14", "07:30")), at("2026-12-14", "08:00"), "grid: its start"); eq(Day.next_grid(g, at("2026-12-14", "08:00")), at("2026-12-14", "09:00"), "grid: its end")
end

print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
