--[[
Desk clock faces, family "Dials": the time is read from position, not digits.

  d1_quiet     Quiet     minimal analog, one heavy bar at 12
  d3_sixty     Sixty     60 minute pearls round a big hour numeral

The dial shapes come from the mockup (mockups/D-dials.html), drawn for a
1236x1648 screen and scaled by k = min(W/1236, H/1648) about the dial centre.

Text is NOT scaled by k: it is sized from S = min(W, H), so it reads from a
desk. With k, a landscape screen (k = 0.75) shrank the date to ~1.5 mm. All
text is solid black and upright (grey or hairline italic vanishes on e-ink).

Family rules: ink stays at least 100 px (reference) from the side edges; the
dial centre is at y=730 when the face has a foot line and y=800 when it has
none. The foot line (date and/or AM/PM) sits a fixed S-based gap under the
dial's outer radius (505, the same for both faces), so its baseline does not
move when you switch between the two; it is shrunk to fit W - 220 px.

Static parts (ticks, rings, dot rows) are "baked" once into merged pixel-row
spans and replayed each minute: the shapes are drawn through the toolkit into
a recorder; overlapping spans of one colour are merged along each row, and
identical spans on consecutive rows become one taller rect.
]]

local Battery = require("deskclock_battery")
local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs
local rad, cos, sin, sqrt = math.rad, math.cos, math.sin, math.sqrt
local huge = math.huge

-- Mockup grey G(n): 0 = black .. 15 = white.
local function G(D, n) return D.grey((15 - n) / 15) end

-- Shared state, reset when the screen size changes. Returns the store and the
-- geometry for a dial centred at reference y = cy_ref: g = { k, cx, cy }.
-- Bakes that depend on the centre live in g (one g per cy_ref), so switching
-- between modes with different centres never replays a stale bake. Glyph sets
-- (owned) stay at the top level of the store, where the screen frees them.
local function geo(ctx, cy_ref)
    local st, D = ctx.store, ctx.D
    local key = ctx.W .. "x" .. ctx.H
    if st.key ~= key then
        for _, v in pairs(st) do
            if type(v) == "table" and v.owned then D.free_glyphs(v) end
        end
        for k in pairs(st) do st[k] = nil end
        st.key = key
        st.k = min(ctx.W / 1236, ctx.H / 1648)
        st.S = min(ctx.W, ctx.H)
        st.geo = {}
    end
    local g = st.geo[cy_ref]
    if not g then
        g = { k = st.k, S = st.S, cx = ctx.W / 2, cy = ctx.H * cy_ref / 1648 }
        st.geo[cy_ref] = g
    end
    return st, g
end

-- Size in mockup px -> device px (strokes and dots never under 4 px).
local function sz(g, v) return v * g.k end
local function stroke(g, v) return max(4, v * g.k) end

-- Point at mockup radius r and angle a (degrees, 0 = 12 o'clock, clockwise).
local function pt(g, r, a)
    local t = rad(a)
    return g.cx + r * g.k * sin(t), g.cy - r * g.k * cos(t)
end

-- A square-ended thick line (a rotated rectangle) from (x0,y0) to (x1,y1).
-- Filled one pixel row at a time: a pixel is inked when its centre is inside.
local function bar(D, bb, x0, y0, x1, y1, w, c)
    local dx, dy = x1 - x0, y1 - y0
    local L = sqrt(dx * dx + dy * dy)
    if L <= 0 then return end
    local nx, ny = -dy / L * w / 2, dx / L * w / 2
    local px = { x0 + nx, x1 + nx, x1 - nx, x0 - nx }
    local py = { y0 + ny, y1 + ny, y1 - ny, y0 - ny }
    local ylo = floor(min(py[1], py[2], py[3], py[4]))
    local yhi = ceil(max(py[1], py[2], py[3], py[4]))
    for y = ylo, yhi do
        local yc = y + 0.5
        local lo, hi, hits = huge, -huge, 0
        for i = 1, 4 do
            local j = i % 4 + 1
            local ya, yb = py[i], py[j]
            if ya ~= yb and ((yc >= ya and yc <= yb) or (yc >= yb and yc <= ya)) then
                local x = px[i] + (yc - ya) * (px[j] - px[i]) / (yb - ya)
                if x < lo then lo = x end
                if x > hi then hi = x end
                hits = hits + 1
            end
        end
        if hits >= 2 then
            local a, b = ceil(lo - 0.5), floor(hi - 0.5)
            if b >= a then D.rect(bb, a, y, b - a + 1, 1, c) end
        end
    end
end

-- Record what draw(recorder) paints (one colour) as merged row spans.
local function bake(W, H, draw)
    local rows, ys, other, col = {}, {}, {}, nil
    local rec = {}
    function rec.getWidth() return W end
    function rec.getHeight() return H end
    function rec.paintRect(_, x, y, w, h, c)
        col = c
        if h == 1 then
            local r = rows[y]
            if not r then r = {}; rows[y] = r; ys[#ys + 1] = y end
            r[#r + 1] = { x, x + w }
        else
            other[#other + 1] = x; other[#other + 1] = y
            other[#other + 1] = w; other[#other + 1] = h
        end
    end
    draw(rec)
    local out = {}
    -- identical spans on consecutive rows become one taller rect
    local open = {}     -- "x:w" -> { x, y0, w, last_y }
    local function emit(o)
        out[#out + 1] = o[1]; out[#out + 1] = o[2]; out[#out + 1] = o[3]; out[#out + 1] = o[4] - o[2] + 1
    end
    local function push(a, y, b)
        local key = a .. ":" .. (b - a)
        local o = open[key]
        if o and o[4] == y - 1 then
            o[4] = y
        else
            if o then emit(o) end
            open[key] = { a, y, b - a, y }
        end
    end
    table.sort(ys)
    for _, y in ipairs(ys) do
        local r = rows[y]
        table.sort(r, function(p, q) return p[1] < q[1] end)
        local a, b = r[1][1], r[1][2]
        for i = 2, #r do
            local p = r[i]
            if p[1] <= b then
                if p[2] > b then b = p[2] end
            else
                push(a, y, b); a, b = p[1], p[2]
            end
        end
        push(a, y, b)
    end
    local rest = {}
    for _, o in pairs(open) do rest[#rest + 1] = o end
    table.sort(rest, function(p, q) return p[2] < q[2] or (p[2] == q[2] and p[1] < q[1]) end)
    for _, o in ipairs(rest) do emit(o) end
    for i = 1, #other do out[#out + 1] = other[i] end
    return { c = col, r = out }
end

local function replay(D, bb, baked)
    local r, c = baked.r, baked.c
    for i = 1, #r, 4 do D.rect(bb, r[i], r[i + 1], r[i + 2], r[i + 3], c) end
end

-- Text sizes, as fractions of S. D.face takes a LINE height, so each size is
-- (wanted ink height / ink-per-em) * line-per-em of the face's own font:
--   Inter Medium:              x 0.546 em, cap 0.728 em, line 1.211 em
--   Instrument Serif Regular:  x 0.510 em, cap 0.720 em, line 1.300 em
-- Tier 2 (date, AM/PM) is mixed case with an x-height of 4.0 % S (rule: at
-- least 3.8 %; ~4 mm on a 6" screen, readable at arm's length).
local X2 = 0.040
local INTER_DATE = X2 / 0.546 * 1.211          -- line ~0.089 S (em ~0.073 S)
local SERIF_DATE = X2 / 0.510 * 1.300          -- line ~0.102 S (em ~0.078 S)
-- Sixty's ":45 PM" is part of the time, so a step above tier 2: cap 6 % S.
local INTER_MIN = 0.060 / 0.728 * 1.211        -- line ~0.100 S (em ~0.082 S)
-- The foot: its cap top sits FOOT_GAP under the dial's outer radius, and its
-- baseline FOOT_CAP below that (the taller of the two fonts' caps), so both
-- faces share one baseline whatever font each uses.
local FOOT_GAP, FOOT_CAP = 0.045, 0.057
local R_OUT = 505        -- mockup radius of the outermost dial ink (Quiet's batons; Sixty's pearls end at 507)

-- "Thu 10 Dec" (never lower case: rule 4 of the design pass)
local function date_text(ctx)
    return ctx.logic.short_date_text(ctx.now)
end

-- " PM" after a time on the 12-hour clock, "" on the 24-hour clock.
local function ampm_suffix(ctx, hour)
    if not ctx.twelve then return "" end
    return (hour or ctx.t.hour) < 12 and " AM" or " PM"
end

-- The foot line: "Thu 10 Dec  ·  PM" / "PM" / "Thu 10 Dec"; nil when empty.
-- with_ampm: this face shows AM/PM in the foot (no digital readout).
-- Also returns the strings to size it by: the line with "AM" and with "PM"
-- (which is wider depends on the font), so a tight fit can't change the size
-- at noon.
local function foot(ctx, with_ampm)
    local s = ctx.show_date and date_text(ctx) or nil
    local samples = { s }
    if with_ampm and ctx.twelve then
        local ap = ctx.logic.ampm(ctx.now)
        local pre = s and (s .. "  \194\183  ") or ""
        samples = { pre .. "AM", pre .. "PM" }
        s = pre .. ap
    end
    return s, samples
end

-- Text face cached per font override and size.
local function cached_face(ctx, slot, file, fallback, px, override)
    local st = ctx.store
    local key = tostring(override) .. "|" .. floor(px)
    if st[slot .. "_k"] ~= key then
        st[slot] = ctx.D.face(file, fallback, px, override)
        st[slot .. "_k"] = key
    end
    return st[slot]
end

-- Width of the widest of `samples` in face f.
local function widest(D, f, samples)
    local w = 0
    for i = 1, #samples do w = max(w, (D.text_size(f, samples[i]))) end
    return w
end

-- Face of px (device px, line height), shrunk so every string in `samples`
-- fits maxw. The caller passes samples that don't change minute to minute
-- (widest-case templates), so the size never jitters. The user font override
-- (ctx.font) applies. Re-measured every frame (one or two TextWidgets).
local function fit_face(ctx, slot, file, fallback, px, samples, maxw)
    local f = cached_face(ctx, slot, file, fallback, px, ctx.font)
    local w = widest(ctx.D, f, samples)
    if w <= maxw then return f end
    local p = px
    for _ = 1, 3 do
        p = max(24, floor(p * maxw / w * 0.97))
        f = cached_face(ctx, slot .. "_fit", file, fallback, p, ctx.font)
        w = widest(ctx.D, f, samples)
        if w <= maxw or p <= 24 then break end
    end
    return f
end

-- Draw the foot line (if any) in black, its baseline a fixed S-based distance
-- under the dial (same for both faces), fitted to W - 220 px. line: the
-- font's line height as a fraction of S.
local function draw_foot(bb, ctx, g, text, samples, slot, file, fallback, line)
    if not text then return end
    local S = g.S
    local f = fit_face(ctx, slot, file, fallback, line * S, samples, ctx.W - 2 * sz(g, 110))
    -- keep the descenders on screen in a short box (a TRMNL strip)
    local base = min(g.cy + sz(g, R_OUT) + (FOOT_GAP + FOOT_CAP) * S, ctx.H - 0.03 * S)
    ctx.D.text_baseline(bb, f, text, ctx.W / 2, base, "center", ctx.D.BLACK)
end

-- The battery in the top right corner, in the foot's font and size; smaller if
-- it would come too near the dial (a wide font, a square box).
local function draw_battery(bb, ctx, g, style, file, fallback, line)
    local b, st, D, S = ctx.battery, ctx.store, ctx.D, g.S
    if not b then return end
    local right, top = ctx.W - sz(g, 110), 0.07 * S
    local key = tostring(ctx.font) .. "|" .. g.cy
    local p = st.battery
    if st.battery_k ~= key then
        local px = line * S
        for _ = 1, 8 do
            p = Battery.new(D, { face = D.face(file, fallback, px, ctx.font), style = style, font = ctx.font })
            local dx, dy = max(0, right - p.maxw - g.cx), max(0, g.cy - top - p.h)
            local far = sz(g, R_OUT) + 0.04 * S
            if p.maxw <= ctx.W - 2 * sz(g, 110) and dx * dx + dy * dy >= far * far then break end
            px = px * 0.92
        end
        st.battery, st.battery_k = p, key
    end
    Battery.draw(bb, p, b, right, floor(top + p.h), "right")
end

-- Foot present -> dial centre at 730, else 800.
local function cy_for(text) return text and 730 or 800 end

-- Smooth hour-hand angle (degrees) and minute angle.
local function angles(t)
    return (t.hour % 12 + t.min / 60) * 30, t.min * 6
end

local INTER, SANS = { "Inter-Medium.ttf" }, "NotoSans-Regular.ttf"

-- ================================================================ D1 Quiet

local QUIET_FILE = { "InstrumentSerif-Regular.ttf", "Fraunces-SemiBold.ttf" }

local function paint_quiet(bb, ctx)
    local D, t = ctx.D, ctx.t
    local ft, samples = foot(ctx, true)
    local _, g = geo(ctx, cy_for(ft))
    local cx, cy = g.cx, g.cy
    if not g.q_marks then
        g.q_marks = bake(ctx.W, ctx.H, function(b)
            local bw, bl = sz(g, 20), sz(g, 100)
            -- 12 is one bar twice as wide: a twin bar read as the numeral "II"
            local tw = sz(g, 40)
            D.rect(b, cx - tw / 2, cy - sz(g, 505), tw, bl, D.BLACK)
            D.rect(b, cx + sz(g, 405), cy - bw / 2, bl, bw, D.BLACK)      -- 3
            D.rect(b, cx - bw / 2, cy + sz(g, 405), bw, bl, D.BLACK)      -- 6
            D.rect(b, cx - sz(g, 505), cy - bw / 2, bl, bw, D.BLACK)      -- 9
        end)
        g.q_dots = bake(ctx.W, ctx.H, function(b)
            for i = 1, 11 do
                if i % 3 ~= 0 then
                    local x, y = pt(g, 455, i * 30)
                    D.disc(b, x, y, stroke(g, 9), G(D, 8))
                end
            end
        end)
    end

    local ha, ma = angles(t)
    replay(D, bb, g.q_dots)
    replay(D, bb, g.q_marks)
    -- No drop shadow under the hands: on e-ink a pale copy reads as ghosting.
    -- The minute hand reaches the marker ring (455, where the dots sit and
    -- mid-way along the batons), so it points AT a marker rather than short
    -- of it; the hour hand stays at 270 so the two are never confused.
    local hx, hy = pt(g, 270, ha)
    local mx, my = pt(g, 455, ma)
    local tx, ty = pt(g, -60, ma)
    D.line(bb, cx, cy, hx, hy, stroke(g, 42), D.BLACK)
    D.line(bb, tx, ty, mx, my, stroke(g, 26), D.BLACK)
    D.disc(bb, cx, cy, sz(g, 38), D.BLACK)
    D.disc(bb, cx, cy, stroke(g, 11), D.WHITE)   -- pinhole

    -- the face's only text: the date and AM/PM in the upright (roman) serif
    draw_foot(bb, ctx, g, ft, samples, "q_foot", { "InstrumentSerif-Regular.ttf" }, "NotoSerif-Regular.ttf",
        SERIF_DATE)
    draw_battery(bb, ctx, g, "hair", { "InstrumentSerif-Regular.ttf" }, "NotoSerif-Regular.ttf", SERIF_DATE)
end

-- ================================================================ D3 Sixty

local SIXTY_FILE = { "Fraunces-SemiBold.ttf" }

local function paint_sixty(bb, ctx)
    local D, t = ctx.D, ctx.t
    local ft, samples = foot(ctx, false)     -- the date only: AM/PM is in the minutes line
    local st, g = geo(ctx, cy_for(ft))
    local cx, cy = g.cx, g.cy
    if not g.s_px then
        g.s_px, g.s_py = {}, {}
        for i = 0, 59 do g.s_px[i], g.s_py[i] = pt(g, 480, i * 6) end
        g.s_r = {
            past = stroke(g, 14), past5 = stroke(g, 20),
            fut = stroke(g, 11), fut5 = stroke(g, 16),
            -- now 27: pearls are 50 px apart, so 27 + 20 leaves a 3 px gap
            -- next to a past 5-minute pearl (23:59, :01, :06 ...)
            now = sz(g, 27), eye = stroke(g, 11),
        }
    end
    local px, py, R = g.s_px, g.s_py, g.s_r
    local m = t.min
    local pale = G(D, 10)
    for i = 0, 59 do
        local big = i % 5 == 0
        if i < m then D.disc(bb, px[i], py[i], big and R.past5 or R.past, D.BLACK)
        elseif i == m then
            D.disc(bb, px[i], py[i], R.now, D.BLACK)
            D.disc(bb, px[i], py[i], R.eye, D.WHITE)
        else D.disc(bb, px[i], py[i], big and R.fut5 or R.fut, pale) end
    end

    -- the hour numeral: two fixed digit cells, so it never changes size
    local fkey = tostring(ctx.font)
    if not st.s_hour or st.s_hour_k ~= fkey then
        if st.s_hour then D.free_glyphs(st.s_hour) end
        local name = D.font_name(SIXTY_FILE, "NotoSerif-Bold.ttf", ctx.font)
        st.s_hour = D.fit_digits(name, "NotoSerif-Bold.ttf", 2, false, sz(g, 600), sz(g, 300))
        st.s_hour_k = fkey
    end
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    local hm = st.s_hour
    D.draw_cells(bb, hm, hh, cx, D.baseline_for(hm, cy - sz(g, 75)), D.BLACK)

    local ry = cy + sz(g, 140)
    D.line(bb, cx - sz(g, 60), ry, cx + sz(g, 60), ry, stroke(g, 8), G(D, 8))

    -- ":45 PM" in black, cap 6 % S. Its size is fitted against a fixed
    -- widest case (the font's widest digit twice, with " AM" and " PM"), so
    -- it never changes from one minute to the next; it must stay inside the
    -- ring (520 wide).
    local S = g.S
    local base_face = cached_face(ctx, "s_lab", INTER, SANS, INTER_MIN * S, ctx.font)
    if st.s_wide_k ~= base_face then      -- once per font / size
        local wd, wdw = "0", -1
        for d = 0, 9 do
            local w = D.text_size(base_face, tostring(d))
            if w > wdw then wd, wdw = tostring(d), w end
        end
        st.s_wide, st.s_wide_k = ":" .. wd .. wd, base_face
    end
    local wide = ctx.twelve and { st.s_wide .. " AM", st.s_wide .. " PM" } or { st.s_wide }
    local fl = fit_face(ctx, "s_lab", INTER, SANS, INTER_MIN * S, wide, sz(g, 520))
    -- placed from the divider in S units, not k: the text grows faster than
    -- the dial in landscape, and k offsets let it ride up onto the divider
    local ml = ":" .. mm .. ampm_suffix(ctx)
    D.text_baseline(bb, fl, ml, cx, ry + stroke(g, 8) / 2 + 0.035 * S + 0.060 * S, "center", D.BLACK)
    draw_foot(bb, ctx, g, ft, samples, "s_foot", INTER, SANS, INTER_DATE)
    draw_battery(bb, ctx, g, "ring", INTER, SANS, INTER_DATE)
end

return {
    { id = "d1_quiet", name = "Quiet",
      file = QUIET_FILE, fallback = "NotoSerif-Regular.ttf", paint = paint_quiet },
    { id = "d3_sixty", name = "Sixty",
      file = SIXTY_FILE, fallback = "NotoSerif-Bold.ttf", paint = paint_sixty },
}
