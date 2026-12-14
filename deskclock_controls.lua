--[[
What a tap on the clock shows: a strip along the bottom with the timers, Focus,
the face and "Close clock". Pure: says what goes where, deskclock_screen draws it.

    Controls.layout(W, H, y0, o) -> list of items, for the strip below y0
        o: face = name, presets = minutes | timer = runs | focus = runs, paused
           status = the battery and what else there is to say | nil
    item: text, x, y, w, h (the text goes in the middle, or at align),
          kind = pill | solid (filled black) | soft (filled light grey) | text | arrow (a large one) | label (grey) | status (grey)
          id, arg = what it does (Ctl:action), tap = { x, y, w, h }: where, with
          room around it
]]
local floor, min = math.floor, math.min
local M = {}

function M.layout(W, H, y0, o)
    local u, wide = min(W, H), W > H
    local pad, bh, gap = floor(W * 0.05), floor(u * 0.085), floor(u * 0.016)
    local items = {}
    -- Sideways the status goes between the face and "Close clock", upright below.
    local sh = not wide and floor(u * 0.05) or 0
    local space = floor((H - y0 - 2 * bh - sh) / (wide and 3 or 4))
    local y1 = y0 + space
    local y2 = y1 + bh + space
    local function add(kind, text, x, y, w, id, arg, align)
        local it = { kind = kind, text = text, x = floor(x), y = y, w = floor(w), h = bh, id = id, arg = arg, align = align }
        if id then   -- half the gap to its neighbours is its own, too
            local side, above = floor(gap / 2), floor(space / 2)
            it.tap = { x = it.x - side, y = y - above, w = it.w + 2 * side, h = bh + 2 * above }
        end
        items[#items + 1] = it
        return it.x + it.w + gap
    end
    local right = W - pad
    local function pair(a, b)   -- two wide pills, left and right
        local w = min(u * 0.39, (right - pad - gap) / 2)
        add(a.solid and "solid" or "pill", a.text, pad, y1, w, a.id, a.arg)
        add("pill", b.text, right - floor(w), y1, w, b.id)
    end
    if o.focus then
        pair({ text = o.paused and "Resume" or "Pause", id = "focus_pause", solid = o.paused }, { text = "Cancel focus", id = "timer_cancel" })
    elseif o.timer then
        pair({ text = "+5 min", id = "timer_add", arg = 5 }, { text = "Cancel timer", id = "timer_cancel" })
    else
        local x = add("label", "Timer", pad, y1, u * 0.10, nil, nil, "left")
        for _, m in ipairs(o.presets) do x = add("pill", tostring(m), x, y1, u * 0.122, "timer_start", m) end
        x = add("label", "min", x, y1, u * 0.075, nil, nil, "left")
        local w = floor(min(u * 0.39, right - x))
        add("solid", "Focus  25 min", right - w, y1, w, "focus_start")
    end
    local x = add("arrow", "‹", pad, y2, u * 0.09, "face", -1, "left")
    x = add("text", o.face, x, y2, u * 0.27, "face", 1)
    x = add("arrow", "›", x, y2, u * 0.09, "face", 1, "right")
    local w = floor(u * 0.25)
    add("soft", "Close clock", right - w, y2, w, "exit")
    if o.status then
        if wide then
            x = x + gap
            add("status", o.status, x, y2, right - w - 2 * gap - x)
        else
            add("status", o.status, pad, y2 + bh + space, right - pad)
            items[#items].h = sh
        end
    end
    return items
end

return M
