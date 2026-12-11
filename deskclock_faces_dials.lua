--[[
Desk clock faces, family "Dials": the time is read from position, not digits.

  d1_quiet     Quiet     minimal analog with a lamp-cast shadow
  d2_platform  Platform  station-style dial, open-ring counterweight
  d3_sixty     Sixty     60 minute pearls round a big hour numeral
  d4_daylight  Daylight  24-hour dial, noon at the top, night band
  d5_orbit     Orbit     hour and minute discs orbiting on two rings
  d6_funhouse  Funhouse  full-screen dial: a marquee band round the edge,
                         telescoping hands (ignores the side margin below)

Layout comes from the mockup (mockups/D-dials.html), drawn for a 1236x1648
screen and scaled by k = min(W/1236, H/1648) about the dial centre.

Family rules: ink stays at least 100 px (reference) from the side edges; the
dial centre is at y=730 when the face has a foot line and y=800 when it has
none (Daylight: fixed 640); the foot line (date and/or AM/PM) is centred at
y=1410 in grey G5 and shrunk to fit W - 220 px.

Static parts (ticks, rings, dot rows) are "baked" once into merged pixel-row
spans and replayed each minute: the shapes are drawn through the toolkit into
a recorder; overlapping spans of one colour are merged along each row, and
identical spans on consecutive rows become one taller rect.
]]

local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs
local rad, deg, cos, sin, tan, sqrt, pi = math.rad, math.deg, math.cos, math.sin, math.tan, math.sqrt, math.pi
local atan2 = math.atan2 or math.atan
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

-- A thick round-capped ray from radius r1 to r2 at angle a.
local function ray(D, bb, g, r1, r2, a, w, c)
    local x0, y0 = pt(g, r1, a)
    local x1, y1 = pt(g, r2, a)
    D.line(bb, x0, y0, x1, y1, stroke(g, w), c)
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

-- A square-ended bar from radius r1 to r2 at angle a (mockup units).
local function rbar(D, bb, g, r1, r2, a, w, c)
    local x0, y0 = pt(g, r1, a)
    local x1, y1 = pt(g, r2, a)
    bar(D, bb, x0, y0, x1, y1, stroke(g, w), c)
end

-- An annulus r_mid +- half_w (mockup units) clipped to dial angles a0..a1
-- (degrees, may run past 360), with round ends. Used only while baking.
local function sector(D, b, g, r_mid, half_w, a0, a1, c)
    local ro, ri = sz(g, r_mid + half_w), sz(g, r_mid - half_w)
    local ro2, ri2 = ro * ro, ri * ri
    local span = a1 - a0
    local cx, cy = g.cx, g.cy
    for y = floor(cy - ro), ceil(cy + ro) do
        local dy = y + 0.5 - cy
        local yy = dy * dy
        if yy <= ro2 then
            local xo = sqrt(ro2 - yy)
            local run = nil
            for x = floor(cx - xo), ceil(cx + xo) do
                local dx = x + 0.5 - cx
                local r2 = dx * dx + yy
                local on = false
                if r2 <= ro2 and r2 >= ri2 then
                    on = ((deg(atan2(dx, -dy)) - a0) % 360) <= span
                end
                if on then
                    if not run then run = x end
                elseif run then
                    D.rect(b, run, y, x - run, 1, c); run = nil
                end
            end
            if run then D.rect(b, run, y, ceil(cx + xo) + 1 - run, 1, c) end
        end
    end
    for _, a in ipairs({ a0, a1 }) do
        local x, y = pt(g, r_mid, a)
        D.disc(b, x, y, sz(g, half_w), c)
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

-- ================================================================ D2 Platform

local PLATFORM_FILE = { "IBMPlexMono-Medium.ttf", "Inter-Medium.ttf" }

local function paint_platform(bb, ctx)
    local D, t = ctx.D, ctx.t
    local ft = foot(ctx, true)
    local _, g = geo(ctx, cy_for(ft))
    local cx, cy = g.cx, g.cy
    if not g.p_ticks then
        g.p_ticks = bake(ctx.W, ctx.H, function(b)
            for i = 0, 59 do
                if i % 5 ~= 0 then rbar(D, b, g, 476, 500, i * 6, 10, D.BLACK)
                else rbar(D, b, g, 392, 500, i * 6, 30, D.BLACK) end
            end
        end)
    end
    replay(D, bb, g.p_ticks)

    local ha, ma = angles(t)
    rbar(D, bb, g, -95, 300, ha, 52, D.BLACK)
    -- The minute hand jumps once a minute, like a station slave clock; it ends
    -- behind the hub in an open ring instead of a signal disc.
    rbar(D, bb, g, -135, 470, ma, 32, D.BLACK)
    local wx, wy = pt(g, -170, ma)
    D.disc(bb, wx, wy, sz(g, 42), D.BLACK)
    D.disc(bb, wx, wy, stroke(g, 22), D.WHITE)
    D.disc(bb, cx, cy, sz(g, 28), D.BLACK)

    -- the date (and AM/PM) sit below the dial, where the hands never reach
    draw_foot(bb, ctx, g, ft, "p_foot", PLATFORM_FILE, "DroidSansMono.ttf", 46)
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

-- ================================================================ D4 Daylight

--[[
Sunrise / sunset: a generic approximation that varies only with the month.
It is NOT location-aware: a mid-latitude day length,
    12 h + 2 h x cos(2 pi (month - 6.5) / 12)
(longest around midsummer in June/July, shortest in December/January),
centred on 12:00. Times are rounded to 5 minutes to show they are rough.
]]
local function sun_times(month)
    local len = 12 + 2 * cos(2 * pi * (month - 6.5) / 12)
    local function r5(h) return floor(h * 12 + 0.5) / 12 end
    return r5(12 - len / 2), r5(12 + len / 2)
end

-- Real times when the clock knows the location (ctx.loc, see the "Find my
-- location" setting), else the rough month curve above. rough = true then.
local function sun_for(ctx)
    local loc = ctx.loc
    if loc then
        local r, s = ctx.logic.sun_times(ctx.now, loc.lat, loc.lon)
        if r then return r, s, false end
    end
    local r, s = sun_times(ctx.t.month)
    return r, s, true
end

local function hm_text(h, twelve)
    local mins = floor(h * 60 + 0.5)
    local hh, mm = floor(mins / 60) % 24, mins % 60
    if twelve then
        local h12 = hh % 12
        if h12 == 0 then h12 = 12 end
        return string.format("%d:%02d", h12, mm) .. (hh < 12 and " AM" or " PM")
    end
    return string.format("%02d:%02d", hh, mm)
end

-- noon at the top, midnight at the bottom, clockwise: 06 left, 18 right
local function day_ang(h) return h / 24 * 360 + 180 end

local function paint_daylight(bb, ctx)
    local D, t = ctx.D, ctx.t
    -- the dial sits higher than the others, leaving room for the readout
    local st, g = geo(ctx, 640)
    local cx, cy = g.cx, g.cy
    local rise, set, rough = sun_for(ctx)

    -- the bands are baked once per rise/set pair (daily with a real location)
    local bake_key = ("%.3f/%.3f"):format(rise, set)
    if g.d_month ~= bake_key then
        g.d_night = bake(ctx.W, ctx.H, function(b)
            sector(D, b, g, 455, 36, day_ang(set), day_ang(rise + 24), G(D, 5))
        end)
        g.d_day = bake(ctx.W, ctx.H, function(b)
            sector(D, b, g, 455, 7, day_ang(rise), day_ang(set), G(D, 10))
        end)
        g.d_month = bake_key
    end
    if not g.d_hours then
        g.d_hours = bake(ctx.W, ctx.H, function(b)
            for i = 0, 23 do
                local x, y = pt(g, 375, day_ang(i))
                D.disc(b, x, y, stroke(g, i % 6 == 0 and 9 or 5), D.BLACK)
            end
        end)
    end
    if st.d_lab_k ~= tostring(ctx.twelve) then
        -- { text, x, y, align }: 12-hour "6 AM" / "6 PM" grow inward from the dots
        if ctx.twelve then
            st.d_lab = {
                { "12 PM", cx, cy - sz(g, 300), "center" }, { "12 AM", cx, cy + sz(g, 300), "center" },
                { "6 AM", cx - sz(g, 335), cy, "left" }, { "6 PM", cx + sz(g, 335), cy, "right" },
            }
        else
            st.d_lab = {
                { "12", cx, cy - sz(g, 300), "center" }, { "00", cx, cy + sz(g, 300), "center" },
                { "06", cx - sz(g, 310), cy, "center" }, { "18", cx + sz(g, 310), cy, "center" },
            }
        end
        st.d_lab_k = tostring(ctx.twelve)
    end
    -- day arc under the night band, so the band's round ends stay solid
    replay(D, bb, g.d_day)
    replay(D, bb, g.d_night)

    -- the pointer: a pale hairline under the dots and labels
    local now = t.hour + t.min / 60
    local a = day_ang(now)
    ray(D, bb, g, 0, 405, a, 8, G(D, 7))
    D.disc(bb, cx, cy, sz(g, 20), D.BLACK)
    replay(D, bb, g.d_hours)
    local lw = sz(g, 200)
    for _, l in ipairs(st.d_lab) do
        local fl = fit_face(ctx, "d_labf", INTER, SANS, sz(g, 46), l[1], lw)
        D.text(bb, fl, l[1], l[2], l[3], l[4], G(D, 3))
    end

    local px, py = pt(g, 455, a)
    if now > rise and now < set then          -- sun: an open ring by day
        D.disc(bb, px, py, sz(g, 52), D.BLACK)
        D.disc(bb, px, py, sz(g, 36), D.WHITE)
    else                                      -- moon: a solid disc on the night band
        D.disc(bb, px, py, sz(g, 56), D.WHITE)
        D.disc(bb, px, py, sz(g, 44), D.BLACK)
    end

    -- readout: big hh:mm, and a smaller AM/PM on the same baseline
    local maxw = ctx.W - 2 * sz(g, 110)
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    local digits = hh .. ":" .. mm
    local suffix = ctx.twelve and ctx.logic.ampm(ctx.now) or nil
    local pr, ps = sz(g, 170), sz(g, 66)
    local fr = cached_face(ctx, "d_read", INTER, SANS, pr, ctx.font)
    local fs = suffix and cached_face(ctx, "d_suf", INTER, SANS, ps, ctx.font)
    local wd = D.text_size(fr, digits)
    local ws = suffix and D.text_size(fs, suffix) or 0
    local gap = suffix and ps * 0.3 or 0
    local total = wd + gap + ws
    if total > maxw then
        local s = maxw / total * 0.97
        pr, ps = max(24, floor(pr * s)), max(24, floor(ps * s))
        fr = cached_face(ctx, "d_read_fit", INTER, SANS, pr, ctx.font)
        fs = suffix and cached_face(ctx, "d_suf_fit", INTER, SANS, ps, ctx.font)
        wd = D.text_size(fr, digits)
        ws = suffix and D.text_size(fs, suffix) or 0
        gap = suffix and ps * 0.3 or 0
        total = wd + gap + ws
    end
    local x0, base = cx - total / 2, ctx.H * 1330 / 1648
    D.text_baseline(bb, fr, digits, x0, base, "left", D.BLACK)
    if suffix then D.text_baseline(bb, fs, suffix, x0 + wd + gap, base, "left", D.BLACK) end

    local info = "rise " .. hm_text(rise, ctx.twelve) .. "  \194\183  set " .. hm_text(set, ctx.twelve)
    if rough then info = "~ " .. info end   -- no location: an estimate
    if ctx.show_date then info = date_text(ctx) .. "  \194\183  " .. info end
    draw_foot(bb, ctx, g, info, "d_info", INTER, SANS, 48)
end

-- ================================================================ D5 Orbit

local function paint_orbit(bb, ctx)
    local D, t = ctx.D, ctx.t
    local ft = foot(ctx, true)
    local _, g = geo(ctx, cy_for(ft))
    local cx, cy = g.cx, g.cy
    if not g.o_rings then
        g.o_rings = bake(ctx.W, ctx.H, function(b)
            local w = stroke(g, 8) / 2
            D.ring(b, cx, cy, sz(g, 250) + w, sz(g, 250) - w, G(D, 11))
            D.ring(b, cx, cy, sz(g, 432) + w, sz(g, 432) - w, G(D, 11))
        end)
        g.o_marks = bake(ctx.W, ctx.H, function(b)
            for i = 0, 11 do
                local x, y = pt(g, 432, i * 30)
                D.disc(b, x, y, stroke(g, i % 3 == 0 and 13 or 8), G(D, 6))
            end
        end)
    end
    replay(D, bb, g.o_rings)
    replay(D, bb, g.o_marks)
    D.disc(bb, cx, cy, sz(g, 20), D.BLACK)       -- the tiny "sun"

    local ha, ma = angles(t)
    -- comet trail behind the minute disc, fading out. Even ~17 px gaps, and
    -- the first dot clears the disc halo (at 12 deg the halo would bite it).
    for _, tr in ipairs({ { 27.5, 10, 11 }, { 22, 15, 9 }, { 15, 20, 7 } }) do
        local x, y = pt(g, 432, ma - tr[1])
        D.disc(bb, x, y, stroke(g, tr[2]), G(D, tr[3]))
    end

    local hx, hy = pt(g, 250, ha)
    local mx, my = pt(g, 432, ma)
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)   -- 24 h: "00".."23"
    D.disc(bb, hx, hy, sz(g, 88), D.WHITE)       -- halo: the disc floats over its ring
    D.disc(bb, hx, hy, sz(g, 78), D.BLACK)
    local fh = fit_face(ctx, "o_hour", INTER, SANS, sz(g, 100), hh, sz(g, 120))
    D.text(bb, fh, hh, hx, hy, "center", D.WHITE)
    D.disc(bb, mx, my, sz(g, 84), D.WHITE)
    D.disc(bb, mx, my, sz(g, 76), D.BLACK)
    D.disc(bb, mx, my, sz(g, 64), D.WHITE)
    local fm = fit_face(ctx, "o_min", INTER, SANS, sz(g, 82), mm, sz(g, 100))
    D.text(bb, fm, mm, mx, my, "center", D.BLACK)

    draw_foot(bb, ctx, g, ft, "o_foot", INTER, SANS, 52)
end

-- ================================================================ D6 Funhouse

--[[
The whole screen is the dial. A marquee band runs round the screen's edge:
60 minute cells cut by rays from the centre, in twelve 5-minute blocks that
alternate black and white, so the cells stretch towards the corners like a
funhouse mirror. The current minute's cell is lit (inverted). Big condensed
numerals sit just inside the band, and both hands telescope: whatever the
angle, the minute hand reaches the band and the hour hand the numerals.
The one Dials face that ignores the family's 100 px side margin, on purpose.
]]

local FUN_FILE = { "Anton-Regular.ttf", "Inter-Black.ttf" }
local FUN_FB = "NotoSans-Bold.ttf"

-- Distance from the centre to the edge of a box, along the ray at angle a
-- (degrees): the box reaches xl / xr left / right and yt / yb up / down.
local function reach(a, xl, xr, yt, yb)
    local t = rad(a)
    local sx, sy = sin(t), -cos(t)
    local s = huge
    if sx > 1e-9 then s = min(s, xr / sx) elseif sx < -1e-9 then s = min(s, xl / -sx) end
    if sy > 1e-9 then s = min(s, yb / sy) elseif sy < -1e-9 then s = min(s, yt / -sy) end
    return s
end

-- Geometry, baked band and the numeral glyphs, for this screen size and font.
local function fun_geo(ctx)
    local st, D = ctx.store, ctx.D
    local key = ctx.W .. "x" .. ctx.H .. "|" .. tostring(ctx.font)
    local g = st.fh
    if g and g.key == key then return g end
    if st.fh_num then D.free_glyphs(st.fh_num) end
    local W, H = ctx.W, ctx.H
    local u = min(W, H) / 1236
    g = { key = key, u = u, cx = W / 2, cy = H / 2 }
    st.fh = g
    local cx, cy = g.cx, g.cy
    local b = floor(84 * u)                       -- band width
    g.b = b
    local Bx, By = cx - b, cy - b                 -- band inner edge (half sizes)

    -- numerals: one glyph set (kept at the store's top level, where the
    -- screen frees it), each numeral touching a box just inside the band
    local name = D.font_name(FUN_FILE, FUN_FB, ctx.font)
    local m = D.fit_digits(name, FUN_FB, 2, false, 250 * u, 172 * u)
    st.fh_num = m
    local gap = 26 * u
    local Ex, Ey = Bx - gap, By - gap
    local nh = (m.top + m.bottom) / 2
    g.num = {}
    for i = 1, 12 do
        local s = tostring(i)
        local hw = D.cells_width(m, s) / 2
        local d = reach(i * 30, Ex - hw, Ex - hw, Ey - nh, Ey - nh)
        local x, y = cx + d * sin(rad(i * 30)), cy - d * cos(rad(i * 30))
        g.num[i] = { s, x, D.baseline_for(m, y), d, hw }
    end
    g.nh = nh
    -- the minute hand stops just short of the band
    local gm = 10 * u
    g.mbox = { Bx - gm, Bx - gm, By - gm, By - gm }

    -- the band: per pixel row, cut at the rays' crossings; black blocks are
    -- baked, and every cell's spans are kept so the current one can be lit
    local cells = {}
    for k = 0, 59 do cells[k] = {} end
    local tans = {}
    for k = 0, 59 do tans[k] = { tan(rad(k * 6)), cos(rad(k * 6)) } end
    local xs = {}
    local function row(y, x0, x1, out)
        local yc = y + 0.5
        local dy = cy - yc
        if dy == 0 then dy = 1e-6 end
        local n = 0
        for k = 0, 59 do
            local c = tans[k][2]
            if (c > 1e-9 and dy > 0) or (c < -1e-9 and dy < 0) then
                local x = cx + dy * tans[k][1]
                if x > x0 and x < x1 then n = n + 1; xs[n] = x end
            end
        end
        for i = n + 1, #xs do xs[i] = nil end
        table.sort(xs)
        local prev = x0
        for i = 1, n + 1 do
            local nx = (i <= n) and xs[i] or x1
            local a, z = floor(prev + 0.5), floor(nx + 0.5)
            if z > a then
                local ang = deg(atan2((prev + nx) / 2 - cx, dy)) % 360
                local cell = floor(ang / 6) % 60
                local sp = cells[cell]
                sp[#sp + 1] = a; sp[#sp + 1] = y; sp[#sp + 1] = z - a
                if floor(cell / 5) % 2 == 0 then out(a, y, z - a) end
            end
            prev = nx
        end
    end
    g.band = bake(W, H, function(rec)
        local function out(x, y, w) D.rect(rec, x, y, w, 1, D.BLACK) end
        for y = 0, H - 1 do
            if y < b or y >= H - b then row(y, 0, W, out)
            else row(y, 0, b, out); row(y, W - b, W, out) end
        end
        -- crisp outlines: the screen edge and the band's inner edge
        local t = max(4, floor(5 * u))
        D.frame(rec, 0, 0, W, H, t, D.BLACK)
        D.frame(rec, b - t, b - t, W - 2 * b + 2 * t, H - 2 * b + 2 * t, t, D.BLACK)
        -- minute rules inside the white blocks
        for k = 0, 59 do
            if k % 5 ~= 0 and floor(k / 5) % 2 == 1 then
                local a = k * 6
                local r0, r1 = reach(a, Bx, Bx, By, By), reach(a, cx, cx, cy, cy)
                local t2 = rad(a)
                bar(D, rec, cx + r0 * sin(t2), cy - r0 * cos(t2), cx + r1 * sin(t2), cy - r1 * cos(t2), t, D.BLACK)
            end
        end
    end)
    g.rules = bake(W, H, function(rec)      -- minute rules inside the black blocks
        local t = max(4, floor(5 * u))
        for k = 0, 59 do
            if k % 5 ~= 0 and floor(k / 5) % 2 == 0 then
                local a = k * 6
                local r0, r1 = reach(a, Bx, Bx, By, By), reach(a, cx, cx, cy, cy)
                local t2 = rad(a)
                bar(D, rec, cx + r0 * sin(t2), cy - r0 * cos(t2), cx + r1 * sin(t2), cy - r1 * cos(t2), t, D.WHITE)
            end
        end
    end)
    -- merge each cell's one-pixel spans into taller rects (same x and width)
    for k = 0, 59 do
        local sp, outp = cells[k], {}
        local i = 1
        while i <= #sp do
            local x, y, w, h = sp[i], sp[i + 1], sp[i + 2], 1
            local j = i + 3
            while j <= #sp and sp[j] == x and sp[j + 2] == w and sp[j + 1] == y + h do
                h = h + 1; j = j + 3
            end
            outp[#outp + 1] = x; outp[#outp + 1] = y; outp[#outp + 1] = w; outp[#outp + 1] = h
            i = j
        end
        cells[k] = outp
    end
    g.cells = cells
    return g
end

-- Hour hand length at angle a (degrees): blended between the two numerals it
-- lies between, each less its own half-size along the hand and `clear`.
local function hour_len(g, a, clear)
    local t = rad(a)
    local sx, sy = abs(sin(t)), abs(cos(t))
    local function stop(i)
        local n = g.num[(i - 1) % 12 + 1]
        return n[4] - (n[5] * sx + g.nh * sy) - clear
    end
    local h = a / 30
    local i = floor(h)
    local f = h - i
    return max(0, stop(i) * (1 - f) + stop(i + 1) * f)
end

local function paint_funhouse(bb, ctx)
    local D, t = ctx.D, ctx.t
    local st = ctx.store
    local g = fun_geo(ctx)
    local u, cx, cy = g.u, g.cx, g.cy

    replay(D, bb, g.band)
    -- the current minute's cell lights up: inverted against its block
    local lit = floor(t.min / 5) % 2 == 0 and D.WHITE or D.BLACK
    local cr = g.cells[t.min]
    for i = 1, #cr, 4 do D.rect(bb, cr[i], cr[i + 1], cr[i + 2], cr[i + 3], lit) end
    replay(D, bb, g.rules)

    local ha, ma = angles(t)
    -- minute hand: a long square bar on a white halo, crossing the numerals.
    -- Its reach box shrinks by the halo's half width projected on each axis,
    -- so the bar's square corners never bite into the band.
    local mb, hw = g.mbox, 28 * u
    local ca, sa = abs(cos(rad(ma))), abs(sin(rad(ma)))
    local ml = reach(ma, mb[1] - hw * ca, mb[2] - hw * ca, mb[3] - hw * sa, mb[4] - hw * sa)
    local mx, my = D.polar(cx, cy, ml - 6 * u, rad(ma))
    local bx, by = D.polar(cx, cy, -90 * u, rad(ma))
    local hx2, hy2 = D.polar(cx, cy, ml, rad(ma))
    bar(D, bb, bx, by, hx2, hy2, 2 * hw, D.WHITE)
    bar(D, bb, bx, by, mx, my, 36 * u, D.BLACK)

    -- numerals over the hands; the minute hand slips behind the ones it
    -- crosses, through a white outline, so both stay readable
    local m = st.fh_num
    local o = max(4, floor(12 * u))
    for i = 1, 12 do
        local n = g.num[i]
        local da = abs((i * 30 - ma + 180) % 360 - 180)
        if da < 25 then
            for _, d in ipairs({ { o, 0 }, { -o, 0 }, { 0, o }, { 0, -o },
                { o * 0.7, o * 0.7 }, { -o * 0.7, o * 0.7 }, { o * 0.7, -o * 0.7 }, { -o * 0.7, -o * 0.7 } }) do
                D.draw_cells(bb, m, n[1], n[2] + d[1], n[3] + d[2], D.WHITE)
            end
        end
        D.draw_cells(bb, m, n[1], n[2], n[3], D.BLACK)
    end

    -- date / AM/PM between the hub and the 6, on a white plate: the minute
    -- hand slips behind it like it does behind the numerals
    local ft = foot(ctx, true)
    if ft then
        ft = ft:upper()
        local f = fit_face(ctx, "fh_foot", FUN_FILE, FUN_FB, 96 * u, ft, g.b * 7)
        local fy = cy + (g.num[6][4] - g.nh) * 0.5
        local tw, th = D.text_size(f, ft)
        D.rect(bb, cx - tw / 2 - o, fy - th * 0.32 - o, tw + 2 * o, th * 0.64 + 2 * o, D.WHITE)
        D.text(bb, f, ft, cx, fy, "center", G(D, 5))
    end

    -- hour hand last, on its own white outline: fat, round-capped, with a
    -- white racing stripe. It telescopes too, stopping just short of the
    -- numeral it is heading for.
    local hl = hour_len(g, ha, 30 * u + 35 * u)
    local hx, hy = D.polar(cx, cy, hl, rad(ha))
    D.line(bb, cx, cy, hx, hy, 86 * u, D.WHITE)
    D.line(bb, cx, cy, hx, hy, 70 * u, D.BLACK)
    local sx0, sy0 = D.polar(cx, cy, 90 * u, rad(ha))
    local sx1, sy1 = D.polar(cx, cy, max(100 * u, hl - 45 * u), rad(ha))
    D.line(bb, sx0, sy0, sx1, sy1, 14 * u, D.WHITE)

    D.disc(bb, cx, cy, 50 * u, D.BLACK)       -- hub
    D.disc(bb, cx, cy, 18 * u, D.WHITE)
end

return {
    { id = "d1_quiet", name = "Quiet",
      file = QUIET_FILE, fallback = "NotoSerif-Italic.ttf", paint = paint_quiet },
    { id = "d2_platform", name = "Platform",
      file = PLATFORM_FILE, fallback = "DroidSansMono.ttf", paint = paint_platform },
    { id = "d3_sixty", name = "Sixty",
      file = SIXTY_FILE, fallback = "NotoSerif-Bold.ttf", paint = paint_sixty },
    { id = "d4_daylight", name = "Daylight",
      file = INTER, fallback = SANS, paint = paint_daylight },
    { id = "d5_orbit", name = "Orbit",
      file = INTER, fallback = SANS, paint = paint_orbit },
    { id = "d6_funhouse", name = "Funhouse",
      file = FUN_FILE, fallback = FUN_FB, paint = paint_funhouse },
}
