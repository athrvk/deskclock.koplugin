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
eq(L.next_step_target(at(2, 3, 20), 10), at(2, 10, 1), "10-min step")
eq(L.next_step_target(at(2, 10, 0), 10), at(2, 20, 1), "10-min step on boundary")
eq(L.in_hours(at(2, 0, 0), 1, 6), true, "in 1-6")
eq(L.in_hours(at(6, 0, 0), 1, 6), false, "6 not in 1-6")
eq(L.in_hours(at(23, 0, 0), 22, 6), true, "cross midnight")
eq(L.sleep_seconds(at(10, 1, 1), at(10, 0, 30)), 31, "sleep secs")
eq(L.sleep_seconds(at(10, 0, 0), at(10, 0, 5)), 1, "sleep secs floor 1")

-- wake target
local thin = { enabled = true, from_h = 1, to_h = 6, step_min = 10 }
eq(L.wake_target(at(10, 0, 10), nil, { thin = thin }), at(10, 1, 1), "day: minute")
eq(L.wake_target(at(2, 0, 10), nil, { thin = thin }), at(2, 10, 1), "night: 10 min")
local p = L.new_pomo(); L.start(p, at(10, 0, 0) - 25 * 60 + 20) -- ends at 10:00:20
eq(L.wake_target(at(10, 0, 5), p, {}), at(10, 0, 21), "pomo end before minute")
L.pause(p, at(10, 0, 5))
eq(L.wake_target(at(10, 0, 5), p, {}), at(10, 1, 1), "paused pomo ignored")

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

print(("%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)

