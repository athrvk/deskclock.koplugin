-- What a tap on the clock shows: where each button goes (deskclock_controls.lua).
-- Run: cd tests && TZ=UTC luajit test_controls.lua
package.path = "./?.lua;../?.lua;" .. package.path
local C = require("deskclock_controls")
local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else fail = fail + 1; print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b))) end
end
local FOCUS = "face -1 | face 1 | face 1 | exit"
local CASES = {
    { "idle", { face = "Serif", presets = { 5, 10, 20 } }, "timer_start 5 | timer_start 10 | timer_start 20 | focus_start | " .. FOCUS, "Timer | 5 | 10 | 20 | min | Focus  25 min* | ‹ | Serif | › | Close clock~" },
    { "timer", { face = "Serif", timer = true }, "timer_add 5 | timer_cancel | " .. FOCUS, "+5 min | Cancel timer | ‹ | Serif | › | Close clock~" },
    { "focus", { face = "Serif", focus = true }, "focus_pause | timer_cancel | " .. FOCUS, "Pause | Cancel focus | ‹ | Serif | › | Close clock~" },
    { "paused", { face = "Serif", focus = true, paused = true }, "focus_pause | timer_cancel | " .. FOCUS, "Resume* | Cancel focus | ‹ | Serif | › | Close clock~" },
    { "idle, check", { face = "Serif", presets = { 5, 10, 20 }, check = "Sync" }, "timer_start 5 | timer_start 10 | timer_start 20 | focus_start | " .. FOCUS .. " | check", "Timer | 5 | 10 | 20 | min | Focus  25 min* | ‹ | Serif | › | Close clock~ | Sync" },
    { "timer, checking", { face = "Serif", timer = true, check = "Syncing…", checking = true }, "timer_add 5 | timer_cancel | " .. FOCUS, "+5 min | Cancel timer | ‹ | Serif | › | Close clock~ | Syncing…^" },
}
for _, size in ipairs({ { 1648, 1236 }, { 1236, 1648 }, { 1072, 1448 }, { 800, 600 }, { 600, 800 }, { 1100, 1000 }, { 1000, 1100 }, { 1920, 1080 } }) do
    local W, H = size[1], size[2]
    local y0 = C.top(W, H)
    local u, side = math.min(W, H), W >= H * 1.3
    eq(y0, math.floor(H * (H >= W * 1.2 and 0.76 or 0.70)), W .. "x" .. H .. ": where the strip starts")
    for _, case in ipairs(CASES) do for _, status in ipairs({ false, "battery 72%" }) do
        local n = ("%dx%d %s%s: "):format(W, H, case[1], status and ", battery" or "")
        case[2].status = status or nil
        local items = C.layout(W, H, y0, case[2])
        local does, says, taps = {}, {}, {}
        for _, it in ipairs(items) do
            if it.id then does[#does + 1] = it.id .. (it.arg and " " .. it.arg or ""); taps[#taps + 1] = it.tap end
            if it.kind ~= "status" then says[#says + 1] = it.text .. (({ solid = "*", soft = "~", busy = "^" })[it.kind] or "") end
            eq(it.x >= 0 and it.y > y0 and it.x + it.w <= W and it.y + it.h <= H, true, n .. it.text .. " is in the strip"); eq(it.w > 0 and it.h > 0, true, n .. it.text .. " has a size")
        end
        -- One column of equal buttons on the right, and the status on a line of its own
        local by, right, R = {}, W - math.floor(W * 0.05), math.floor(u * 0.28)
        for _, it in ipairs(items) do by[it.kind == "status" and "status" or it.id or it.text] = it end
        local column = { by.exit, by.focus_start or by.timer_cancel }
        if not side then column[#column + 1] = by.check or by["Syncing…"] end
        for _, it in ipairs(column) do eq(it.w == R and it.x + it.w == right, true, n .. it.text .. " is in the right column") end
        local check = by.check or by["Syncing…"]
        if side and check then eq(check.w == R and check.y == column[2].y and check.x + check.w < column[2].x, true, n .. "Sync beside the top button") end
        if by.status then
            eq(by.status.x == math.floor(W * 0.05) and by.status.align == "left", true, n .. "status under the face picker")
            eq(by.status.y >= by.exit.y + by.exit.h, true, n .. "status below the face row")
            if not side and check then eq(by.status.y == check.y and by.status.h == check.h, true, n .. "status level with Sync") end
        end
        eq(table.concat(does, " | "), case[3], n .. "does"); eq(table.concat(says, " | "), case[4], n .. "says")
        eq(items[#items].kind == "status", status and true or false, n .. "the battery, if known")
        for i, a in ipairs(taps) do
            -- A fingertip: about 8 mm, which is 1/13 of the short side of a 6.8" Kindle
            eq(a.w >= math.min(W, H) / 13 and a.h >= math.min(W, H) / 13, true, n .. "big enough to tap " .. i)
            eq(a.x >= 0 and a.y >= y0 and a.x + a.w <= W and a.y + a.h <= H, true, n .. "tapped in the strip " .. i)
            for j = i + 1, #taps do local b = taps[j]
                eq(a.x + a.w <= b.x or b.x + b.w <= a.x or a.y + a.h <= b.y or b.y + b.h <= a.y, true, n .. i .. " and " .. j .. " apart") end
        end
        for i, a in ipairs(items) do for j = i + 1, #items do local b = items[j]
            eq(a.x + a.w <= b.x or b.x + b.w <= a.x or a.y + a.h <= b.y or b.y + b.h <= a.y, true, n .. a.text .. " doesn't touch " .. b.text) end end
    end end
end
print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
