--[[
Desk clock faces, family "Dials": the time is read from position, not digits.

  d1_quiet     Quiet     minimal analog with a lamp-cast shadow
  d2_platform  Platform  station-style dial, open-ring counterweight
  d3_sixty     Sixty     60 minute pearls round a big hour numeral
  d4_daylight  Daylight  24-hour dial, noon at the top, night band
  d5_orbit     Orbit     hour and minute discs orbiting on two rings

Layout comes from the mockup (mockups/D-dials.html), drawn for a 1236x1648
screen and scaled by k = min(W/1236, H/1648) about the dial centre.

Static parts (ticks, rings, dot rows) are "baked" once into merged pixel-row
spans and replayed each minute: the shapes are drawn through the toolkit into
a recorder; overlapping spans of one colour are merged along each row, and
identical spans on consecutive rows become one taller rect.
]]

local floor, max, min, rad, cos, pi = math.floor, math.max, math.min, math.rad, math.cos, math.pi

-- Mockup grey G(n): 0 = black .. 15 = white.
local function G(D, n) return D.grey((15 - n) / 15) end

-- Shared geometry, reset when the screen size changes.
local function geo(ctx)
    local st, D = ctx.store, ctx.D
    local key = ctx.W .. "x" .. ctx.H
    if st.key ~= key then
        for _, v in pairs(st) do
            if type(v) == "table" and v.owned then D.free_glyphs(v) end
        end
        for k in pairs(st) do st[k] = nil end
        st.key = key
        st.k = min(ctx.W / 1236, ctx.H / 1648)
        st.cx, st.cy = ctx.W / 2, ctx.H * 790 / 1648
    end
    return st
end

-- Size in mockup px -> device px (strokes and dots never under 4 px).
local function sz(st, v) return v * st.k end
local function stroke(st, v) return max(4, v * st.k) end

-- Point at mockup radius r and angle deg (0 = 12 o'clock, clockwise).
local function pt(st, r, deg)
    local a = rad(deg)
    return st.cx + r * st.k * math.sin(a), st.cy - r * st.k * cos(a)
end

-- A thick ray from radius r1 to r2 at angle deg.
local function ray(D, bb, st, r1, r2, deg, w, c)
    local x0, y0 = pt(st, r1, deg)
    local x1, y1 = pt(st, r2, deg)
    D.line(bb, x0, y0, x1, y1, stroke(st, w), c)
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

-- The bottom line: date and/or AM/PM (12-hour clock); nil when there's nothing.
local function foot_text(ctx)
    local s = ctx.show_date and date_text(ctx) or nil
    if ctx.twelve then
        local ap = ctx.logic.ampm(ctx.now)
        s = s and (s .. "  \194\183  " .. ap) or ap
    end
    return s
end

-- Text face cached per font override.
local function cached_face(ctx, slot, file, fallback, px, override)
    local st = ctx.store
    local key = tostring(override) .. "|" .. floor(px)
    if st[slot .. "_k"] ~= key then
        st[slot] = ctx.D.face(file, fallback, px, override)
        st[slot .. "_k"] = key
    end
    return st[slot]
end

-- Smooth hour-hand angle (degrees) and minute angle.
local function angles(t)
    return (t.hour % 12 + t.min / 60) * 30, t.min * 6
end

local INTER, SANS = { "Inter-Medium.ttf" }, "NotoSans-Regular.ttf"

-- ================================================================ D1 Quiet

local QUIET_FILE = { "InstrumentSerif-Italic.ttf", "Fraunces-SemiBold.ttf" }

local function paint_quiet(bb, ctx)
    local D, t = ctx.D, ctx.t
    local st = geo(ctx)
    local cx, cy = st.cx, st.cy
    if not st.q_marks then
        st.q_marks = bake(ctx.W, ctx.H, function(b)
            local bw, bl = sz(st, 22), sz(st, 120)
            D.rect(b, cx - sz(st, 34), cy - sz(st, 560), bw, bl, D.BLACK)   -- twin bar at 12
            D.rect(b, cx + sz(st, 12), cy - sz(st, 560), bw, bl, D.BLACK)
            D.rect(b, cx + sz(st, 440), cy - bw / 2, bl, bw, D.BLACK)       -- 3
            D.rect(b, cx - bw / 2, cy + sz(st, 440), bw, bl, D.BLACK)       -- 6
            D.rect(b, cx - sz(st, 560), cy - bw / 2, bl, bw, D.BLACK)       -- 9
        end)
        st.q_dots = bake(ctx.W, ctx.H, function(b)
            for i = 1, 11 do
                if i % 3 ~= 0 then
                    local x, y = pt(st, 520, i * 30)
                    D.disc(b, x, y, stroke(st, 10), G(D, 8))
                end
            end
        end)
    end
    replay(D, bb, st.q_marks)
    replay(D, bb, st.q_dots)

    local ha, ma = angles(t)
    local function hands(off, c)
        local hx, hy = pt(st, 300, ha)
        local mx, my = pt(st, 460, ma)
        local tx, ty = pt(st, -70, ma)
        D.line(bb, cx + off, cy + off, hx + off, hy + off, stroke(st, 46), c)
        D.line(bb, tx + off, ty + off, mx + off, my + off, stroke(st, 28), c)
    end
    hands(sz(st, 16), G(D, 11))     -- the pale shadow, down-right, like a desk lamp
    hands(0, D.BLACK)
    D.disc(bb, cx, cy, sz(st, 42), D.BLACK)
    D.disc(bb, cx, cy, stroke(st, 13), D.WHITE)   -- pinhole

    if ctx.show_date then
        -- The date is the face's only text: a small italic serif.
        local f = cached_face(ctx, "q_date", { "InstrumentSerif-Italic.ttf" }, "NotoSerif-Italic.ttf",
            sz(st, 64), ctx.font)
        D.text(bb, f, date_text(ctx), cx, ctx.H * 1470 / 1648, "center", G(D, 5))
    end
end

-- ================================================================ D2 Platform

local PLATFORM_FILE = { "IBMPlexMono-Medium.ttf", "Inter-Medium.ttf" }

local function paint_platform(bb, ctx)
    local D, t = ctx.D, ctx.t
    local st = geo(ctx)
    local cx, cy = st.cx, st.cy
    if not st.p_ticks then
        st.p_ticks = bake(ctx.W, ctx.H, function(b)
            for i = 0, 59 do
                if i % 5 ~= 0 then ray(D, b, st, 536, 560, i * 6, 12, D.BLACK)
                else ray(D, b, st, 440, 556, i * 6, 36, D.BLACK) end
            end
        end)
    end
    replay(D, bb, st.p_ticks)

    if ctx.show_date then
        -- small boxed day-of-month window above 6
        local wx, wy, ww, wh = cx - sz(st, 78), cy + sz(st, 230), sz(st, 156), sz(st, 92)
        local b = stroke(st, 12)
        D.rect(bb, wx, wy, ww, wh, D.BLACK)
        D.rect(bb, wx + b, wy + b, ww - 2 * b, wh - 2 * b, D.WHITE)
        local f = cached_face(ctx, "p_date", PLATFORM_FILE, "DroidSansMono.ttf", sz(st, 70), ctx.font)
        D.text(bb, f, string.format("%02d", t.day), cx, wy + wh / 2, "center", D.BLACK)
    end

    local ha, ma = angles(t)
    ray(D, bb, st, -110, 320, ha, 58, D.BLACK)
    -- The minute hand jumps once a minute, like a station slave clock; it ends
    -- behind the hub in an open ring instead of a signal disc.
    ray(D, bb, st, -150, 505, ma, 36, D.BLACK)
    local wx, wy = pt(st, -190, ma)
    D.disc(bb, wx, wy, sz(st, 50), D.BLACK)
    D.disc(bb, wx, wy, stroke(st, 26), D.WHITE)
    D.disc(bb, cx, cy, sz(st, 30), D.BLACK)
    D.disc(bb, cx, cy, stroke(st, 12), G(D, 8))
end

-- ================================================================ D3 Sixty

local SIXTY_FILE = { "Fraunces-SemiBold.ttf" }

local function paint_sixty(bb, ctx)
    local D, t = ctx.D, ctx.t
    local st = geo(ctx)
    local cx, cy = st.cx, st.cy
    if not st.s_px then
        st.s_px, st.s_py = {}, {}
        for i = 0, 59 do st.s_px[i], st.s_py[i] = pt(st, 530, i * 6) end
        st.s_r = {
            past = stroke(st, 16), past5 = stroke(st, 22),
            fut = stroke(st, 12), fut5 = stroke(st, 18),
            now = sz(st, 34), eye = stroke(st, 14),
        }
    end
    local px, py, R = st.s_px, st.s_py, st.s_r
    local m = t.min
    local pale = G(D, 11)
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
        st.s_hour = D.fit_digits(name, "NotoSerif-Bold.ttf", 2, false, sz(st, 500), sz(st, 270))
        st.s_hour_k = fkey
    end
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    local hm = st.s_hour
    D.draw_cells(bb, hm, hh, cx, D.baseline_for(hm, cy - sz(st, 30)), D.BLACK)

    D.line(bb, cx - sz(st, 60), cy + sz(st, 200), cx + sz(st, 60), cy + sz(st, 200), stroke(st, 10), G(D, 8))
    local fl = cached_face(ctx, "s_lab", INTER, SANS, sz(st, 78), nil)
    D.text(bb, fl, ":" .. mm .. ampm_suffix(ctx), cx, cy + sz(st, 272), "center", G(D, 5))
    if ctx.show_date then
        local fd = cached_face(ctx, "s_date", INTER, SANS, sz(st, 60), nil)
        D.text(bb, fd, date_text(ctx), cx, ctx.H * 1470 / 1648, "center", G(D, 8))
    end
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
    local st0 = geo(ctx)
    -- the dial sits a little higher than the others, leaving room for the readout
    if not st0.dg then st0.dg = { k = st0.k, cx = st0.cx, cy = ctx.H * 730 / 1648 } end
    local st = st0.dg
    local cx, cy = st.cx, st.cy
    local rise, set, rough = sun_for(ctx)

    -- rings are baked once per rise/set pair (daily with a real location)
    local bake_key = ("%.3f/%.3f"):format(rise, set)
    if st0.d_month ~= bake_key then
        -- a partial ring = a row of overlapping stamped dots (baked per month)
        local function dot_arc(b, r, d0, d1, dr, c)
            local n = math.ceil(math.abs(d1 - d0) * pi * r / 180 / (dr * 0.6))
            for i = 0, n do
                local x, y = pt(st, r, d0 + (d1 - d0) * i / n)
                D.disc(b, x, y, stroke(st, dr), c)
            end
        end
        st0.d_night = bake(ctx.W, ctx.H, function(b)
            dot_arc(b, 500, day_ang(set), day_ang(rise + 24), 40, G(D, 5))
        end)
        st0.d_day = bake(ctx.W, ctx.H, function(b)
            dot_arc(b, 500, day_ang(rise), day_ang(set), 12, G(D, 11))
        end)
        st0.d_month = bake_key
    end
    if not st0.d_hours then
        st0.d_hours = bake(ctx.W, ctx.H, function(b)
            for i = 0, 23 do
                local x, y = pt(st, 400, day_ang(i))
                D.disc(b, x, y, stroke(st, i % 6 == 0 and 14 or 8), D.BLACK)
            end
        end)
        st0.d_lab = {}
        local names = ctx.twelve and { [0] = "12 AM", [6] = "6 AM", [12] = "12 PM", [18] = "6 PM" } or {}
        for _, h in ipairs({ 0, 6, 12, 18 }) do
            -- wider "6 AM" / "6 PM" sit further in, clear of the hour dots
            local x, y = pt(st, (ctx.twelve and h % 12 == 6) and 280 or 330, day_ang(h))
            st0.d_lab[#st0.d_lab + 1] = { names[h] or tostring(h), x, y }
        end
    end
    replay(D, bb, st0.d_night)
    replay(D, bb, st0.d_day)
    replay(D, bb, st0.d_hours)
    local fl = cached_face(ctx, "d_labf", INTER, SANS, sz(st, 64), ctx.font)
    for _, l in ipairs(st0.d_lab) do D.text(bb, fl, l[1], l[2], l[3], "center", D.BLACK) end

    local now = t.hour + t.min / 60
    local a = day_ang(now)
    ray(D, bb, st, 0, 430, a, 18, D.BLACK)
    D.disc(bb, cx, cy, sz(st, 26), D.BLACK)
    local px, py = pt(st, 500, a)
    if now > rise and now < set then          -- sun: an open ring by day
        D.disc(bb, px, py, sz(st, 58), D.BLACK)
        D.disc(bb, px, py, sz(st, 40), D.WHITE)
    else                                      -- moon: a solid disc on the night band
        D.disc(bb, px, py, sz(st, 60), D.WHITE)
        D.disc(bb, px, py, sz(st, 46), D.BLACK)
    end

    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    local fr = cached_face(ctx, "d_read", INTER, SANS, sz(st, 116), ctx.font)
    D.text(bb, fr, hh .. ":" .. mm .. ampm_suffix(ctx), cx, ctx.H * 1392 / 1648, "center", D.BLACK)
    local info = "rise " .. hm_text(rise, ctx.twelve) .. "  \194\183  set " .. hm_text(set, ctx.twelve)
    if rough then info = "~ " .. info end   -- no location: an estimate
    if ctx.show_date then info = date_text(ctx) .. "  \194\183  " .. info end
    local fi = cached_face(ctx, "d_info", INTER, SANS, sz(st, 54), ctx.font)
    D.text(bb, fi, info, cx, ctx.H * 1490 / 1648, "center", G(D, 6))
end

-- ================================================================ D5 Orbit

local function paint_orbit(bb, ctx)
    local D, t = ctx.D, ctx.t
    local st = geo(ctx)
    local cx, cy = st.cx, st.cy
    if not st.o_rings then
        st.o_rings = bake(ctx.W, ctx.H, function(b)
            local w = stroke(st, 10) / 2
            D.ring(b, cx, cy, sz(st, 285) + w, sz(st, 285) - w, G(D, 11))
            D.ring(b, cx, cy, sz(st, 485) + w, sz(st, 485) - w, G(D, 11))
        end)
        st.o_marks = bake(ctx.W, ctx.H, function(b)
            for i = 0, 11 do
                local x, y = pt(st, 485, i * 30)
                D.disc(b, x, y, stroke(st, i % 3 == 0 and 16 or 10), G(D, 6))
            end
        end)
    end
    replay(D, bb, st.o_rings)
    replay(D, bb, st.o_marks)
    D.disc(bb, cx, cy, sz(st, 22), D.BLACK)       -- the tiny "sun"

    local ha, ma = angles(t)
    -- comet trail behind the minute disc: palest and smallest first
    for _, tr in ipairs({ { 28, 20, 12 }, { 22, 28, 9 }, { 15, 36, 6 } }) do
        local x, y = pt(st, 485, ma - tr[1])
        D.disc(bb, x, y, stroke(st, tr[2]), G(D, tr[3]))
    end

    local hx, hy = pt(st, 285, ha)
    local mx, my = pt(st, 485, ma)
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    hh = tostring(tonumber(hh))                   -- "9", not "09", inside the disc
    D.disc(bb, hx, hy, sz(st, 98), D.WHITE)       -- halo: the disc floats over its ring
    D.disc(bb, hx, hy, sz(st, 86), D.BLACK)
    local fh = cached_face(ctx, "o_hour", INTER, SANS, sz(st, 112), ctx.font)
    D.text(bb, fh, hh, hx, hy, "center", D.WHITE)
    D.disc(bb, mx, my, sz(st, 84), D.BLACK)
    D.disc(bb, mx, my, sz(st, 70), D.WHITE)
    local fm = cached_face(ctx, "o_min", INTER, SANS, sz(st, 92), ctx.font)
    D.text(bb, fm, mm, mx, my, "center", D.BLACK)

    local foot = foot_text(ctx)
    if foot then
        local fd = cached_face(ctx, "o_date", INTER, SANS, sz(st, 60), ctx.font)
        D.text(bb, fd, foot, cx, ctx.H * 1470 / 1648, "center", G(D, 8))
    end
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
}
