--[[
What a tap on the clock shows: a strip along the bottom with the timers, Focus,
the face, "Sync" and "Close clock". The buttons on the right make one
column; the status has a line of its own. Pure: says what goes where,
deskclock_screen draws it.

    Controls.top(W, H) -> y0, where the strip starts
    Controls.layout(W, H, y0, o) -> list of items, for the strip below y0
        o: face = name, presets = minutes | timer = runs | focus = runs, paused
           status = the battery and what else there is to say | nil
           check = "Sync"'s text | nil: no such button, checking = one runs
    item: text, x, y, w, h (the text goes in the middle, or at align),
          kind = pill | solid (filled black) | soft (filled light grey) | busy (outlined, not to tap)
                 | text | arrow (a large one) | label (grey) | status (grey)
          id, arg = what it does (Ctl:action), tap = { x, y, w, h }: where, with
          room around it
]]
local floor, min = math.floor, math.min
local M = {}

-- A nearly square screen needs more of its height than one that stands tall.
function M.top(W, H) return floor(H * (H >= W * 1.2 and 0.76 or 0.70)) end

function M.layout(W, H, y0, o)
    local u = min(W, H)
    -- Wide enough for "Sync" beside the top button; else it goes below.
    local wide = W >= H * 1.3
    local pad, bh, gap = floor(W * 0.05), floor(u * 0.085), floor(u * 0.016)
    local right, column = W - pad, floor(u * 0.28)
    local third = 0   -- the line below the two rows of buttons
    if wide then
        if o.status then third = floor(u * 0.05) end
    elseif o.status or o.check then
        third = bh
    end
    local space = floor((H - y0 - 2 * bh - third) / (third > 0 and 4 or 3))
    local y1 = y0 + space
    local y2 = y1 + bh + space
    local y3 = y2 + bh + space
    local items = {}
    local function add(kind, text, x, y, w, id, arg, align)
        local it = { kind = kind, text = text, x = floor(x), y = y, w = floor(w), h = bh, id = id, arg = arg, align = align }
        if id then   -- half the gap to its neighbours is its own, too
            local side, above = floor(gap / 2), floor(space / 2)
            it.tap = { x = it.x - side, y = y - above, w = it.w + 2 * side, h = bh + 2 * above }
        end
        items[#items + 1] = it
        return it.x + it.w + gap
    end
    local col = right - column
    if o.focus then
        add(o.paused and "solid" or "pill", o.paused and "Resume" or "Pause", pad, y1, column, "focus_pause")
        add("pill", "Cancel focus", col, y1, column, "timer_cancel")
    elseif o.timer then
        add("pill", "+5 min", pad, y1, column, "timer_add", 5)
        add("pill", "Cancel timer", col, y1, column, "timer_cancel")
    else
        local x = add("label", "Timer", pad, y1, u * 0.10, nil, nil, "left")
        for _, m in ipairs(o.presets) do x = add("pill", tostring(m), x, y1, u * 0.11, "timer_start", m) end
        add("label", "min", x, y1, u * 0.075, nil, nil, "left")
        add("solid", "Focus  25 min", col, y1, column, "focus_start")
    end
    local x = add("arrow", "‹", pad, y2, u * 0.09, "face", -1, "left")
    x = add("text", o.face, x, y2, u * 0.27, "face", 1)
    add("arrow", "›", x, y2, u * 0.09, "face", 1, "right")
    add("soft", "Close clock", col, y2, column, "exit")
    if o.check then
        local kind, id = o.checking and "busy" or "pill", not o.checking and "check" or nil
        if wide then add(kind, o.check, col - gap - column, y1, column, id)
        else add(kind, o.check, col, y3, column, id) end
    end
    if o.status then
        local room = right - pad - (o.check and not wide and column + gap or 0)
        add("status", o.status, pad, y3, room, nil, nil, "left")
        items[#items].h = third
    end
    return items
end

return M
