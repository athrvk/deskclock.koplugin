--[[
Desk clock: pure logic. No KOReader requires, so it can be unit-tested on a PC
with plain luajit (see test_logic.lua).

All times are wall-clock epoch seconds (os.time()). Never use monotonic time
here: it does not advance while the Kindle is in deep sleep.
]]

local M = {}

M.WAKE_OFFSET = 1        -- wake 1 s after a minute boundary, so the minute has rolled
M.FAIL_WINDOW = 2        -- rtcwake returning within this many seconds = suspend refused
M.EARLY_SLACK = 2        -- waking this close to the target still counts as "on time"
M.MIN_SLEEP = 5          -- shorter waits stay awake: a 1-2 s RTC alarm can fire
                         -- during suspend entry and never wake us (review finding)

M.DEFAULT_POMO = {
    work = 25 * 60,
    short_break = 5 * 60,
    long_break = 15 * 60,
    rounds = 4,          -- work rounds before a long break
}

-- ---------------------------------------------------------------- clock maths

-- Next wall time just after the next minute boundary.
function M.next_minute_target(now, offset)
    offset = offset or M.WAKE_OFFSET
    return math.floor(now / 60) * 60 + 60 + offset
end

-- Next wall time just after the next local "step-minute" boundary (e.g. every 10
-- min). Uses local time so it lines up with what the clock shows.
function M.next_step_target(now, step_min, offset)
    offset = offset or M.WAKE_OFFSET
    local t = os.date("*t", now)
    local mins = step_min - (t.min % step_min)
    return now - t.sec + mins * 60 + offset
end

-- Is the local hour inside [from_h, to_h)? Handles ranges crossing midnight.
function M.in_hours(now, from_h, to_h)
    local h = os.date("*t", now).hour
    if from_h == to_h then return false end
    if from_h < to_h then return h >= from_h and h < to_h end
    return h >= from_h or h < to_h
end

--[[
When should the device wake next?
opts.thin = { enabled = bool, from_h = 1, to_h = 6, step_min = 10 }
pomo = pomodoro state (may be nil)
]]
function M.wake_target(now, pomo, opts)
    opts = opts or {}
    local target
    local thin = opts.thin
    if thin and thin.enabled and M.in_hours(now, thin.from_h, thin.to_h) then
        target = M.next_step_target(now, thin.step_min)
    else
        target = M.next_minute_target(now)
    end
    if pomo and pomo.ends_at and not pomo.paused_remaining then
        local pe = pomo.ends_at + M.WAKE_OFFSET
        if pe > now and pe < target then target = pe end
    end
    return target
end

-- Seconds to sleep, never less than 1.
function M.sleep_seconds(target, now)
    local s = math.floor(target - now)
    if s < 1 then s = 1 end
    return s
end

--[[
Classify what happened after an rtcwake call, from wall times only.
  "normal"  - woke at (or near) the alarm
  "failed"  - returned almost immediately: suspend refused (e.g. EBUSY)
  "early"   - woke before the alarm: power button (or other wake source)
]]
function M.classify_wake(t_call, t_return, target)
    if t_return >= target - M.EARLY_SLACK then return "normal" end
    if t_return - t_call <= M.FAIL_WINDOW then return "failed" end
    return "early"
end

-- Is this tick the first one in a new local hour (time for a full refresh)?
function M.hour_changed(prev_now, now)
    if not prev_now then return false end
    local a, b = os.date("*t", prev_now), os.date("*t", now)
    return a.hour ~= b.hour or a.yday ~= b.yday
end

-- ---------------------------------------------------------------- text

function M.clock_text(now)
    return os.date("%H:%M", now)
end

function M.date_text(now)
    local t = os.date("*t", now)
    return os.date("%A, ", now) .. tostring(t.day) .. os.date(" %B", now)
end

-- Short date for the optional date line, e.g. "Wed 10 Dec".
function M.short_date_text(now)
    local t = os.date("*t", now)
    return os.date("%a ", now) .. tostring(t.day) .. os.date(" %b", now)
end

-- ---------------------------------------------------------------- word clock

local ONES = { [0] = "", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
    "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
    "eighteen", "nineteen" }
local TENS = { [2] = "twenty", [3] = "thirty", [4] = "forty", [5] = "fifty" }

local function minute_words(m)
    if m == 0 then return "o'clock" end
    if m < 10 then return "oh " .. ONES[m] end
    if m < 20 then return ONES[m] end
    local t, o = math.floor(m / 10), m % 10
    if o == 0 then return TENS[t] end
    return TENS[t] .. "-" .. ONES[o]
end
M.minute_words = minute_words

-- 12-hour words: 23:20 -> "eleven", "twenty"; 00:05 -> "twelve", "oh five".
function M.time_words(now)
    local t = os.date("*t", now)
    local h = t.hour % 12
    if h == 0 then h = 12 end
    return ONES[h], minute_words(t.min)
end

-- Word clock as lines, one word-group per line, so each line can be big:
-- 23:47 -> { "eleven", "forty", "seven" }; 23:05 -> { "eleven", "oh five" };
-- 23:00 -> { "eleven", "o'clock" }; 23:13 -> { "eleven", "thirteen" }.
function M.word_lines(now)
    local t = os.date("*t", now)
    local h = t.hour % 12
    if h == 0 then h = 12 end
    local m = t.min
    local lines = { ONES[h] }
    if m >= 20 then
        lines[2] = TENS[math.floor(m / 10)]
        if m % 10 > 0 then lines[3] = ONES[m % 10] end
    else
        lines[2] = minute_words(m)
    end
    return lines
end

-- Every line word_lines() can produce (to size the font once for all).
function M.all_word_lines()
    local seen, out = {}, {}
    for hh = 0, 23 do
        for mm = 0, 59 do
            for _, l in ipairs(M.word_lines(os.time{ year = 2026, month = 1, day = 1, hour = hh, min = mm })) do
                if not seen[l] then seen[l] = true; out[#out + 1] = l end
            end
        end
    end
    return out
end

-- Hour and minute strings for the digit faces. twelve: 12-hour, no leading zero.
function M.clock_parts(now, twelve)
    local t = os.date("*t", now)
    local mm = string.format("%02d", t.min)
    if twelve then
        local h = t.hour % 12
        if h == 0 then h = 12 end
        return tostring(h), mm
    end
    return string.format("%02d", t.hour), mm
end

-- ---------------------------------------------------------------- simple timer
--[[
Timer state: { ends_at = epoch or nil, total = seconds, done_until = epoch or nil }
One tap on a preset starts it. When it ends, the screen flashes and shows
"Done" until done_until (or a tap).
]]
M.TIMER_PRESETS = { 5, 10, 20 }
M.DONE_SHOW = 60          -- seconds the "Done" screen stays up

function M.new_timer()
    return { ends_at = nil, total = 0, done_until = nil }
end

function M.timer_start(t, now, minutes)
    t.ends_at, t.total, t.done_until = now + minutes * 60, minutes * 60, nil
    return t
end

M.TIMER_MAX = 99 * 60     -- the countdown shows at most two digits

function M.timer_add(t, now, minutes)
    if not t.ends_at then return M.timer_start(t, now, minutes) end
    local add = math.min(minutes * 60, math.max(0, now + M.TIMER_MAX - t.ends_at))
    t.ends_at = t.ends_at + add
    t.total = t.total + add
    return t
end

function M.timer_cancel(t)
    t.ends_at, t.total, t.done_until = nil, 0, nil
    return t
end

function M.timer_running(t) return t.ends_at ~= nil end

-- Showing "Done"? (only after the timer ended, until done_until)
function M.timer_done(t, now) return t.done_until ~= nil and now < t.done_until end

M.LATE = 120              -- ended this long ago (e.g. during KOReader's own
                          -- suspend): no flash, no "Done" screen

--[[
Call each tick. Returns:
  "ended"   - the timer just ended: flash, then show "Done"
  "late"    - it ended long ago while we weren't looking: just clear it
  "expired" - the "Done" screen just timed out: back to the clock
  nil       - nothing happened
]]
function M.timer_check(t, now)
    if t.ends_at and t.ends_at <= now then
        local late = now - t.ends_at > M.LATE
        t.ends_at = nil
        if late then return "late" end
        t.done_until = now + M.DONE_SHOW
        return "ended"
    end
    if t.done_until and now >= t.done_until then
        t.done_until = nil
        return "expired"
    end
    return nil
end

-- Next moment the shown "minutes left" changes (ceil of remaining / 60), so a
-- timer started mid-minute still counts down on time. nil if not running.
function M.timer_next_change(t, now)
    if not t.ends_at or t.ends_at <= now then return nil end
    local rem = t.ends_at - now
    local step = rem % 60
    if step == 0 then step = 60 end
    return now + step + M.WAKE_OFFSET
end

-- Whole minutes left, rounded up (shows "1" in the last minute).
function M.timer_minutes_left(t, now)
    if not t.ends_at then return 0 end
    return math.max(0, math.ceil((t.ends_at - now) / 60))
end

function M.timer_progress(t, now)
    if not t.ends_at or t.total <= 0 then return 0 end
    local f = 1 - (t.ends_at - now) / t.total
    if f < 0 then f = 0 elseif f > 1 then f = 1 end
    return f
end

-- On start-up: drop a timer that ended while KOReader was closed.
function M.timer_sanitize(t, now)
    if type(t) ~= "table" then return M.new_timer() end
    if t.ends_at and t.ends_at <= now then return M.new_timer() end
    t.done_until = nil
    t.total = tonumber(t.total) or 0
    return t
end

-- Earliest of: the clock target and any of `extra` times that lie in the future.
function M.earliest(target, now, ...)
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if v and v > now and v < target then target = v end
    end
    return target
end

-- ---------------------------------------------------------------- pomodoro
-- (on hold: kept for later; not used by the screen)

local LABEL = { idle = "POMODORO", work = "FOCUS", short_break = "BREAK", long_break = "LONG BREAK" }

function M.new_pomo()
    return { phase = "idle", ends_at = nil, paused_remaining = nil, round = 1 }
end

local function duration(cfg, phase)
    if phase == "work" then return cfg.work end
    if phase == "short_break" then return cfg.short_break end
    if phase == "long_break" then return cfg.long_break end
    return 0
end
M.duration = duration

-- Phase that follows `phase`, and the round number to use.
local function next_phase(cfg, phase, round)
    if phase == "work" then
        if round >= cfg.rounds then return "long_break", round end
        return "short_break", round
    elseif phase == "short_break" then
        return "work", round + 1
    else -- long_break
        return "work", 1
    end
end

function M.start(st, now, cfg)
    cfg = cfg or M.DEFAULT_POMO
    st.phase, st.round = "work", 1
    st.ends_at, st.paused_remaining = now + cfg.work, nil
    return st
end

function M.pause(st, now)
    if st.phase ~= "idle" and not st.paused_remaining and st.ends_at then
        st.paused_remaining = math.max(0, st.ends_at - now)
        st.ends_at = nil
    end
    return st
end

function M.resume(st, now)
    if st.paused_remaining then
        st.ends_at = now + st.paused_remaining
        st.paused_remaining = nil
    end
    return st
end

-- One tap on the pomodoro area: idle -> start, running -> pause, paused -> resume.
function M.toggle(st, now, cfg)
    if st.phase == "idle" then return M.start(st, now, cfg) end
    if st.paused_remaining then return M.resume(st, now) end
    return M.pause(st, now)
end

-- On start-up: a running phase that already ended long ago is stale (KOReader
-- was closed). Drop it instead of flashing through every missed phase.
function M.sanitize(st, now)
    if not st or type(st) ~= "table" or not st.phase then return M.new_pomo() end
    if st.phase ~= "idle" and not st.paused_remaining and (not st.ends_at or st.ends_at < now) then
        return M.new_pomo()
    end
    return st
end

function M.reset(st)
    st.phase, st.ends_at, st.paused_remaining, st.round = "idle", nil, nil, 1
    return st
end

-- Jump to the next phase now.
function M.skip(st, now, cfg)
    cfg = cfg or M.DEFAULT_POMO
    if st.phase == "idle" then return st end
    local p, r = next_phase(cfg, st.phase, st.round)
    st.phase, st.round = p, r
    st.ends_at, st.paused_remaining = now + duration(cfg, p), nil
    return st
end

--[[
Move past every phase that has ended by `now`. Keeps the cadence (the next
phase starts when the previous one ended, not when we noticed). Returns the
list of phases that finished, e.g. { "work" }; empty if nothing ended.
]]
function M.advance(st, now, cfg)
    cfg = cfg or M.DEFAULT_POMO
    local finished = {}
    local guard = 0
    while st.phase ~= "idle" and st.ends_at and st.ends_at <= now and guard < 100 do
        guard = guard + 1
        table.insert(finished, st.phase)
        local p, r = next_phase(cfg, st.phase, st.round)
        st.ends_at = st.ends_at + duration(cfg, p)
        st.phase, st.round = p, r
    end
    return finished
end

function M.remaining(st, now)
    if st.paused_remaining then return st.paused_remaining end
    if st.ends_at then return math.max(0, st.ends_at - now) end
    return 0
end

-- Fraction of the current phase already done, 0..1.
function M.progress(st, now, cfg)
    cfg = cfg or M.DEFAULT_POMO
    local d = duration(cfg, st.phase)
    if d <= 0 then return 0 end
    local f = 1 - M.remaining(st, now) / d
    if f < 0 then f = 0 elseif f > 1 then f = 1 end
    return f
end

-- Text lines for the pomodoro area.
function M.pomo_lines(st, now, cfg)
    cfg = cfg or M.DEFAULT_POMO
    if st.phase == "idle" then
        return "POMODORO", "tap to start"
    end
    local head = LABEL[st.phase]
    if st.phase == "work" then
        head = head .. "  ·  round " .. st.round .. " of " .. cfg.rounds
    end
    local mins = math.ceil(M.remaining(st, now) / 60)
    local sub = mins .. " min left"
    if st.paused_remaining then sub = sub .. "  (paused)" end
    return head, sub
end

return M
