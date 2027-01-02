-- When the screen is cleaned, and how: the real main.lua on a pretend Kindle
-- (sim.lua), then the real ClockScreen:refresh, then the log of a refused sleep.
-- Run: cd tests && TZ=UTC luajit test_refresh.lua
package.path = "./?.lua;../?.lua;" .. package.path
local F = require("myday_fixture")
local Sim = require("sim")
local function at(hm, date) return F.at(date or "2026-12-14", hm) end
local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else
        fail = fail + 1
        print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b)))
    end
end
local function run(o)
    local D = Sim.run(o)
    eq(#D.errors, 0, "no errors " .. tostring(D.errors[1]))
    return D
end
-- how the screen was refreshed in these minutes: f(ull), c(lean), u(i)
local function modes(D, ...)
    local out = {}
    for i, hm in ipairs({ ... }) do
        local t, last = at(hm), "-"
        for _, f in ipairs(D.frames) do if f.t >= t and f.t < t + 60 then last = f.mode:sub(1, 1) end end
        out[i] = last
    end
    return table.concat(out)
end

-- every hour a soft clean, and a real flash after 6 hours
local D = run{ start = at("09:30"), hours = 14 }
eq(modes(D, "10:00", "11:00", "12:00", "13:00", "14:00", "15:00", "16:00", "17:00", "18:00", "19:00", "20:00", "21:00", "22:00", "23:00"), "cccccc" .. "fccccc" .. "fc", "soft each hour, a flash after 6")
eq(modes(D, "10:01", "10:30", "16:01", "16:59"), "uuuu", "nothing in between")
-- any other flash counts too: a timer started at 11:20
D = run{ start = at("09:30"), hours = 9, at = {
    { at("11:20"), function(x) x.ctl:action("timer_start", 5) end } } }
eq(modes(D, "12:00", "15:00", "16:00", "17:00", "18:00"), "ccccf", "6 hours since the last flash, whatever it was for")
-- the Kindle's own sleep: KOReader flashes when it wakes
D = run{ start = at("09:30"), hours = 9, at = {
    { at("13:10"), function(x) x.screen:onSuspend() end }, { at("13:20"), function(x) x.screen:onResume() end } } }
eq(modes(D, "16:00", "18:00"), "cc", "KOReader's flash after a sleep counts")

-- looking through the faces leaves traces: cleaned once the buttons are gone
D = run{ start = at("09:30"), hours = 0.5, at = {
    { at("09:40:10"), function(x) x.ctl:showControls() end }, { at("09:40:13"), function(x) x.ctl:action("face", 1) end }, { at("09:40:16"), function(x) x.ctl:action("face", 1) end } } }
local seen = {}
for _, f in ipairs(D.frames) do if f.t >= at("09:40:05") and f.t < at("09:43") then seen[#seen + 1] = (f.controls and "+" or "-") .. f.mode:sub(1, 1) end end
eq(table.concat(seen, " "):match("%-.*"):sub(1, 5), "-c -u", "one clean after browsing, then as usual: " .. table.concat(seen, " "))
eq(table.concat(seen):find("+c", 1, true), nil, "not while browsing")
D = run{ start = at("09:30"), hours = 0.5, at = { { at("09:40:10"), function(x) x.ctl:showControls() end } } }
seen = ""; for _, f in ipairs(D.frames) do if f.t > at("09:31") then seen = seen .. f.mode:sub(1, 1) end end
eq(seen:find("[cf]"), nil, "only looking at the buttons: no clean")

-- what the screen makes of it
package.loaded.deskclock_screen = nil
local CS, UI, Device = require("deskclock_screen"), require("ui/uimanager"), require("device")
local mode, region
function UI:setDirty(_, f) mode, region = f() end
local WHOLE, pic = { w = 1648 }, { box = { x = 12, y = 12, w = 806, h = 1212 } }
local function asks(m, scr)
    scr.dimen = WHOLE; setmetatable(scr, { __index = CS }); scr:refresh(m)
    return mode .. (region == WHOLE and "" or " box " .. region.w)
end
local soft = Device.screen
soft.waveform_reagl, soft.waveform_partial = 7, 7
eq(asks("clean", { light = true }), "[partial]", "white face: softly")
eq(asks("clean", { light = false }), "full", "a dark one needs the flash")
eq(asks("ui", { light = true }), "ui", "a minute"); eq(asks("full", { light = true }), "full", "a flash when asked for")
eq(asks("clean", { light = true, grid = pic, on_glass = pic }), "[partial] box 806", "in a TRMNL picture: only the clock's box")
eq(asks("clean", { light = false, grid = pic, on_glass = pic }), "full box 806", "also for a dark face")
eq(asks("full", { light = true, grid = pic, on_glass = pic }), "full", "the 6-hour one cleans the picture too")
eq(asks("clean", { light = true, grid = pic }), "[partial]", "a picture that isn't on the glass yet: all of it")
local alone = { why = "no box" }
eq(asks("ui", { light = true, grid = alone, on_glass = alone }), "ui box 8", "a picture without a box: next to nothing"); eq(asks("clean", { light = true, grid = alone, on_glass = alone }), "[partial] box 8", "nor each hour")
eq(asks("ui", { light = true, grid = alone }), "ui", "all of it the first time"); eq(asks("full", { light = true, grid = alone, on_glass = alone }), "full", "and every 6 hours")
-- what is painted: a picture without a box alone, and the clock alone once the buttons show
local function paints(p, o)
    local did, scr = {}, nil
    local function note(n) return function(_, _, _, _, _, area, box) did[#did + 1] = n .. (n == "clock" and box and " in its box" or "") end end
    local c = { now = function() return at("09:30") end, faceId = function() return "x" end, showDate = function() end, fontOverride = function() end, twelveHour = function() end,
        timer = { }, controlsVisible = function() return o and o.controls or false end,
        dayView = function() return { picture = p, look = { clock = "full", line = "bottom" }, line = { label = "Gym" }, reminder = o and o.reminder } end }
    scr = setmetatable({ controller = c, W = 1648, H = 1236, layout = function() return {} end, paintPicture = note("picture"), paintClock = note("clock"), paintLine = note("line"), paintControls = note("buttons") }, { __index = CS })
    scr:paintUnsafe({ paintRect = function() end, invertRect = function() end }, 0, 0)
    return table.concat(did, ", "), scr.grid == p
end
local said, kept = paints({ why = "no box" }); eq(said, "picture", "without a box: the picture alone"); eq(kept, true, "without a box: left alone each minute")
said, kept = paints({ why = "no box" }, { controls = true }); eq(said, "clock, line, buttons", "without a box, tapped: the clock alone"); eq(kept, false, "tapped: not the picture on the glass")
eq(paints({ why = "no box" }, { reminder = { text = "Gym" } }), "clock, line", "without a box: a reminder goes first")
eq(paints({ box = { x = 12, y = 12, w = 806, h = 1212 } }), "picture, clock in its box, line", "with a box: both")
-- KOReader's night mode turns the screen black for white: a cover is turned first, so it ends up right
local function painted(p) local t = {}; CS.paintPicture({ W = 1648, H = 1236 }, { blitFrom = function(_, b) t[#t + 1] = b end, invertRect = function(_, ...) t[#t + 1] = table.concat({ ... }, " ") end }, p); return table.concat(t, ", ") end
local cover = { bb = "page", image = { x = 886, y = 76, w = 700, h = 1050 } }
eq(painted(cover), "page", "a cover by day"); soft.night_mode = true
eq(painted(cover), "page, 886 76 700 1050", "in night mode"); eq(painted({ bb = "page" }), "page", "a TRMNL picture goes dark with the screen"); soft.night_mode = nil
G_reader_settings.isTrue = function(_, k) return k == "night_mode" end
eq(asks("clean", { light = true }), "full", "KOReader's night mode: white is black")
G_reader_settings.isTrue = function() return false end
soft.waveform_partial = 2
eq(asks("clean", { light = true }), "full", "a screen without the soft kind: the flash, as before")

-- My day's line: as tall as the screen allows, but never taller than its own area
do
    local Dr, keep = package.loaded.deskclock_draw, {}
    for _, k in ipairs{ "face", "text_size", "text", "grey" } do keep[k] = Dr[k] end
    local first
    Dr.face = function(_, _, px) first = first or px; return px end
    Dr.text_size = function(px, s) return #s * px * 0.5, px end
    Dr.text, Dr.grey = function() end, function() return 0 end
    local Day = require("deskclock_day")
    local function px(W, H, box)   -- where Day.areas puts the line: under the face
        first = nil; CS.paintLine({ W = W, H = H }, nil, Day.areas(nil, W, H, nil, box).text, "Run", "6:10"); return math.floor(first)
    end
    eq(px(1648, 1236), 105, "line: the whole screen")
    eq(px(1236, 1648, { x = 0, y = 0, w = 1236, h = 775 }), 105, "line: an upright half box, as before")
    eq(px(1648, 1236, { x = 30, y = 30, w = 774, h = 568 }), 77, "line: a sideways quarter, lower")
    eq(px(1236, 1648, { x = 638, y = 844, w = 568, h = 774 }), 105, "line: an upright quarter")
    for k, f in pairs(keep) do Dr[k] = f end
end

-- a refused sleep: the kernel names who kept the Kindle awake
package.loaded.deskclock_sleeper = nil
local S = require("deskclock_sleeper")
local real = io.popen
io.popen = function() local i, t = 0, { "[ 12.5] PM: suspend entry", "[ 12.6] active wakeup source: hwtcon_wakelock", "[ 12.7] something else" }
    return { lines = function() return function() i = i + 1; return t[i] end end, close = function() end } end
local _, kern = S.suspend_failure_info()
io.popen = real
eq(kern, "PM: suspend entry | active wakeup source: hwtcon_wakelock", "kept in the log")

Sim.clean()
print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
