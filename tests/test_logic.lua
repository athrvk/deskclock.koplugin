-- PC unit tests for deskclock.koplugin/logic.lua
-- Run:  cd tests && TZ=UTC luajit test_logic.lua
package.path = "./?.lua;../?.lua;" .. package.path
local L = require("deskclock_logic")

local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else
        fail = fail + 1
        print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b)))
    end
end

-- A fixed local time: build from a table so the test works in any TZ.
local function at(h, m, s) return os.time{ year = 2026, month = 12, day = 9, hour = h, min = m, sec = s } end

-- clock maths
eq(L.next_minute_target(at(10, 0, 0)), at(10, 1, 1), "next minute from :00")
eq(L.next_minute_target(at(10, 0, 59)), at(10, 1, 1), "next minute from :59")
eq(L.in_hours(at(2, 0, 0), 1, 6), true, "in 1-6")
eq(L.in_hours(at(6, 0, 0), 1, 6), false, "6 not in 1-6")
eq(L.in_hours(at(23, 0, 0), 22, 6), true, "cross midnight")
eq(L.sleep_seconds(at(10, 1, 1), at(10, 0, 30)), 31, "sleep secs")
eq(L.sleep_seconds(at(10, 0, 0), at(10, 0, 5)), 1, "sleep secs floor 1")

-- wake target
local p = L.new_pomo(); L.start(p, at(10, 0, 0) - 25 * 60 + 20) -- ends at 10:00:20
eq(L.wake_target(at(10, 0, 5), p), at(10, 0, 21), "pomo end before minute")
L.pause(p, at(10, 0, 5))
eq(L.wake_target(at(10, 0, 5), p), at(10, 1, 1), "paused pomo ignored")

-- classify
eq(L.classify_wake(100, 160, 160), "normal", "on time")
eq(L.classify_wake(100, 159, 160), "normal", "1 s early ok")
eq(L.classify_wake(100, 101, 160), "failed", "refused")
eq(L.classify_wake(100, 130, 160), "early", "power button")
eq(L.classify_wake(100, 101, 102), "normal", "tiny sleep counts as normal")

-- hour change
eq(L.hour_changed(at(9, 59, 30), at(10, 0, 1)), true, "hour change")
eq(L.hour_changed(at(10, 0, 1), at(10, 1, 1)), false, "no hour change")
eq(L.hour_changed(nil, at(10, 0, 1)), false, "first tick")

-- pomodoro
local cfg = L.DEFAULT_POMO
local s = L.new_pomo()
L.toggle(s, 1000, cfg)
eq(s.phase, "work", "start -> work"); eq(s.ends_at, 1000 + 1500, "work end")
eq(L.remaining(s, 1000 + 60), 1440, "remaining")
L.toggle(s, 1060, cfg) -- pause
eq(s.paused_remaining, 1440, "paused remaining"); eq(s.ends_at, nil, "paused no end")
L.toggle(s, 2000, cfg) -- resume
eq(s.ends_at, 2000 + 1440, "resume end")
local fin = L.advance(s, s.ends_at, cfg)
eq(#fin, 1, "one finished"); eq(fin[1], "work", "work finished")
eq(s.phase, "short_break", "-> short break"); eq(s.round, 1, "round stays 1 in break")
fin = L.advance(s, s.ends_at, cfg)
eq(s.phase, "work", "break -> work"); eq(s.round, 2, "round 2")
-- run rounds 2..4 work + breaks; after round 4 work -> long break
for _ = 1, 5 do L.advance(s, s.ends_at, cfg) end
eq(s.phase, "long_break", "after 4 rounds -> long break")
L.advance(s, s.ends_at, cfg)
eq(s.phase, "work", "long break -> work"); eq(s.round, 1, "round resets")
-- several phases passed at once keep cadence
local s2 = L.new_pomo(); L.start(s2, 0, cfg)
fin = L.advance(s2, 1500 + 300 + 10, cfg)
eq(#fin, 2, "two phases finished at once"); eq(s2.phase, "work", "back in work")
eq(s2.ends_at, 1500 + 300 + 1500, "cadence kept")
-- skip / reset
L.skip(s2, 5000, cfg); eq(s2.phase, "short_break", "skip work -> break")
L.reset(s2); eq(s2.phase, "idle", "reset")
eq(#L.advance(s2, 99999, cfg), 0, "idle never finishes")
-- text
local h, sub = L.pomo_lines(L.new_pomo(), 0, cfg)
eq(h, "POMODORO", "idle head"); eq(sub, "tap to start", "idle sub")
local s3 = L.start(L.new_pomo(), 0, cfg)
h, sub = L.pomo_lines(s3, 1, cfg)
eq(sub, "25 min left", "ceil minutes")
eq(L.progress(s3, 750, cfg), 0.5, "progress half")
eq(L.clock_text(at(9, 5, 0)), "09:05", "clock text")

-- sanitize (stale saved state on start)
eq(L.sanitize(nil, 100).phase, "idle", "nil state -> idle")
eq(L.sanitize({ phase = "work", ends_at = 50, round = 1 }, 100).phase, "idle", "stale running -> idle")
eq(L.sanitize({ phase = "work", ends_at = 500, round = 2 }, 100).round, 2, "live running kept")
eq(L.sanitize({ phase = "work", paused_remaining = 30, round = 3 }, 100).round, 3, "paused kept")

-- word clock
local h, m = L.time_words(at(23, 20, 0)); eq(h, "eleven", "words hour 23"); eq(m, "twenty", "words 20")
h, m = L.time_words(at(0, 5, 0)); eq(h, "twelve", "words hour 0"); eq(m, "oh five", "words 05")
h, m = L.time_words(at(12, 0, 0)); eq(h, "twelve", "words hour 12"); eq(m, "o'clock", "words 00")
eq(L.minute_words(13), "thirteen", "words 13")
eq(L.minute_words(47), "forty-seven", "words 47")
eq(L.minute_words(50), "fifty", "words 50")

local function join(t) return table.concat(t, "|") end
eq(join(L.word_lines(at(23, 47, 0))), "eleven|forty|seven", "word lines 23:47")
eq(join(L.word_lines(at(23, 40, 0))), "eleven|forty", "word lines 23:40")
eq(join(L.word_lines(at(0, 5, 0))), "twelve|oh five", "word lines 00:05")
eq(join(L.word_lines(at(13, 0, 0))), "one|o'clock", "word lines 13:00")
eq(join(L.word_lines(at(9, 13, 0))), "nine|thirteen", "word lines 09:13")
local all = L.all_word_lines()
local has = {}; for _, l in ipairs(all) do has[l] = true end
eq(has["seventeen"] and has["o'clock"] and has["oh nine"] and not has["forty-seven"], true, "all word lines")
local hh, mm = L.clock_parts(at(21, 5, 0), false); eq(hh .. ":" .. mm, "21:05", "24h parts")
hh, mm = L.clock_parts(at(21, 5, 0), true); eq(hh .. ":" .. mm, "9:05", "12h parts")
hh, mm = L.clock_parts(at(0, 30, 0), true); eq(hh .. ":" .. mm, "12:30", "12h midnight")
hh, mm = L.clock_parts(at(9, 7, 0), false); eq(hh .. ":" .. mm, "09:07", "24h leading zero")

-- 24-hour words (built-in Words face)
eq(join(L.word_lines(at(15, 7, 0), true)), "fifteen|oh seven", "24h word lines 15:07")
eq(join(L.word_lines(at(15, 0, 0), true)), "fifteen|hundred", "24h word lines 15:00")
eq(join(L.word_lines(at(0, 7, 0), true)), "zero|oh seven", "24h word lines 00:07")
eq(join(L.word_lines(at(20, 30, 0), true)), "twenty|thirty", "24h word lines 20:30")
eq(join(L.word_lines(at(23, 47, 0), true)), "twenty-three|forty|seven", "24h word lines 23:47")
eq(join(L.word_lines(at(9, 13, 0), true)), "nine|thirteen", "24h word lines 09:13")
local has24 = {}; for _, l in ipairs(L.all_word_lines(true)) do has24[l] = true end
eq(has24["twenty-three"] and has24["hundred"] and has24["zero"] and not has24["o'clock"], true, "all 24h word lines")
eq(L.ampm(at(0, 0, 0)) .. L.ampm(at(11, 59, 0)) .. L.ampm(at(12, 0, 0)) .. L.ampm(at(23, 59, 0)), "AMAMPMPM", "ampm")

-- word faces (deskclock_faces_type phrase functions), 12 h and 24 h
local FT = require("deskclock_faces_type")._test
local function fz(h, m, h24) local a, b, c = FT.fuzzy_phrase(h, m, h24); return tostring(a) .. "|" .. b .. "|" .. c end
eq(fz(15, 7), "a little after|five past|three", "fuzzy 12h")
eq(fz(15, 7, true), "a little after|five past|fifteen", "fuzzy 24h")
eq(fz(23, 45, true), "nil|quarter to|midnight", "fuzzy 24h to midnight")
eq(fz(14, 59, true), "nearly|fifteen|hundred", "fuzzy 24h on the hour")
eq(fz(11, 58), "nearly|twelve|o\226\128\153clock", "fuzzy 12h on the hour")
eq(fz(23, 58, true), "nearly|the stroke of|midnight", "fuzzy 24h nearly midnight")
eq(fz(0, 0, true), "nil|the stroke of|midnight", "fuzzy 24h midnight")
eq(fz(0, 8, true), "nearly|ten past|midnight", "fuzzy 24h past midnight")
eq(FT.headline(15, 7, true), "Seven Minutes Past Fifteen", "headline 24h")
eq(FT.headline(15, 7), "Seven Minutes Past Three", "headline 12h")
eq(FT.headline(15, 0, true), "Fifteen Hundred", "headline 24h hour")
eq(FT.headline(23, 45, true), "Quarter to Midnight", "headline 24h midnight")
eq(FT.headline(0, 0, true), "Midnight", "headline midnight")
eq(FT.typed_words(15, 8, true), "fifteen oh-eight", "typed 24h")
eq(FT.typed_words(15, 0, true), "fifteen hundred", "typed 24h hour")
eq(FT.typed_words(0, 7, true), "zero oh-seven", "typed 24h zero")
eq(FT.typed_words(15, 8), "three oh-eight", "typed 12h")

-- timer
local T = L.new_timer()
L.timer_start(T, 1000, 5)
eq(T.ends_at, 1300, "timer start")
eq(L.timer_minutes_left(T, 1000), 5, "timer 5 left")
eq(L.timer_minutes_left(T, 1241), 1, "timer last minute shows 1")
eq(L.timer_next_change(T, 1000), 1061, "next change at full minute")
eq(L.timer_next_change(T, 1030), 1061, "next change mid-minute")
eq(L.timer_check(T, 1299), nil, "timer not yet")
eq(L.timer_check(T, 1300), "ended", "timer ends")
eq(L.timer_check(T, 1301), nil, "timer ends only once")
eq(L.timer_done(T, 1301), true, "done shown")
eq(L.timer_check(T, 1300 + L.DONE_SHOW), "expired", "done expires")
eq(L.timer_done(T, 1300 + L.DONE_SHOW), false, "done hides")
L.timer_start(T, 5000, 5)
eq(L.timer_check(T, 5300 + L.LATE + 1), "late", "late end: no flash")
eq(L.timer_done(T, 5300 + L.LATE + 1), false, "late end: no Done")
L.timer_start(T, 2000, 10); L.timer_add(T, 2000, 5)
eq(T.ends_at, 2900, "timer +5")
L.timer_start(T, 0, 95); L.timer_add(T, 0, 5)
eq(T.ends_at, L.TIMER_MAX, "timer capped at 99 min")
L.timer_start(T, 2000, 10); L.timer_add(T, 2000, 5)
eq(L.timer_progress(T, 2450), 0.5, "timer progress")
L.timer_cancel(T)
eq(L.timer_running(T), false, "timer cancel")
eq(L.timer_sanitize({ ends_at = 10, total = 60 }, 100).ends_at, nil, "stale timer dropped")
eq(L.timer_sanitize({ ends_at = 500, total = 60 }, 100).ends_at, 500, "live timer kept")
eq(L.earliest(160, 100, nil, 130, 90, 170), 130, "earliest")

-- focus timer (pomodoro engine behind the timer)
local F = L.new_timer()
L.focus_start(F, 1000)
eq(F.ends_at, 1000 + 25 * 60, "focus: 25 min")
eq(L.focus_label(F), "FOCUS", "focus: label")
eq(L.timer_running(F), true, "focus: running")
eq(L.timer_check(F, 1000 + 25 * 60 + 1), "phase", "focus: phase ends -> flash")
eq(L.focus_label(F), "BREAK", "focus: then break")
eq(F.ends_at, 1000 + 30 * 60, "focus: break keeps cadence")
eq(F.total, 5 * 60, "focus: break total")
L.focus_toggle_pause(F, 1000 + 27 * 60)
eq(L.focus_paused(F), true, "focus: paused")
eq(F.ends_at, nil, "focus: paused has no alarm")
eq(L.timer_running(F), true, "focus: paused still shown")
eq(L.timer_minutes_left(F, 1000 + 40 * 60), 3, "focus: paused minutes frozen")
eq(L.timer_next_change(F, 1000 + 40 * 60), nil, "focus: paused no minute wakes")
eq(L.wake_target(at(10, 0, 10), F), at(10, 1, 1), "focus: paused wakes each minute")
L.focus_toggle_pause(F, 2000)
eq(F.ends_at, 2000 + 3 * 60, "focus: resumed")
eq(L.timer_check(F, 2000 + 3 * 60 + 600), "late", "focus: slept past a phase -> stop, no flash")
eq(L.timer_running(F), false, "focus: late stops it")
-- one full cycle (4 focus + 3 breaks + long break), then "Done"
L.focus_start(F, 0)
local tnow, ev = 0, nil
for _ = 1, 7 do tnow = F.ends_at; ev = L.timer_check(F, tnow) end
eq(ev, "phase", "focus: phases flash"); eq(L.focus_label(F), "LONG BREAK", "focus: long break after 4 rounds")
eq(L.timer_check(F, F.ends_at), "ended", "focus: cycle done -> Done")
eq(L.timer_running(F), false, "focus: stops after the cycle")
eq(L.timer_done(F, tnow + 15 * 60 + 1), true, "focus: shows Done")
L.timer_cancel(F)
eq(L.timer_sanitize({ focus = { phase = "work", ends_at = "x", round = 1 } }, 100).focus, nil, "focus: damaged state dropped")
eq(L.timer_sanitize({ focus = { phase = "nonsense", round = 1, paused_remaining = 5 } }, 100).focus, nil, "focus: unknown phase dropped")
L.focus_start(F, 0); L.timer_start(F, 0, 5)
eq(F.focus, nil, "timer start clears focus")
eq(L.timer_sanitize({ focus = { phase = "work", ends_at = 10, round = 1 }, ends_at = 10, total = 1500 }, 100).focus, nil, "focus: stale dropped")
local kept = L.timer_sanitize({ focus = { phase = "short_break", paused_remaining = 120, round = 2 }, total = 300 }, 100)
eq(L.focus_paused(kept), true, "focus: paused kept over restart")
eq(kept.total, 300, "focus: total restored")
L.timer_cancel(F)
eq(F.focus, nil, "focus: cancel")
eq(L.timer_running(F), false, "focus: cancel stops")

-- sun times (NOAA approximation); within 3 min of published times
local function hm(h) return h and ("%02d:%02d"):format(math.floor(h), math.floor((h % 1) * 60 + 0.5)) or "nil" end
local function near(got, want_h, want_m, msg)
    local ok = got and math.abs(got - (want_h + want_m / 60)) <= 3 / 60
    eq(ok and "ok" or hm(got), "ok", msg)
end
local noon = function(y, mo, d) return os.time{ year = y, month = mo, day = d, hour = 12 } end
local r, st = L.sun_times(noon(2026, 12, 10), 12.97, 77.59, 5.5)      -- Bengaluru
near(r, 6, 31, "sun: Bengaluru rise"); near(st, 17, 55, "sun: Bengaluru set")
r, st = L.sun_times(noon(2026, 6, 21), 51.5074, -0.1278, 1)            -- London, BST
near(r, 4, 43, "sun: London rise"); near(st, 21, 21, "sun: London set")
r, st = L.sun_times(noon(2026, 12, 21), 69.65, 18.96, 1)                -- Tromso, polar night
eq(r, nil, "sun: polar night")
eq(L.sun_times(noon(2026, 12, 10), nil, 77.59), nil, "sun: no location")
eq(L.sun_times(noon(2026, 12, 10), 40.71, -74.0, 5.5), nil, "sun: location in another time zone -> estimate")
eq(L.sun_times(noon(2026, 6, 21), 50.11, 8.68, 5.5), nil, "sun: Frankfurt with IST -> estimate")

-- location parsing (deskclock_location.parse is pure; stub its logger)
package.loaded["logger"] = package.loaded["logger"] or { warn = function() end }
local Loc = require("deskclock_location")
local p = Loc.parse('{"ip":"1.2.3.4","city":"Bengaluru","loc":"12.9719,77.5937","timezone":"Asia/Kolkata"}')
eq(p and p.city, "Bengaluru", "loc: city"); eq(p and p.lat, 12.9719, "loc: lat"); eq(p and p.lon, 77.5937, "loc: lon")
eq(Loc.parse('{"loc":"-33.87,151.21"}').lat, -33.87, "loc: southern")
eq(Loc.parse('{"error":"rate limit"}'), nil, "loc: error answer")
eq(Loc.parse('{"loc":"95,10"}'), nil, "loc: bad latitude")
eq(Loc.stale(nil, 100), true, "loc: missing is stale")
eq(Loc.stale({ lat = 1, lon = 2, at = 100 }, 200), false, "loc: fresh")
eq(Loc.stale({ lat = 1, lon = 2, at = 100 }, 100 + Loc.MAX_AGE + 1), true, "loc: week old")

-- weather (deskclock_weather: parse and lookup are pure)
do
    local W = require("deskclock_weather")
    local w = W.parse('{"hourly_units":{"time":"unixtime","temperature_2m":"C"},"hourly":{"time":[3600,7200,10800,14400],'
        .. '"temperature_2m":[7.4,-0.6,null,31.0],"weather_code":[0,61,3,95]}}')
    eq(w and w.from, 3600, "weather: first hour")
    local t, k = W.at(w, 3600); eq(t, 7.4, "weather: temperature"); eq(k, "clear", "weather: clear")
    t, k = W.at(w, 3600 + 1801); eq(t, -0.6, "weather: nearest hour, below zero"); eq(k, "rain", "weather: rain")
    eq(W.at(w, 10800), nil, "weather: missing value")
    eq(select(2, W.at(w, 14400)), "storm", "weather: storm")
    eq(W.at(w, 14400 + 3600), nil, "weather: forecast has run out")
    eq(W.at(w, 0), nil, "weather: before the forecast")
    eq(W.at(nil, 0), nil, "weather: none")
    eq(W.parse('{"error":true,"reason":"x"}'), nil, "weather: error answer")
    local loc = { lat = 51.5, lon = 0 }
    eq(W.stale(nil, loc, 100), true, "weather: missing is stale")
    w.at, w.lat, w.lon = 100, 51.5, 0
    eq(W.stale(w, loc, 200), false, "weather: fresh")
    eq(W.stale(w, loc, 101 + W.MAX_AGE), true, "weather: old")
    eq(W.stale(w, { lat = 13, lon = 77.6 }, 200), true, "weather: moved")
end

-- reading streak
do
    local S = require("deskclock_reading").streak
    eq(S({}, "2026-12-13"), 0, "streak: nothing read")
    eq(S({ "2026-12-13", "2026-12-12", "2026-12-10" }, "2026-12-13"), 2, "streak: stops at a gap")
    eq(S({ "2026-12-12", "2026-12-11" }, "2026-12-13"), 2, "streak: today not read yet")
    eq(S({ "2026-12-11", "2026-12-10" }, "2026-12-13"), 0, "streak: broken")
    eq(S({ "2027-01-01", "2026-12-31", "2026-12-30" }, "2027-01-01"), 3, "streak: over new year")
    eq(S({ "2028-03-01", "2028-02-29", "2028-02-28" }, "2028-03-01"), 3, "streak: leap day")
    eq(S({ "2026-12-20", "2026-12-13", "2026-12-12" }, "2026-12-13"), 2, "streak: a date in the future")
end

-- battery log trim (30 days)
do
    local now = at(12, 0, 0)  -- 2026-12-09 12:00
    local lines = { "time,event,pct", "2026-11-01 08:00:00,tick,80", "2026-11-09 11:59:59,tick,79",
        "2026-11-09 12:00:00,tick,78", "2026-12-09 11:50:00,tick,77", "garbage line" }
    local keep, dropped = L.log_trim(lines, now)
    eq(dropped, 2, "log: two rows older than 30 days dropped")
    eq(keep[1], "time,event,pct", "log: header kept")
    eq(keep[2], "2026-11-09 12:00:00,tick,78", "log: row exactly 30 days old kept")
    eq(#keep, 4, "log: newer rows and non-rows kept")
    local k2, d2 = L.log_trim({ "time,event" }, now)
    eq(d2, 0, "log: header-only file untouched"); eq(#k2, 1, "log: header-only keeps header")
end

-- blink_level(was, min, max, percent): how bright an alert's blink gets
eq(L.blink_level(0, 0, 24, 50), 12, "blink: light off, half")
eq(L.blink_level(5, 0, 24, 100), 24, "blink: full")
eq(L.blink_level(12, 0, 24, 20), 18, "blink: always clearly brighter than it was")
eq(L.blink_level(22, 0, 24, 50), 24, "blink: near the top")
eq(L.blink_level(24, 0, 24, 100), nil, "blink: already at the top, nothing to raise")
eq(L.blink_level(nil, 0, 24, 100), nil, "blink: level unknown, leave the light alone")

-- wrap(text, max_w, width): lines for the half beside the clock
do
    local function w(s) return #s end   -- every character is 1 wide
    local function wr(text, max) local t = L.wrap(text, max, w); return t and table.concat(t, "|") end
    eq(wr("Run", 10), "Run", "wrap: one word"); eq(wr("Free time", 10), "Free time", "wrap: fits")
    eq(wr("Pack up. Run in 20 min", 10), "Pack up.|Run in|20 min", "wrap: a sentence starts a line, and lines are even")
    eq(wr("Pack up. Run in 20 min", 22), "Pack up.|Run in 20 min", "wrap: sentences stay apart")
    eq(wr("a 6.30 call", 20), "a 6.30 call", "wrap: a dot inside a word"); eq(wr("  two   words ", 20), "two words", "wrap: spare spaces")
    eq(wr("Antidisestablishment", 10), nil, "wrap: a word too wide"); eq(wr("", 10), "", "wrap: nothing")
end

print(("%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)

