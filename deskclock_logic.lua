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

-- Is the local hour inside [from_h, to_h)? Handles ranges crossing midnight.
function M.in_hours(now, from_h, to_h)
    local h = os.date("*t", now).hour
    if from_h == to_h then return false end
    if from_h < to_h then return h >= from_h and h < to_h end
    return h >= from_h or h < to_h
end

--[[
When should the device wake next?
pomo = pomodoro state (may be nil)
]]
function M.wake_target(now, pomo)
    local target = M.next_minute_target(now)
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
-- h24 (24-hour clock): 15:07 -> { "fifteen", "oh seven" }; 15:00 -> { "fifteen",
-- "hundred" }; 00:07 -> { "zero", "oh seven" }; 23:47 -> { "twenty-three", "forty", "seven" }.
function M.word_lines(now, h24)
    local t = os.date("*t", now)
    local h = t.hour % 12
    if h == 0 then h = 12 end
    local m = t.min
    local lines = { ONES[h] }
    if h24 then
        local hh = t.hour
        lines[1] = (hh == 0 and "zero") or (hh < 20 and ONES[hh]) or (hh == 20 and "twenty")
            or ("twenty-" .. ONES[hh - 20])
        if m == 0 then lines[2] = "hundred"; return lines end
    end
    if m >= 20 then
        lines[2] = TENS[math.floor(m / 10)]
        if m % 10 > 0 then lines[3] = ONES[m % 10] end
    else
        lines[2] = minute_words(m)
    end
    return lines
end

-- Every line word_lines() can produce (to size the font once for all).
function M.all_word_lines(h24)
    local seen, out = {}, {}
    for hh = 0, 23 do
        for mm = 0, 59 do
            for _, l in ipairs(M.word_lines(os.time{ year = 2026, month = 1, day = 1, hour = hh, min = mm }, h24)) do
                if not seen[l] then seen[l] = true; out[#out + 1] = l end
            end
        end
    end
    return out
end

-- "AM" / "PM" for the 12-hour clock.
function M.ampm(now)
    return os.date("*t", now).hour < 12 and "AM" or "PM"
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
    t.ends_at, t.total, t.done_until, t.focus = now + minutes * 60, minutes * 60, nil, nil
    return t
end

M.TIMER_MAX = 99 * 60     -- the countdown shows at most two digits

function M.timer_add(t, now, minutes)
    if t.focus then return t end   -- focus phases have fixed lengths
    if not t.ends_at then return M.timer_start(t, now, minutes) end
    local add = math.min(minutes * 60, math.max(0, now + M.TIMER_MAX - t.ends_at))
    t.ends_at = t.ends_at + add
    t.total = t.total + add
    return t
end

function M.timer_cancel(t)
    t.ends_at, t.total, t.done_until, t.focus = nil, 0, nil, nil
    return t
end

function M.timer_running(t) return t.ends_at ~= nil or t.focus ~= nil end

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
    if t.focus and t.ends_at and t.ends_at <= now then
        -- Focus mode. Late (we weren't looking, e.g. KOReader's own sleep):
        -- nobody is there, so just stop. After the long break: one full cycle
        -- is done, show "Done". Otherwise move to the next phase and flash.
        if now - t.ends_at > M.LATE then
            M.timer_cancel(t)
            return "late"
        end
        if t.focus.phase == "long_break" then
            M.timer_cancel(t)
            t.done_until = now + M.DONE_SHOW
            return "ended"
        end
        M.advance(t.focus, now)
        M.focus_sync(t)
        return "phase"
    end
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
    if not t.ends_at or t.ends_at <= now then return nil end   -- also: focus paused
    local rem = t.ends_at - now
    local step = rem % 60
    if step == 0 then step = 60 end
    return now + step + M.WAKE_OFFSET
end

-- Whole minutes left, rounded up (shows "1" in the last minute).
function M.timer_minutes_left(t, now)
    local rem = M.timer_remaining(t, now)
    return math.max(0, math.ceil(rem / 60))
end

-- Seconds left: running, or frozen while a focus phase is paused.
function M.timer_remaining(t, now)
    if t.ends_at then return math.max(0, t.ends_at - now) end
    if t.focus and t.focus.paused_remaining then return t.focus.paused_remaining end
    return 0
end

function M.timer_progress(t, now)
    if not M.timer_running(t) or (t.total or 0) <= 0 then return 0 end
    local f = 1 - M.timer_remaining(t, now) / t.total
    if f < 0 then f = 0 elseif f > 1 then f = 1 end
    return f
end

-- On start-up: drop a timer that ended while KOReader was closed.
function M.timer_sanitize(t, now)
    if type(t) ~= "table" then return M.new_timer() end
    if t.focus ~= nil then
        -- a running phase that ended while KOReader was closed: drop it
        local f = M.sanitize(t.focus, now)
        if f.phase == "idle" then return M.new_timer() end
        t.focus = f
        M.focus_sync(t)
        return t
    end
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

-- How bright an alert's blink gets, from `was`: `percent` of the light's range,
-- but always clearly brighter than it was. nil if it can't get brighter.
function M.blink_level(was, lowest, highest, percent)
    if not was or was >= highest then return nil end
    local range = highest - lowest
    local up = math.max(lowest + math.floor(range * percent / 100), was + math.ceil(range / 4))
    return math.min(up, highest)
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
    if type(st) ~= "table" or type(st.phase) ~= "string" or not LABEL[st.phase]
        or type(st.round) ~= "number"
        or (st.ends_at ~= nil and type(st.ends_at) ~= "number")
        or (st.paused_remaining ~= nil and type(st.paused_remaining) ~= "number") then
        return M.new_pomo()   -- damaged saved state: start clean
    end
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

-- ---------------------------------------------------------------- focus timer
--[[
Focus mode: the timer runs the pomodoro engine above (focus 25 min, break
5 min, a 15 min long break after 4 rounds) until cancelled. t.focus is the
pomodoro state; t.ends_at / t.total mirror its current phase, so the wake
target, the countdown screen and saving work as for a plain timer.
]]
function M.focus_sync(t)
    local f = t.focus
    if not f then return t end
    t.total = duration(M.DEFAULT_POMO, f.phase)
    t.ends_at = f.ends_at          -- nil while paused
    t.done_until = nil
    return t
end

function M.focus_start(t, now)
    t.focus = M.start(M.new_pomo(), now)
    return M.focus_sync(t)
end

function M.focus_toggle_pause(t, now)
    if not t.focus then return t end
    if t.focus.paused_remaining then M.resume(t.focus, now) else M.pause(t.focus, now) end
    return M.focus_sync(t)
end

function M.focus_paused(t) return t.focus ~= nil and t.focus.paused_remaining ~= nil end

-- Word above the countdown: "FOCUS", "BREAK", "LONG BREAK"; nil for a plain timer.
function M.focus_label(t)
    if not t.focus then return nil end
    return LABEL[t.focus.phase]
end

-- ---------------------------------------------------------------- sun
--[[
Sunrise and sunset in local decimal hours (6.5 = 06:30) for a place, with the
NOAA approximation (fractional year, equation of time, declination; zenith
90.833 deg for refraction and the sun's radius). Good to about 1-2 min away
from the poles. Returns nil, nil when the sun doesn't rise or set that day.
tz_hours: the local UTC offset in hours (default: from the system clock).
]]
function M.utc_offset_hours(now)
    local loc, utc = os.date("*t", now), os.date("!*t", now)
    loc.isdst = false   -- compare clock readings, not two DST interpretations
    return os.difftime(os.time(loc), os.time(utc)) / 3600
end

function M.sun_times(now, lat, lon, tz_hours)
    if type(lat) ~= "number" or type(lon) ~= "number" then return nil, nil end
    local rad, deg = math.pi / 180, 180 / math.pi
    local t = os.date("*t", now)
    local g = 2 * math.pi / 365 * (t.yday - 1)          -- fractional year at noon
    local eqtime = 229.18 * (0.000075 + 0.001868 * math.cos(g) - 0.032077 * math.sin(g)
        - 0.014615 * math.cos(2 * g) - 0.040849 * math.sin(2 * g))
    local decl = 0.006918 - 0.399912 * math.cos(g) + 0.070257 * math.sin(g)
        - 0.006758 * math.cos(2 * g) + 0.000907 * math.sin(2 * g)
        - 0.002697 * math.cos(3 * g) + 0.00148 * math.sin(3 * g)
    local phi = lat * rad
    local x = math.cos(90.833 * rad) / (math.cos(phi) * math.cos(decl)) - math.tan(phi) * math.tan(decl)
    if x ~= x or x < -1 or x > 1 then return nil, nil end   -- polar day / night
    local ha = math.acos(x) * deg
    local tz = tz_hours or M.utc_offset_hours(now)
    -- Location and clock must agree: local solar noon far from midday means the
    -- position is in another time zone (VPN, carrier exit). Use the estimate.
    local noon = ((720 - 4 * lon - eqtime) / 60 + tz) % 24
    if noon < 9 or noon > 15.5 then return nil, nil end
    local rise = ((720 - 4 * (lon + ha) - eqtime) / 60 + tz) % 24
    local set = ((720 - 4 * (lon - ha) - eqtime) / 60 + tz) % 24
    if rise >= set then return nil, nil end   -- e.g. sunset after midnight: faces can't draw it
    return rise, set
end

-- ---------------------------------------------------------------- battery log

M.LOG_KEEP_DAYS = 30

-- Lines of the battery CSV to keep: the header (any line not starting with a
-- date) and rows stamped at or after `now` minus LOG_KEEP_DAYS. Rows start
-- "YYYY-MM-DD HH:MM:SS", so a string compare is a time compare. Returns the
-- kept lines and how many were dropped.
function M.log_trim(lines, now)
    local cutoff = os.date("%Y-%m-%d %H:%M:%S", now - M.LOG_KEEP_DAYS * 86400)
    local keep, dropped = {}, 0
    for _, line in ipairs(lines) do
        local stamp = line:match("^(%d%d%d%d%-%d%d%-%d%d %d%d:%d%d:%d%d)")
        if stamp and stamp < cutoff then
            dropped = dropped + 1
        else
            keep[#keep + 1] = line
        end
    end
    return keep, dropped
end

-- Text as a list of lines no wider than max_w, or nil if a word is. Every
-- sentence starts a line, and its lines get about the same length, so no short
-- word is left alone. width(s) measures a piece of text.
function M.wrap(text, max_w, width)
    local sentences, cur = {}, {}
    for word in text:gmatch("%S+") do
        if width(word) > max_w then return nil end
        cur[#cur + 1] = word
        if word:find("[.!?]$") then sentences[#sentences + 1] = cur; cur = {} end
    end
    if #cur > 0 then sentences[#sentences + 1] = cur end
    local out = {}
    -- fill lines up to `limit`; also returns the widest line
    local function fill(words, limit)
        local lines, widest = { words[1] }, width(words[1])
        for i = 2, #words do
            local longer = lines[#lines] .. " " .. words[i]
            if width(longer) <= limit then lines[#lines] = longer else lines[#lines + 1] = words[i] end
            widest = math.max(widest, width(lines[#lines]))
        end
        return lines, widest
    end
    for _, words in ipairs(sentences) do
        local lines, widest = fill(words, max_w)
        while true do   -- narrower, for as long as it takes no extra line
            local l, w = fill(words, widest - 1)
            if #l > #lines or w >= widest then break end
            lines, widest = l, w
        end
        for _, l in ipairs(lines) do out[#out + 1] = l end
    end
    if #out == 0 then out[1] = "" end
    return out
end

return M
