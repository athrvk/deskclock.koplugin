--[[
Desk clock: the battery on the clock face, drawn to match each face.

A face makes a part once per layout, from the font its date is drawn in:
  local p = Battery.new(D, { face = f, style = "line", font = override })
  p.h, p.maxw                       height (the capitals of f), widest it gets
  Battery.width(p, b)               width now; b = { pct, charging } from read()
  Battery.draw(bb, p, b, x, base, align, fg, bg)
Sizes come from the font itself (its "H", its "-"), so the battery follows a
font the user picked. bg is the colour behind it: the empty part is painted.

Styles that go with the face's lettering:
  line    thin rounded outline          hair   hairline, like a printed rule
  heavy   thick, filled to the outline  pen    sketched, hatched as far as it is full
  typed   [####-] 72%
Styles made of the face's own shapes:
  square  square corners     squares, dots  ten in two rows     ring  ten dots in a row
  chalk   pen, on a board
Lanky's battery stands (Battery.standing); Chalkboard's goes through deskclock_chalk.
]]

local floor, ceil, max, min, sqrt, sin, pi = math.floor, math.ceil, math.max, math.min, math.sqrt, math.sin, math.pi

local Battery = {}

-- ---------------------------------------------------------------- reading

-- own: the Kindle's gauge (deskclock_sleeper), nil on other devices; powerd:
-- KOReader's, which says 0 when it doesn't know. Returns { pct, charging } or nil.
function Battery.read(own, powerd)
    local function from(get)
        local ok, pct, charging = pcall(get)
        pct = ok and tonumber(pct)
        if pct and pct > 0 then return { pct = min(100, floor(pct + 0.5)), charging = charging and true or false } end
    end
    return own and from(function() return own.battery_percent(), own.charging() end)
        or powerd and from(function() return powerd:getCapacity(), powerd:isCharging() end) or nil
end

-- ---------------------------------------------------------------- styles

local LETTERING = { line = true, hair = true, heavy = true, pen = true, typed = true }
local SMALL = 24          -- capitals lower than this: the finer drawings turn to mush

-- other_font: the text beside it is in a font the user picked.
function Battery.style(style, other_font, cap)
    if (other_font and LETTERING[style]) or cap < SMALL then return "line" end
    return style
end

-- Ink height of a character of face f above its baseline (and its full height).
local function ink(D, f, ch)
    local m = { face = f, glyphs = {}, owned = {} }
    local g = D.own_glyph(m, ch)
    local t, h = g and g.t, g and g.bb:getHeight()
    D.free_glyphs(m)
    return t, h
end

-- o: face, style, font (the user's font file, if the text uses one), cap (its
-- capitals' height, if known)
function Battery.new(D, o)
    local f = o.face
    local cap = o.cap or ink(D, f, "H") or 0
    if cap <= 0 then local _, lh = D.text_size(f, "H"); cap = lh * 0.6 end
    local other = o.font and D.file_exists(o.font) or false
    local p = { D = D, face = f, h = cap, style = Battery.style(o.style, other, cap), gap = cap * 0.42, bolt = 0 }
    local s = p.style
    local h, wt, r, pad = cap * 0.9, 0.085, 0.34, 0.95    -- of the icon; stroke, corner and inset of the level
    if s == "line" and other then                         -- as heavy as the font
        local _, dash = ink(D, f, "-")
        wt = max(0.06, min(0.15, (dash or 0.085 * h) / h))
        if wt > 0.12 then pad = 0 end
    elseif s == "hair" then wt, r, pad = 0.05, 0.12, 1.5
    elseif s == "heavy" then wt, r, pad = 0.15, 0.30, 0
    elseif s == "square" then wt, r, pad = 0.12, 0, 0 end
    p.ih, p.pad, p.r = floor(h + 0.5), pad, h * r
    p.t = max(cap >= 40 and 3 or 2, floor(h * wt + 0.5))
    p.iw = floor(2 * p.ih + 0.5)
    p.w = p.iw + 0.2 * p.ih                                -- with the knob
    if s == "pen" or s == "chalk" then
        p.ih, p.iw = cap * 1.05, cap * 2.05
        p.w, p.gap, p.t = p.iw + 0.3 * p.ih, cap * 0.4, max(3, floor(cap * (s == "chalk" and 0.1 or 0.08) + 0.5))
    elseif s == "squares" or s == "dots" then
        p.dot = floor(cap * 0.44)
        p.step = floor(cap + 0.5) - p.dot
        p.w, p.gap, p.bolt = 4 * p.step + p.dot, cap * 0.5, cap * 0.75
    elseif s == "ring" then
        p.dot = max(5, floor(cap * 0.30 + 0.5))
        p.step = p.dot * 1.38
        p.w, p.gap, p.bolt = 9 * p.step + p.dot, cap * 0.5, cap * 0.75
    elseif s == "typed" then
        p.w, p.gap = 0, 0
    end
    p.maxw = 0
    for _, pct in ipairs({ 100, 88 }) do
        for _, c in ipairs({ false, true }) do p.maxw = max(p.maxw, Battery.width(p, { pct = pct, charging = c })) end
    end
    return p
end

-- A part no wider than maxw: make(px) gives the options of Battery.new for a
-- font of px.
function Battery.fit(D, maxw, px, make)
    local p
    for _ = 1, 5 do
        p = Battery.new(D, make(px))
        if p.maxw <= maxw then break end
        px = px * min(0.97, maxw / p.maxw)
    end
    return p
end

local function text(p, b)
    if p.style ~= "typed" then return b.pct .. "%" end
    if b.charging then return "charging " .. b.pct .. "%" end
    local n = max(1, floor(b.pct / 20 + 0.5))
    return "[" .. ("#"):rep(n) .. ("-"):rep(5 - n) .. "] " .. b.pct .. "%"
end

function Battery.width(p, b)
    return p.w + (b.charging and p.bolt or 0) + p.gap + (p.D.text_size(p.face, text(p, b)))
end

-- ---------------------------------------------------------------- shapes

local function round_rect(D, bb, x, y, w, h, r, c)
    x, y, w, h = floor(x + 0.5), floor(y + 0.5), floor(w + 0.5), floor(h + 0.5)
    if w <= 0 or h <= 0 then return end
    r = max(0, min(r, w / 2, h / 2))
    local n = ceil(r)
    for i = 0, n - 1 do
        local e = r - i - 0.5
        local a = floor(r - sqrt(max(0, r * r - e * e)) + 0.5)
        D.rect(bb, x + a, y + i, w - 2 * a, 1, c)
        D.rect(bb, x + a, y + h - 1 - i, w - 2 * a, 1, c)
    end
    D.rect(bb, x, y + n, w, h - 2 * n, c)
end

-- Filled polygon, one rectangle per run of a pixel row.
local function polygon(D, bb, pts, c)
    local lo, hi = math.huge, -math.huge
    for _, q in ipairs(pts) do lo, hi = min(lo, q[2]), max(hi, q[2]) end
    for y = floor(lo), ceil(hi) do
        local yc, xs = y + 0.5, {}
        for i, a in ipairs(pts) do
            local b = pts[i % #pts + 1]
            if (a[2] <= yc) ~= (b[2] <= yc) then xs[#xs + 1] = a[1] + (yc - a[2]) * (b[1] - a[1]) / (b[2] - a[2]) end
        end
        table.sort(xs)
        for i = 1, #xs - 1, 2 do D.rect(bb, xs[i] + 0.5, y, max(1, floor(xs[i + 1] + 0.5) - floor(xs[i] + 0.5)), 1, c) end
    end
end

-- The lightning bolt of a charging battery, h high, with a rim of bg around it.
local BOLT = { { 0.12, -0.5 }, { -0.30, 0.09 }, { -0.03, 0.09 }, { -0.12, 0.5 }, { 0.30, -0.09 }, { 0.03, -0.09 } }
local function bolt(D, bb, cx, cy, h, rim, fg, bg)
    local pts = {}
    for i, q in ipairs(BOLT) do pts[i] = { cx + q[1] * h, cy + q[2] * h } end
    if rim > 0 then
        for i, a in ipairs(pts) do
            local b = pts[i % #pts + 1]
            D.line(bb, a[1], a[2], b[1], b[2], 2 * rim, bg)
        end
    end
    polygon(D, bb, pts, fg)
end

-- ---------------------------------------------------------------- icons

-- The battery lying down: outline, level and knob; its left edge at x, centred on cy.
local function lying(bb, p, b, x, cy, fg, bg)
    local D, w, h, t = p.D, p.iw, p.ih, p.t
    x = floor(x + 0.5)
    local y = floor(cy - h / 2 + 0.5)
    round_rect(D, bb, x, y, w, h, p.r, fg)
    round_rect(D, bb, x + t, y + t, w - 2 * t, h - 2 * t, p.r - t, bg)
    local i = floor(t * (1 + p.pad) + 0.5)
    local level = max(t, (w - 2 * i) * b.pct / 100)
    round_rect(D, bb, x + i, y + i, level, h - 2 * i, p.r - i, fg)
    local n = max(t, floor(h * 0.1 + 0.5))
    local nh = floor(h * 0.36 + 0.5)
    round_rect(D, bb, x + w + ceil(n * 0.5), y + floor((h - nh) / 2 + 0.5), n, nh, p.r > 0 and n / 2 or 0, fg)
    if b.charging then bolt(D, bb, x + w / 2, y + h / 2, h * 1.2, max(2, h * 0.08), fg, bg) end
end

-- The same standing, filled from the bottom: w x h with its knob, top at y.
function Battery.standing(D, bb, b, cx, y, w, h, t, fg, bg)
    local n = max(2, floor(h * 0.06 + 0.5))
    local x = floor(cx - w / 2 + 0.5)
    w, t = floor(w + 0.5), max(2, floor(t + 0.5))
    y = floor(y + 0.5)
    local nw = floor(w * 0.42 + 0.5)
    D.rect(bb, x + floor((w - nw) / 2), y, nw, n, fg)
    y, h = y + n, floor(h + 0.5) - n
    local r = w * 0.16
    round_rect(D, bb, x, y, w, h, r, fg)
    round_rect(D, bb, x + t, y + t, w - 2 * t, h - 2 * t, r - t, bg)
    local i = 2 * t
    local level = max(t, floor((h - 2 * i) * b.pct / 100 + 0.5))
    D.rect(bb, x + i, y + h - i - level, w - 2 * i, level, fg)
    if b.charging then bolt(D, bb, x + w / 2, y + h / 2, min(h * 0.62, w * 1.15), max(2, w * 0.07), fg, bg) end
end

-- Fixed "random" number -1 .. 1: the same sketch every minute, so the screen
-- only redraws what changed.
local function rnd(n)
    local v = 7919 * n + 20261
    for _ = 1, 3 do v = (v * 16807) % 2147483647 end
    return v / 2147483647 * 2 - 1
end

-- One pen stroke, bowed and a little wavy. wob: how far it strays, px.
local function stroke(D, bb, x0, y0, x1, y1, w, wob, seed, c, parts)
    parts = parts or 8
    local dx, dy = x1 - x0, y1 - y0
    local len = max(1, sqrt(dx * dx + dy * dy))
    local a, b = rnd(seed) * wob, rnd(seed + 50) * wob
    local px, py
    for k = 0, parts do
        local t = k / parts
        local s = sin(pi * t) * a + sin(2 * pi * t) * b
        local x, y = x0 + dx * t - dy / len * s, y0 + dy * t + dx / len * s
        if px then D.line(bb, px, py, x, y, w, c) end
        px, py = x, y
    end
end

-- A battery drawn by hand, w x h, left edge at x, centred on cy.
function Battery.sketch(D, bb, b, x, cy, w, h, t, fg, bg)
    local y = cy - h / 2
    local o = h * 0.05
    local c = { { x, y + h * 0.06 }, { x + w, y }, { x + w * 0.99, y + h }, { x + w * 0.01, y + h * 0.97 } }
    for k = 1, 4 do                                       -- the corners don't quite meet
        local p, q = c[k], c[k % 4 + 1]
        stroke(D, bb, p[1], p[2], q[1] + rnd(k) * o, q[2] + rnd(k + 10) * o, t, h * 0.035, k + 20, fg)
    end
    stroke(D, bb, x + w + h * 0.14, cy - h * 0.17, x + w + h * 0.15, cy + h * 0.19, t * 1.3, h * 0.02, 30, fg)
    -- the level: ten slanted strokes when full, each always in the same place
    local n = max(1, floor(b.pct / 10 + 0.5))
    local x0, step = x + h * 0.17, (w - h * 0.52) / 9
    for k = 0, n - 1 do
        local sx = x0 + k * step
        stroke(D, bb, sx, y + h * 0.81 + rnd(k + 60) * o, sx + h * 0.19, y + h * 0.18 + rnd(k + 80) * o, t, h * 0.02, k + 100, fg, 3)
    end
    if b.charging then
        local bx, z = x + w / 2, { { 0.16, -0.62 }, { -0.24, 0.07 }, { 0.22, -0.05 }, { -0.16, 0.62 } }
        for pass = 1, 2 do
            for k = 1, 3 do
                D.line(bb, bx + z[k][1] * h, cy + z[k][2] * h, bx + z[k + 1][1] * h, cy + z[k + 1][2] * h,
                    pass == 1 and t * 1.5 + h * 0.26 or t * 1.5, pass == 1 and bg or fg)
            end
        end
    end
end

-- Ten marks, the full ones black, the others small grey dots like the face's own.
local function marks(bb, p, b, x, base, fg)
    local D, s = p.D, p.dot
    local n = max(1, floor(b.pct / 10 + 0.5))
    local per = p.style == "ring" and 10 or 5
    local top = per == 10 and base - p.h / 2 - s / 2 or base - p.step - s
    local grey = D.grey(0.5)
    for k = 0, 9 do
        local mx, my = floor(x + (k % per) * p.step + 0.5), floor(top + floor(k / per) * p.step + 0.5)
        if k >= n then D.disc(bb, floor(mx + s / 2), floor(my + s / 2), max(1.5, s * 0.19), grey)
        elseif p.style == "squares" then D.rect(bb, mx, my, s, s, fg)
        else D.disc(bb, mx + s / 2, my + s / 2, s / 2, fg) end
    end
end

-- Draw it on the baseline `base`: x is its left or right edge.
function Battery.draw(bb, p, b, x, base, align, fg, bg)
    local D, w = p.D, Battery.width(p, b)
    fg, bg = fg or D.BLACK, bg or D.WHITE
    if align == "right" then x = x - w elseif align == "center" then x = x - w / 2 end
    x, base = floor(x + 0.5), floor(base)
    local cy = base - p.h / 2
    local s = p.style
    if s == "squares" or s == "dots" or s == "ring" then
        marks(bb, p, b, x, base, fg)
        if b.charging then bolt(D, bb, x + p.w + p.gap * 0.6 + p.bolt * 0.4, cy, p.h * 1.05, 0, fg, bg) end
    elseif s == "pen" then Battery.sketch(D, bb, b, x, cy, p.iw, p.ih, p.t, fg, bg)
    elseif s ~= "typed" then lying(bb, p, b, x, cy, fg, bg) end
    D.text_baseline(bb, p.face, text(p, b), x + w, base, "right", fg)
    return w
end

-- Only the icon, centred on cx, cy (a face that puts the number elsewhere).
function Battery.icon(bb, p, b, cx, cy, fg, bg)
    lying(bb, p, b, cx - p.w / 2, cy, fg or p.D.BLACK, bg or p.D.WHITE)
end

return Battery
