-- The battery on the clock face (deskclock_battery.lua): where the charge comes
-- from, and which drawing a face gets. How it looks is checked with tools/preview.
-- Run: cd tests && luajit test_battery.lua
package.path = "./?.lua;../?.lua;" .. package.path
local Battery = require("deskclock_battery")
local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else fail = fail + 1; print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b))) end
end

-- { what, the Kindle's own gauge { percent, charging } or nil, KOReader's { percent, charging } or nil, shown }
for _, c in ipairs({
    { "a Kindle's gauge wins: KOReader's number is up to a minute old", { 72, false }, { 70, true }, "72 -" },
    { "a Kindle on its charger", { 72, true }, { 70, false }, "72 charging" },
    { "a Kindle with another gauge: KOReader's number", { nil, false }, { 41, true }, "41 charging" },
    { "not a Kindle", nil, { 5, false }, "5 -" },
    { "KOReader doesn't know (it says 0)", nil, { 0, false }, "nothing" },
    { "no battery at all", nil, nil, "nothing" },
    { "a gauge that runs over", { 103, false }, nil, "100 -" },
}) do
    local own = c[2] and { battery_percent = function() return c[2][1] end, charging = function() return c[2][2] end }
    local powerd = c[3] and { getCapacity = function() return c[3][1] end, isCharging = function() return c[3][2] end }
    local b = Battery.read(own, powerd)
    eq(b and b.pct .. (b.charging and " charging" or " -") or "nothing", c[4], c[1])
end
local broken = { battery_percent = function() error("boom") end, getCapacity = function() error("boom") end }
eq(Battery.read(nil, broken), nil, "a broken reading shows nothing")
local b = Battery.read(broken, { getCapacity = function() return 64 end, isCharging = function() return false end })
eq(b and b.pct, 64, "the Kindle's gauge fails: KOReader's number")

-- With the face's own font each face has its own drawing. With another font, a
-- drawing made to match the lettering would clash, so it becomes the plain
-- battery; one made of the face's own shapes (squares, dots, chalk) stays.
for style, other in pairs({ line = "line", hair = "line", heavy = "line", pen = "line", typed = "line",
    square = "square", squares = "squares", dots = "dots", ring = "ring", chalk = "chalk" }) do
    eq(Battery.style(style, false, 56), style, style .. ": the face's own font")
    eq(Battery.style(style, true, 56), other, style .. ": another font")
end
eq(Battery.style("pen", false, 18), "line", "too small for a sketch: the plain battery")

-- The real main.lua on the pretend Kindle (its gauge says 70): off unless switched on.
local Sim = require("sim")
for _, on in ipairs({ false, true }) do
    local start, shows, now = os.time{ year = 2026, month = 12, day = 14, hour = 12 }, nil, nil
    Sim.run{ name = "battery", start = start, hours = 0.1, settings = { show_battery = on or nil },
        at = { { start + 60, function(D) shows, now = D.ctl:showBattery(), D.ctl:battery() end } } }
    eq(shows, on, "the setting: " .. tostring(on)); eq(now and now.pct, 70, "the charge the clock reads")
end

print(("%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
