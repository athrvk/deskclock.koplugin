--[[
Desk clock faces, family "Dials": the time is read from position, not digits.

  d1_quiet     Quiet     minimal analog with a lamp-cast shadow
  d3_sixty     Sixty     60 minute pearls round a big hour numeral
  d6_funhouse  Funhouse  full-screen dial: numerals bent round an oval, the hour's
                         cell black (ignores the side margin below)

Layout comes from the mockup (mockups/D-dials.html), drawn for a 1236x1648
screen and scaled by k = min(W/1236, H/1648) about the dial centre.

Family rules: ink stays at least 100 px (reference) from the side edges; the
dial centre is at y=730 when the face has a foot line and y=800 when it has
none; the foot line (date and/or AM/PM) is centred at
y=1410 in grey G5 and shrunk to fit W - 220 px.

Static parts (ticks, rings, dot rows) are "baked" once into merged pixel-row
spans and replayed each minute: the shapes are drawn through the toolkit into
a recorder; overlapping spans of one colour are merged along each row, and
identical spans on consecutive rows become one taller rect.
]]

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
        st.geo = {}
    end
    local g = st.geo[cy_ref]
    if not g then
        g = { k = st.k, cx = ctx.W / 2, cy = ctx.H * cy_ref / 1648 }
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

-- "thu 10 dec"
local function date_text(ctx)
    return ctx.logic.short_date_text(ctx.now):lower()
end

-- " PM" after a time on the 12-hour clock, "" on the 24-hour clock.
local function ampm_suffix(ctx, hour)
    if not ctx.twelve then return "" end
    return (hour or ctx.t.hour) < 12 and " AM" or " PM"
end

-- The foot line: "thu 10 dec  ·  PM" / "PM" / "thu 10 dec"; nil when empty.
-- with_ampm: this face shows AM/PM in the foot (no digital readout).
local function foot(ctx, with_ampm)
    local s = ctx.show_date and date_text(ctx) or nil
    if with_ampm and ctx.twelve then
        local ap = ctx.logic.ampm(ctx.now)
        s = s and (s .. "  \194\183  " .. ap) or ap
    end
    return s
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

-- Face of px (device px) for `text`, shrunk so the text fits maxw. The user
-- font override (ctx.font) applies. Re-measured every frame (one TextWidget).
local function fit_face(ctx, slot, file, fallback, px, text, maxw)
    local f = cached_face(ctx, slot, file, fallback, px, ctx.font)
    local w = ctx.D.text_size(f, text)
    if w <= maxw then return f end
    local p = px
    for _ = 1, 3 do
        p = max(24, floor(p * maxw / w * 0.97))
        f = cached_face(ctx, slot .. "_fit", file, fallback, p, ctx.font)
        w = ctx.D.text_size(f, text)
        if w <= maxw or p <= 24 then break end
    end
    return f
end

-- Draw the foot line (if any) centred at y=1410, fitted to W - 220 px.
local function draw_foot(bb, ctx, g, text, slot, file, fallback, px)
    if not text then return end
    local f = fit_face(ctx, slot, file, fallback, sz(g, px), text, ctx.W - 2 * sz(g, 110))
    ctx.D.text(bb, f, text, ctx.W / 2, ctx.H * 1410 / 1648, "center", G(ctx.D, 5))
end

-- Foot present -> dial centre at 730, else 800.
local function cy_for(text) return text and 730 or 800 end

-- Smooth hour-hand angle (degrees) and minute angle.
local function angles(t)
    return (t.hour % 12 + t.min / 60) * 30, t.min * 6
end

local INTER, SANS = { "Inter-Medium.ttf" }, "NotoSans-Regular.ttf"

-- ================================================================ D1 Quiet

local QUIET_FILE = { "InstrumentSerif-Italic.ttf", "Fraunces-SemiBold.ttf" }

local function paint_quiet(bb, ctx)
    local D, t = ctx.D, ctx.t
    local ft = foot(ctx, true)
    local _, g = geo(ctx, cy_for(ft))
    local cx, cy = g.cx, g.cy
    if not g.q_marks then
        g.q_marks = bake(ctx.W, ctx.H, function(b)
            local bw, bl = sz(g, 20), sz(g, 100)
            D.rect(b, cx - sz(g, 31), cy - sz(g, 505), bw, bl, D.BLACK)   -- twin bar at 12
            D.rect(b, cx + sz(g, 11), cy - sz(g, 505), bw, bl, D.BLACK)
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
    -- mlen: the shadow's minute hand is 14 shorter, so its offset tip never
    -- reaches the 3 / 6 / 9 / 12 batons (inner ends at 405) at :00 :15 :30 :45
    local function hands(off, c, mlen)
        local hx, hy = pt(g, 270, ha)
        local mx, my = pt(g, mlen, ma)
        local tx, ty = pt(g, -60, ma)
        D.line(bb, cx + off, cy + off, hx + off, hy + off, stroke(g, 42), c)
        D.line(bb, tx + off, ty + off, mx + off, my + off, stroke(g, 26), c)
    end
    replay(D, bb, g.q_dots)
    hands(sz(g, 14), G(D, 11), 371)    -- the pale shadow, down-right, like a desk lamp
    replay(D, bb, g.q_marks)           -- batons over the shadow: their black ends stay crisp
    hands(0, D.BLACK, 385)
    D.disc(bb, cx, cy, sz(g, 38), D.BLACK)
    D.disc(bb, cx, cy, stroke(g, 11), D.WHITE)   -- pinhole

    -- the face's only text: a small italic serif
    draw_foot(bb, ctx, g, ft, "q_foot", { "InstrumentSerif-Italic.ttf" }, "NotoSerif-Italic.ttf", 68)
end

-- ================================================================ D3 Sixty

local SIXTY_FILE = { "Fraunces-SemiBold.ttf" }

local function paint_sixty(bb, ctx)
    local D, t = ctx.D, ctx.t
    local ft = foot(ctx, false)     -- the date only: AM/PM is in the minutes line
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

    D.line(bb, cx - sz(g, 60), cy + sz(g, 140), cx + sz(g, 60), cy + sz(g, 140), stroke(g, 8), G(D, 8))
    local ml = ":" .. mm .. ampm_suffix(ctx)
    local fl = fit_face(ctx, "s_lab", INTER, SANS, sz(g, 84), ml, sz(g, 520))
    D.text(bb, fl, ml, cx, cy + sz(g, 210), "center", G(D, 3))
    draw_foot(bb, ctx, g, ft, "s_foot", INTER, SANS, 52)
end

-- ================================================================ D6 Funhouse

--[[
The whole screen is the dial. The twelve numerals are bent, like in a funhouse
mirror, to fill twelve cells between the screen's edge and an egg-shaped
opening in the middle. The current hour's cell is turned black. The hands live
in the opening and telescope with it: the minute hand always ends on its rim,
which carries the 60 minute marks.
The bent numerals are drawn pixel by pixel once per layout, then reused.
The one Dials face that ignores the family's 100 px side margin, on purpose.
]]

local FUN_FILE = { "Anton-Regular.ttf", "Inter-Black.ttf" }
local FUN_FB = "NotoSans-Bold.ttf"

-- A numeral's ink as one picture, with a clear pixel all round, so the bender
-- below can read between pixels without checking bounds: pixels, width, height.
-- A lone "1" gets extra room at its sides, or it would be bent into a 7.
local function numeral_ink(D, ffi, m, text)
    local gap = floor(0.05 * m.cell)
    local glyphs, w, h = {}, 0, 1
    for i = 1, #text do
        local g = D.own_glyph(m, text:sub(i, i))
        if g then
            glyphs[#glyphs + 1] = g.bb
            w = w + g.bb:getWidth() + (#glyphs > 1 and gap or 0)
            h = max(h, g.bb:getHeight())
        end
    end
    local side = text == "1" and floor(w * 0.30) or 0
    w = w + 2 * side
    local ink = ffi.new("uint8_t[?]", (w + 3) * (h + 3))
    local x = 1 + side
    for _, b in ipairs(glyphs) do
        local p, stride = ffi.cast("const uint8_t *", b.data), tonumber(b.stride)
        for y = 0, b:getHeight() - 1 do
            ffi.copy(ink + (y + 1) * (w + 3) + x, p + y * stride, b:getWidth())
        end
        x = x + b:getWidth() + gap
    end
    return ink, w, h
end

-- Geometry, the bent numerals and the cells, for this screen size and font.
local function fun_geo(ctx)
    local st, D = ctx.store, ctx.D
    local key = ctx.W .. "x" .. ctx.H .. "|" .. tostring(ctx.font)
    local g = st.fh
    if g and g.key == key then return g end
    if st.fh_mask then D.free_glyphs(st.fh_mask) end
    local ffi, Blitbuffer = require("ffi"), require("ffi/blitbuffer")
    local W, H = ctx.W, ctx.H
    local u = min(W, H) / 1236
    local X, Y = W / 2, H / 2
    g = { key = key, u = u, cx = X, cy = Y, rx = X * 0.56, ry = Y * 0.54 }
    local rx, ry = g.rx, g.ry
    local edge, gut, rim = 16 * u, 13 * u, 20 * u      -- clear space: screen edge, between cells, rim

    local name = D.font_name(FUN_FILE, FUN_FB, ctx.font)
    local m = D.fit_digits(name, FUN_FB, 1, false, 10000, 420 * u)
    local ink, iw, ih, run = {}, {}, {}, {}
    for i = 1, 12 do
        ink[i], iw[i], ih[i] = numeral_ink(D, ffi, m, tostring(i))
        run[i] = {}
    end
    D.free_glyphs(m)

    -- Cells: the screen edge cut by the rays half-way between the hours, with
    -- the corners as the 1|2, 4|5, 7|8 and 10|11 borders. So each edge has
    -- three: one in the middle (+-bt or +-bs) and one on either side.
    local bt, bs = math.tan(rad(15)) * Y, math.tan(rad(15)) * X
    local mask = Blitbuffer.new(W, H, Blitbuffer.TYPE_BB8)
    local out, stride = ffi.cast("uint8_t *", mask.data), tonumber(mask.stride)

    -- One edge's share of row y, pixels a .. b-1. flat: top or bottom edge.
    local function bend(y, a, b, flat, first, mid, last, outer_first)
        if b <= a then return end
        local dy = y + 0.5 - Y
        local half, long, br = flat and Y or X, flat and X or Y, flat and bt or bs
        local yy = (dy / ry) * (dy / ry)
        local cur, from = 0, a
        local P, w, h, e0, e1 = ink[mid], 1, 1, 0, 1
        for x = a, b do
            local k, t, q, e = 0, 1, 0, 0
            if x < b then
                local dx = x + 0.5 - X
                q = (dx / rx) * (dx / rx) + yy
                if q > 1 then
                    t = (flat and abs(dy) or abs(dx)) / half
                    e = (flat and dx or dy) / t
                    k = e < -br and first or (e < br and mid or last)
                end
            end
            if k ~= cur then
                if cur > 0 then
                    local r = run[cur]
                    r[#r + 1] = from; r[#r + 1] = y; r[#r + 1] = x - from
                end
                cur, from = k, x
                if k > 0 then
                    P, w, h = ink[k], iw[k], ih[k]
                    e0 = k == first and -long or (k == mid and -br or br)
                    e1 = k == first and -br or (k == mid and br or long)
                end
            end
            if k > 0 then
                -- where in the numeral: along the edge, and from the rim (0)
                -- to the screen edge (1) along the ray
                local along = ((e - e0) * t - gut) / ((e1 - e0) * t - 2 * gut)
                local tin = t / sqrt(q)
                local across = ((t - tin) * half - rim) / ((1 - tin) * half - rim - edge)
                if outer_first then across = 1 - across end
                local sx, sy = across, along
                if flat then sx, sy = along, across end
                if sx >= 0 and sx <= 1 and sy >= 0 and sy <= 1 then
                    sx, sy = sx * w + 0.5, sy * h + 0.5
                    local ix, iy = floor(sx), floor(sy)
                    local fx, fy = sx - ix, sy - iy
                    local i = iy * (w + 3) + ix
                    local v0 = P[i] + (P[i + 1] - P[i]) * fx
                    local v1 = P[i + w + 3] + (P[i + w + 4] - P[i + w + 3]) * fx
                    out[y * stride + x] = v0 + (v1 - v0) * fy
                end
            end
        end
    end
    for y = 0, H - 1 do
        -- the diagonals split the row: left edge | top or bottom | right edge
        local dx = abs(y + 0.5 - Y) / Y * X
        local a, b = floor(X - dx + 0.5), floor(X + dx + 0.5)
        bend(y, 0, a, false, 10, 9, 8, true)
        if y < Y then bend(y, a, b, true, 11, 12, 1, true) else bend(y, a, b, true, 7, 6, 5, false) end
        bend(y, b, W, false, 2, 3, 4, false)
    end
    g.run = run
    st.fh_mask = { glyphs = {}, owned = { mask } }      -- top level: freed with the store

    -- minute marks on the rim, a fat one every five minutes
    g.marks = bake(W, H, function(b)
        for i = 0, 59 do
            local t = rad(i * 6)
            local s, c = sin(t), -cos(t)
            local R = 1 / sqrt((s / rx) ^ 2 + (c / ry) ^ 2) - 12 * u
            local five = i % 5 == 0
            local len, w = (five and 44 or 24) * u, max(4, (five and 14 or 6) * u)
            bar(D, b, X + s * (R - len), Y + c * (R - len), X + s * R, Y + c * R, w, D.BLACK)
        end
    end)
    st.fh = g
    return g
end

-- Distance from the centre to the rim at angle a (degrees).
local function fun_rim(g, a)
    local t = rad(a)
    return 1 / sqrt((sin(t) / g.rx) ^ 2 + (cos(t) / g.ry) ^ 2)
end

-- A hand like a drop of syrup: thin at the hub (w0), fat and round at the end.
local function drop(D, bb, g, a, len, w0, w1, c)
    local n = ceil(len / max(2, 5 * g.u))
    for i = 0, n do
        local f = i / n
        local x, y = D.polar(g.cx, g.cy, f * (len - w1 / 2), rad(a))
        D.disc(bb, x, y, (w0 + (w1 - w0) * f * f) / 2, c)
    end
end

local function paint_funhouse(bb, ctx)
    local D, t, st = ctx.D, ctx.t, ctx.store
    local g = fun_geo(ctx)
    local u = g.u
    local mask = st.fh_mask.owned[1]
    bb:colorblitFrom(mask, 0, 0, 0, 0, ctx.W, ctx.H, D.BLACK)
    local r = g.run[(t.hour - 1) % 12 + 1]              -- this hour: white on black
    for i = 1, #r, 3 do bb:invertRect(r[i], r[i + 1], r[i + 2], 1) end
    replay(D, bb, g.marks)

    local ha, ma = angles(t)
    local ml, hl = fun_rim(g, ma) - 66 * u, fun_rim(g, ha) * 0.60
    drop(D, bb, g, ma, ml, 14 * u, 44 * u, D.BLACK)

    -- date / AM/PM where neither hand is: under the hub if it fits there, else
    -- over it, else to its right or left (or wherever there is most room)
    local ft = foot(ctx, true)
    if ft then
        ft = ft:upper()
        local f = fit_face(ctx, "fh_foot", FUN_FILE, FUN_FB, 84 * u, ft, min(g.rx, g.ry) * 0.62)
        local tw, th = D.text_size(f, ft)
        local bx, by, best = nil, nil, -huge
        for _, at in ipairs({ { 0, 1 }, { 0, -1 }, { 1, 0 }, { -1, 0 } }) do
            local x, y = g.cx + at[1] * g.rx * 0.50, g.cy + at[2] * g.ry * 0.52
            local room = huge                           -- to the nearest hand, in px
            for _, h in ipairs({ { ma, ml, 22 * u }, { ha, hl, 50 * u } }) do
                for i = 1, 12 do
                    local px, py = D.polar(g.cx, g.cy, h[2] * i / 12, rad(h[1]))
                    local ex, ey = max(0, abs(px - x) - tw / 2), max(0, abs(py - y) - th * 0.36)
                    room = min(room, sqrt(ex * ex + ey * ey) - h[3])
                end
            end
            if room > best then bx, by, best = x, y, room end
            if room >= 14 * u then break end
        end
        D.text(bb, f, ft, bx, by, "center", D.BLACK)
    end

    drop(D, bb, g, ha, hl + 10 * u, 44 * u, 110 * u, D.WHITE)   -- halo over the minute hand
    drop(D, bb, g, ha, hl, 24 * u, 90 * u, D.BLACK)
    D.disc(bb, g.cx, g.cy, 40 * u, D.BLACK)
    D.disc(bb, g.cx, g.cy, 14 * u, D.WHITE)
end

return {
    { id = "d1_quiet", name = "Quiet",
      file = QUIET_FILE, fallback = "NotoSerif-Italic.ttf", paint = paint_quiet },
    { id = "d3_sixty", name = "Sixty",
      file = SIXTY_FILE, fallback = "NotoSerif-Bold.ttf", paint = paint_sixty },
    { id = "d6_funhouse", name = "Funhouse",
      file = FUN_FILE, fallback = FUN_FB, paint = paint_funhouse },
}
