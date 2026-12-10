--[[
Desk clock faces, family F: "Ambient". Time read through shapes and patterns.

  f1_daygrid  Day Grid   144 ten-minute cells; the current one fills as it passes
  f2_flip     Flip Deck  two flip cards with a split line and a thinning deck
  f3_tearoff  Tear-off   an hour per page; the corner curls as the minutes pass
  f4_horizon  Horizon    the sun crosses the sky by day, the moon by night
  f5_tally    Tally Wall a scratched bar per finished hour, 60 minute dots

Layout is authored in device pixels (1236 x 1648) and scaled by W and H.
Everything that varies (birds, stars, the lean of tally bars) comes from a
small arithmetic hash of the date and hour, so a face never shimmers between
repaints of the same minute.
]]

local floor, max, min, sqrt = math.floor, math.max, math.min, math.sqrt
local cos, sin, pi = math.cos, math.sin, math.pi

-- ---------------------------------------------------------------- helpers

-- Font lists: the first one present in fonts/ wins, then the KOReader fallback.
local INTER_M = { "Inter-Medium.ttf" }
local INTER_B = { "Inter-Black.ttf" }
local BEBAS = { "BebasNeue-Regular.ttf", "Inter-Black.ttf" }
local ZILLA = { "ZillaSlab-Bold.ttf", "Fraunces-SemiBold.ttf" }
local FRAUNCES = { "Fraunces-SemiBold.ttf" }
local SANS, SANS_B, SERIF_B = "NotoSans-Regular.ttf", "NotoSans-Bold.ttf", "NotoSerif-Bold.ttf"

-- Deterministic 0..1 value from a non-negative integer (Park-Miller steps;
-- every product stays below 2^53, so it is exact in doubles).
local function hash01(n)
    local x = floor(n) % 2147483646 + 1
    for _ = 1, 3 do x = (x * 16807) % 2147483647 end
    return x / 2147483647
end

-- Scale factors from the authored 1236 x 1648 canvas.
local function scale(ctx)
    local sx, sy = ctx.W / 1236, ctx.H / 1648
    return sx, sy, min(sx, sy)
end

-- Text face, cached in the store (keyed by size and override).
local function face(ctx, file, fb, px, override)
    local k = "f|" .. tostring(file[1]) .. "|" .. floor(px) .. "|" .. tostring(override)
    local f = ctx.store[k]
    if not f then
        f = ctx.D.face(file, fb, px, override)
        ctx.store[k] = f
    end
    return f
end

-- Big-digit metrics, kept at the top level of the store so the screen frees
-- their glyph bitmaps when the store is dropped.
local function digits(ctx, key, file, fb, cells, colon, w, h, override)
    local k = "m|" .. key .. "|" .. tostring(override)
    local m = ctx.store[k]
    if not m then
        local D = ctx.D
        m = D.fit_digits(D.font_name(file, fb, override), fb, cells, colon, w, h)
        ctx.store[k] = m
    end
    return m
end

-- Draw digits (and ':') in fixed cells with their left edge at x.
local function cells_left(D, bb, m, text, x, baseline, color)
    local w = D.cells_width(m, text)
    D.draw_cells(bb, m, text, x + w / 2, baseline, color)
    return w
end

-- Text with extra letter spacing `ls` (px), on a baseline.
local function spaced(D, bb, f, text, x, baseline, align, color, ls)
    local chars, widths, total = {}, {}, 0
    for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        local w = D.text_size(f, ch)
        chars[#chars + 1], widths[#widths + 1] = ch, w
        total = total + w
    end
    total = total + ls * max(0, #chars - 1)
    if align == "center" then x = x - total / 2 elseif align == "right" then x = x - total end
    for i, ch in ipairs(chars) do
        D.text_baseline(bb, f, ch, x, baseline, "left", color)
        x = x + widths[i] + ls
    end
    return total
end

local function upper_date(ctx)
    return ctx.logic.short_date_text(ctx.now):upper()           -- "THU 10 DEC"
end

local function ampm(t) return t.hour < 12 and "AM" or "PM" end

-- Row spans: consecutive rows with the same left edge and width are merged
-- into one rectangle (a leaning bar or a disc's middle needs far fewer rects).
local span = {}
local function span_flush(D, bb)
    if span.h and span.h > 0 then D.rect(bb, span.x, span.y, span.w, span.h, span.c) end
    span.h = 0
end
local function span_row(D, bb, lo, hi, y, c)
    local x, w = floor(lo), floor(hi - lo + 1)
    if w <= 0 then return end
    if span.h and span.h > 0 and span.x == x and span.w == w and span.c == c and span.y + span.h == y then
        span.h = span.h + 1
    else
        span_flush(D, bb)
        span.x, span.y, span.w, span.h, span.c = x, y, w, 1, c
    end
end

-- Filled disc (same pixels as D.disc), merged into spans.
local function disc(D, bb, cx, cy, r, c)
    if r <= 0 then return end
    span.h = 0
    local r2 = r * r
    for dy = -floor(r), floor(r) do
        local hw = sqrt(max(0, r2 - dy * dy))
        local lo = cx - hw
        span_row(D, bb, lo, lo + 2 * hw, floor(cy + dy), c)
    end
    span_flush(D, bb)
end

-- Thick round-capped line, same shape as D.line, but without per-row tables
-- and closures, and merged into spans.
local function capsule(D, bb, x0, y0, x1, y1, w, c)
    local r = max(0.5, w / 2)
    span.h = 0
    local r2 = r * r
    local dx, dy = x1 - x0, y1 - y0
    local len2 = dx * dx + dy * dy
    local L = sqrt(len2)
    for y = floor(min(y0, y1) - r), math.ceil(max(y0, y1) + r) do
        local lo, hi = math.huge, -math.huge
        local e = y - y0
        if e * e <= r2 then
            local hw = sqrt(r2 - e * e)
            lo, hi = min(lo, x0 - hw), max(hi, x0 + hw)
        end
        e = y - y1
        if e * e <= r2 then
            local hw = sqrt(r2 - e * e)
            lo, hi = min(lo, x1 - hw), max(hi, x1 + hw)
        end
        if len2 > 0 then
            if dy == 0 then
                if math.abs(y - y0) <= r then lo, hi = min(lo, x0, x1), max(hi, x0, x1) end
            else
                local c0 = -(y - y0) * dx
                local xa, xb = (-r * L - c0) / dy + x0, (r * L - c0) / dy + x0
                if xa > xb then xa, xb = xb, xa end
                local d0 = (y - y0) * dy
                if dx ~= 0 then
                    local ta, tb = -d0 / dx + x0, (len2 - d0) / dx + x0
                    if ta > tb then ta, tb = tb, ta end
                    xa, xb = max(xa, ta), min(xb, tb)
                elseif d0 < 0 or d0 > len2 then
                    xa, xb = 1, 0
                end
                if xb >= xa then lo, hi = min(lo, xa), max(hi, xb) end
            end
        end
        if hi >= lo then span_row(D, bb, lo, hi, y, c) end
    end
    span_flush(D, bb)
end

-- Rounded rectangle: two rects plus four corner discs.
local function rrect(D, bb, x, y, w, h, r, c)
    D.rect(bb, x + r, y, w - 2 * r, h, c)
    D.rect(bb, x, y + r, w, h - 2 * r, c)
    disc(D, bb, x + r, y + r, r, c)
    disc(D, bb, x + w - r - 1, y + r, r, c)
    disc(D, bb, x + r, y + h - r - 1, r, c)
    disc(D, bb, x + w - r - 1, y + h - r - 1, r, c)
end

-- Only the part of a rounded rectangle from row `cut` down (cut > y + r):
-- for deck leaves, whose upper part is always hidden by the card above.
local function rrect_bottom(D, bb, x, y, w, h, r, c, cut)
    D.rect(bb, x, cut, w, y + h - r - cut, c)
    D.rect(bb, x + r, y + h - r, w - 2 * r, r, c)
    disc(D, bb, x + r, y + h - r - 1, r, c)
    disc(D, bb, x + w - r - 1, y + h - r - 1, r, c)
end

-- ---------------------------------------------------------------- F1 Day Grid
-- One row = 2 hours (12 cells of 10 minutes). A wider gutter every 3 rows
-- splits the day into quarters. Sleep hours (fixed 22:00-06:00) are grey.

local function paint_daygrid(bb, ctx)
    local D, t = ctx.D, ctx.t
    local sx, sy, s = scale(ctx)
    local BLACK, WHITE, GREY = D.BLACK, D.WHITE, D.grey(0.47)
    local C, P, GUT = floor(76 * s), floor(92 * s), floor(20 * s)
    local gx = floor((ctx.W - (11 * P + C)) / 2)
    local gy = floor(130 * sy)
    local cur = t.hour * 6 + floor(t.min / 10)
    local b = max(4, floor(10 * s))
    local dot = max(4, 7 * s)
    for i = 0, 143 do
        local r, c = floor(i / 12), i % 12
        local x, y = gx + c * P, gy + r * P + floor(r / 3) * GUT
        local hr = floor(i / 6)
        local col = (hr < 6 or hr >= 22) and GREY or BLACK
        if i < cur then
            D.rect(bb, x, y, C, C, col)
        elseif i == cur then
            D.rect(bb, x, y, C, C, BLACK)
            D.rect(bb, x + b, y + b, C - 2 * b, C - 2 * b, WHITE)
            local f = floor((C - 2 * b) * (t.min % 10) / 10 + 0.5)
            if f > 0 then D.rect(bb, x + b, y + C - b - f, C - 2 * b, f, GREY) end
        else
            disc(D, bb, x + C / 2, y + C / 2, dot, col)
        end
    end

    -- time set left, date right (on purpose)
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    local m = digits(ctx, "dg", INTER_M, SANS, 4, true, 0.6 * ctx.W, 124 * sy, ctx.font)
    local base = D.baseline_for(m, 1408 * sy)
    local left = floor(74 * sx)
    local w = cells_left(D, bb, m, hh .. ":" .. mm, left, base, BLACK)
    local small = face(ctx, INTER_M, SANS, 52 * s)
    if ctx.twelve then
        D.text_baseline(bb, small, ampm(t), left + w + 22 * s, base, "left", GREY)
    end
    if ctx.show_date then
        D.text_baseline(bb, small, upper_date(ctx), ctx.W - left, base, "right", BLACK)
    end
end

-- ---------------------------------------------------------------- F2 Flip Deck
-- Two cards stepping right like a hand-stacked pile. Under each card a deck of
-- spare leaves thins out: the hour deck by one leaf every 6 hours, the minute
-- deck every 20 minutes.

local function flip_card(D, bb, ctx, m, x, y, w, h, r, text, leaves)
    local _, sy, s = scale(ctx)
    local BLACK, WHITE, GREY = D.BLACK, D.WHITE, D.grey(0.47)
    local step, edge = floor(16 * sy), max(4, floor(6 * s))
    -- flat shadow under the last leaf, falling right
    rrect(D, bb, x + floor(20 * s), y + leaves * step + floor(22 * sy), w, h, r, GREY)
    -- spare leaves: black-edged white copies; only their bottom strips show
    for k = leaves, 1, -1 do
        local ly = y + k * step
        local cut = ly + h - r - step          -- rows above are covered by the card above
        rrect_bottom(D, bb, x, ly, w, h, r, BLACK, cut)
        rrect_bottom(D, bb, x + edge, ly + edge, w - 2 * edge, h - 2 * edge, r - edge, WHITE, cut)
    end
    rrect(D, bb, x, y, w, h, r, BLACK)
    D.draw_cells(bb, m, text, x + w / 2, D.baseline_for(m, y + h / 2), WHITE)
    -- the split, then the hinge pins on both sides
    local sh = max(6, floor(12 * sy))
    D.rect(bb, x, y + floor(h / 2 - sh / 2), w, sh, WHITE)
    local pw, ph = floor(24 * s), floor(72 * sy)
    D.rect(bb, x - floor(16 * s), y + floor(h / 2 - ph / 2), pw, ph, GREY)
    D.rect(bb, x + w - floor(8 * s), y + floor(h / 2 - ph / 2), pw, ph, GREY)
end

local function paint_flip(bb, ctx)
    local D, t = ctx.D, ctx.t
    local sx, sy, s = scale(ctx)
    local w, h, r = floor(900 * sx), floor(580 * sy), floor(44 * s)
    local m = digits(ctx, "flip", BEBAS, SANS_B, 2, false, 0.74 * w, 0.64 * h, ctx.font)
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    local hx, hy = floor(150 * sx), floor(140 * sy)
    flip_card(D, bb, ctx, m, hx, hy, w, h, r, hh, math.ceil((24 - t.hour) / 6))
    flip_card(D, bb, ctx, m, floor(210 * sx), floor(870 * sy), w, h, r, mm, math.ceil((60 - t.min) / 20))
    if ctx.twelve then
        local f = face(ctx, INTER_M, SANS, 44 * s)
        D.text(bb, f, ampm(t), hx + floor(40 * s), hy + h - floor(52 * sy), "left", D.WHITE)
    end
    if ctx.show_date then
        local f = face(ctx, INTER_M, SANS, 46 * s)
        spaced(D, bb, f, upper_date(ctx), hx, floor(1610 * sy), "left", D.BLACK, floor(3 * s))
    end
end

-- ---------------------------------------------------------------- F3 Tear-off
-- The hour is the big "date" number of a tear-off calendar page. The bottom
-- right corner curls a little more each minute, waiting to be torn on the hour.
-- The page always shows its weekday and date: they are part of the design.
-- Digits use Fraunces (lining figures): Zilla Slab's default figures are
-- old-style, which looks uneven as one big number. Zilla is used for the
-- weekday header.

local function paint_tearoff(bb, ctx)
    local D, t = ctx.D, ctx.t
    local sx, sy, s = scale(ctx)
    local BLACK, WHITE, LIGHT = D.BLACK, D.WHITE, D.grey(0.33)
    local X0, Y0, X1, Y1 = floor(80 * sx), floor(200 * sy), floor(1156 * sx), floor(1568 * sy)
    local bd = max(4, floor(10 * s))
    local cx = floor((X0 + X1) / 2)
    -- binding rings first: the page hides their lower half
    local ro, ri = 63 * s, 45 * s
    for _, x in ipairs({ 350, 886 }) do D.ring(bb, floor(x * sx), Y0, ro, ri, LIGHT) end
    -- page: black outline, black header band
    D.rect(bb, X0, Y0, X1 - X0, Y1 - Y0, BLACK)
    D.rect(bb, X0 + bd, Y0 + bd, X1 - X0 - 2 * bd, Y1 - Y0 - 2 * bd, WHITE)
    D.rect(bb, X0, Y0, X1 - X0, floor(270 * sy), BLACK)
    -- punched holes, with the bottom of each ring showing through
    local hy, hr = floor(250 * sy), 20 * s
    for _, x in ipairs({ 350, 886 }) do
        local rx = floor(x * sx)
        disc(D, bb, rx, hy, hr, WHITE)
        for dy = -floor(hr), floor(hr) do
            local y = hy + dy
            if y >= Y0 + ri and y <= Y0 + ro then
                local hw = sqrt(max(0, hr * hr - dy * dy))
                D.rect(bb, rx - hw, y, 2 * hw + 1, 1, LIGHT)
            end
        end
    end
    -- header: weekday, then the date
    local fw = face(ctx, ZILLA, SERIF_B, 96 * s)
    spaced(D, bb, fw, os.date("%A", ctx.now):upper(), cx, floor(376 * sy), "center", WHITE, floor(8 * s))
    local fd = face(ctx, INTER_M, SANS, 44 * s)
    local date = tostring(t.day) .. " " .. os.date("%B", ctx.now):upper() .. " " .. tostring(t.year)
    spaced(D, bb, fd, date, cx, floor(440 * sy), "center", LIGHT, floor(6 * s))
    -- perforation
    local pr = max(4, 7 * s)
    local px = X0 + floor(30 * sx)
    while px < X1 - 10 * sx do
        disc(D, bb, px, floor(506 * sy), pr, LIGHT)
        px = px + floor(40 * sx)
    end
    -- the hour, big
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    local mh = digits(ctx, "tear_h", FRAUNCES, SERIF_B, 2, false, 760 * sx, 500 * sy, ctx.font)
    local hb = D.baseline_for(mh, 885 * sy)
    D.draw_cells(bb, mh, hh, cx, hb, BLACK)
    if ctx.twelve then
        local fa = face(ctx, INTER_M, SANS, 56 * s)
        local right = cx + D.cells_width(mh, hh) / 2
        D.text(bb, fa, ampm(t), right + 26 * s, hb - mh.top + 28 * s, "left", D.grey(0.6))
    end
    D.rect(bb, floor(200 * sx), floor(1240 * sy), floor(836 * sx), max(4, floor(10 * s)), BLACK)
    -- minutes: fixed left anchor, tabular cells
    local mm_m = digits(ctx, "tear_m", FRAUNCES, SERIF_B, 2, false, 240 * sx, 134 * sy, ctx.font)
    local mb = floor(1450 * sy)
    local mw = cells_left(D, bb, mm_m, mm, floor(200 * sx), mb, BLACK)
    local fl = face(ctx, INTER_M, SANS, 52 * s)
    spaced(D, bb, fl, "MINUTES PAST", floor(200 * sx) + mw + floor(34 * s), mb, "left", BLACK, floor(4 * s))
    -- the curl: 80 px at :00 to 222 px at :59. Staircase triangles (6 px
    -- steps) under a thick diagonal that hides the steps.
    local sz = floor((80 + t.min * 2.4) * s)
    local st = max(4, floor(6 * s))
    for k = 0, sz, st do
        D.rect(bb, X1 - k - st, Y1 - sz + k, k + st + bd + 6, st, WHITE)       -- corner cut away
        if sz - k > 0 then D.rect(bb, X1 - sz, Y1 - sz + k, sz - k, st, LIGHT) end -- back of the page
    end
    local lw = max(4, floor(10 * s))
    capsule(D, bb, X1 - sz, Y1 - sz, X1 - sz, Y1, lw, BLACK)
    capsule(D, bb, X1 - sz, Y1 - sz, X1, Y1 - sz, lw, BLACK)
    capsule(D, bb, X1 - sz, Y1, X1, Y1 - sz, max(4, floor(14 * s)), BLACK)
end

-- ---------------------------------------------------------------- F4 Horizon
-- Sunrise and sunset are a generic approximation that only varies with the
-- month: a +-45 min swing around 06:00 / 18:00, latest sunrise near the
-- December solstice. It is NOT location-aware (no latitude, no timezone
-- correction); it only keeps short winter days shorter than summer ones.

local function sun_times(month)
    local phase = (month - 0.5) / 12                  -- mid-month, as a fraction of the year
    local rise = 6 + 0.75 * cos(2 * pi * (phase - 0.97))
    return rise, 24 - rise
end

-- Moon phase 0..1 (0 new, 0.5 full) from a known new moon (2000-01-06 18:14
-- UTC) and the mean synodic month.
local SYNODIC = 29.530588853
local function moon_phase(now)
    local days = (now - 947182440) / 86400
    local p = (days / SYNODIC) % 1
    if p < 0 then p = p + 1 end
    return p
end

-- Moon: an unlit grey disc, then the lit part row by row with an elliptical
-- terminator (lit side right while waxing, left while waning).
local function draw_moon(D, bb, x, y, r, p)
    disc(D, bb, x, y, r, D.grey(0.67))
    local k = cos(2 * pi * p)
    if r * (1 - k) < 10 then return end               -- too thin to show: dark moon
    local r2 = r * r
    for dy = -floor(r), floor(r) do
        local hw = sqrt(max(0, r2 - dy * dy))
        local a, b
        if p < 0.5 then a, b = x + hw * k, x + hw else a, b = x - hw, x - hw * k end
        if b > a then D.rect(bb, a, y + dy, b - a + 1, 1, D.WHITE) end
    end
end

-- Real times when the clock knows the location (ctx.loc), else the curve above.
local function sun_for(ctx)
    local loc = ctx.loc
    if loc then
        local r, s = ctx.logic.sun_times(ctx.now, loc.lat, loc.lon)
        if r then return r, s end
    end
    return sun_times(ctx.t.month)
end

local function paint_horizon(bb, ctx)
    local D, t, W, H = ctx.D, ctx.t, ctx.W, ctx.H
    local sx, sy, s = scale(ctx)
    local BLACK, WHITE = D.BLACK, D.WHITE
    local GREY = D.grey(0.53)
    local rise, set = sun_for(ctx)
    local tt = t.hour + t.min / 60
    local night = tt < rise or tt >= set
    local el                                           -- 0..12 along the arc
    if night then
        el = 12 * ((tt - set) % 24) / (24 - (set - rise))
    else
        el = 12 * (tt - rise) / (set - rise)
    end
    el = max(0, min(12, el))
    local HY, cx, R0 = floor(1100 * sy), floor(W / 2), 470 * s
    local sky, fg = night and BLACK or WHITE, night and WHITE or BLACK
    D.rect(bb, 0, 0, W, HY, sky)

    -- the disc and the minute label positions
    local a = pi * (1 - el / 12)
    local bx, by = cx + R0 * cos(a), HY - R0 * sin(a)
    local fm = face(ctx, INTER_B, SANS_B, 68 * s, ctx.font)
    local mm_txt = string.format("%02d", t.min)
    local lw = D.text_size(fm, mm_txt)
    local off = 205 * s
    local lx, ly = cx + (R0 + off) * cos(a), HY - (R0 + off) * sin(a)
    local margin = 30 * s
    if lx - lw / 2 < margin or lx + lw / 2 > W - margin or ly < 60 * sy or ly > HY - 60 * sy then
        lx, ly = bx - off * cos(a), min(by + off * sin(a), HY - 56 * sy)   -- inside the arc
    end

    -- birds by day, stars by night: new seeded places every hour
    local seed = (t.year * 400 + t.yday) * 24 + t.hour
    if night then
        local n = 0
        for i = 1, 40 do
            if n >= 12 then break end
            local x = 60 * sx + hash01(seed * 131 + i * 7) * (W - 120 * sx)
            local y = 60 * sy + hash01(seed * 173 + i * 11 + 3) * (HY - 200 * sy)
            local far_moon = (x - bx) ^ 2 + (y - by) ^ 2 > (110 * s) ^ 2
            local far_label = math.abs(x - lx) > lw / 2 + 24 * s or math.abs(y - ly) > 60 * s
            local off_arc = math.abs(sqrt((x - cx) ^ 2 + (y - HY) ^ 2) - R0) > 36 * s
            if far_moon and far_label and off_arc then
                n = n + 1
                if n <= 2 then                          -- two sparkles
                    local l = (12 + 6 * hash01(seed + i)) * s
                    capsule(D, bb, x - l, y, x + l, y, 5 * s, WHITE)
                    capsule(D, bb, x, y - l, x, y + l, 5 * s, WHITE)
                else
                    disc(D, bb, x, y, max(4, (4 + 5 * hash01(seed * 7 + i)) * s), WHITE)
                end
            end
        end
    else
        for b = 0, 1 do
            local x = (760 - 520 * b + hash01(seed * 59 + b * 9) * 300) * sx
            local y = (140 + hash01(seed * 61 + b * 5 + 1) * 220) * sy
            local k = (0.75 + 0.25 * hash01(seed * 67 + b)) * s
            capsule(D, bb, x - 58 * k, y - 24 * k, x, y + 10 * k, 12 * s, BLACK)
            capsule(D, bb, x, y + 10 * k, x + 58 * k, y - 24 * k, 12 * s, BLACK)
        end
    end

    -- 13-dot arc: the dots already passed are filled
    for k = 0, 12 do
        local ak = pi * (1 - k / 12)
        disc(D, bb, cx + R0 * cos(ak), HY - R0 * sin(ak), (k == 6 and 15 or 10) * s, k <= el and fg or GREY)
    end

    -- sun or moon
    if night then
        draw_moon(D, bb, bx, by, 62 * s, moon_phase(ctx.now))
    else
        disc(D, bb, bx, by, 64 * s, BLACK)
        for j = 0, 7 do
            local b = j * pi / 4
            capsule(D, bb, bx + 92 * s * cos(b), by + 92 * s * sin(b),
                bx + 130 * s * cos(b), by + 130 * s * sin(b), 12 * s, BLACK)
        end
    end

    -- ground, horizon, the lone tree (in front of a setting sun)
    D.rect(bb, 0, HY, W, H - HY, GREY)
    D.rect(bb, 0, HY - floor(7 * sy), W, max(4, floor(14 * sy)), BLACK)
    D.rect(bb, floor(1142 * sx), HY - floor(56 * sy), max(4, floor(16 * s)), floor(56 * sy), GREY)
    disc(D, bb, 1150 * sx, HY - 92 * sy, 46 * s, GREY)

    D.text(bb, fm, mm_txt, lx, ly, "center", fg)

    -- the full time small in the ground
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    local m = digits(ctx, "hz", INTER_M, SANS, 4, true, 0.5 * W, 88 * sy, ctx.font)
    local base = floor(1560 * sy)
    local tw = cells_left(D, bb, m, hh .. ":" .. mm, floor(90 * sx), base, WHITE)
    if ctx.twelve then
        local f = face(ctx, INTER_M, SANS, 46 * s)
        D.text_baseline(bb, f, ampm(t), floor(90 * sx) + tw + 18 * s, base, "left", WHITE)
    end
    if ctx.show_date then
        local f = face(ctx, INTER_M, SANS, 46 * s)
        spaced(D, bb, f, upper_date(ctx), floor(1146 * sx), base - floor(4 * sy), "right", WHITE, floor(3 * s))
    end
end

-- ---------------------------------------------------------------- F5 Tally Wall
-- Every finished hour adds a scratched bar; every fifth is a grey strike. Each
-- bar's small lean is fixed by its hour. Minutes are 60 dots in rows of ten.

local function paint_tally(bb, ctx)
    local D, t = ctx.D, ctx.t
    local sx, sy, s = scale(ctx)
    local BLACK, GREY = D.BLACK, D.grey(0.47)
    local bw, sw = 16 * s, 14 * s
    for i = 0, t.hour - 1 do
        local g, j = floor(i / 5), i % 5
        local gx = (175 + (g % 3) * 350) * sx
        local gy = (150 + floor(g / 3) * 340) * sy
        if j < 4 then
            local x = gx + j * 62 * sx
            local function d(k) return floor((hash01(i * 7 + k + 1000) - 0.5) * 22 * s + 0.5) end
            capsule(D, bb, x + d(1), gy + d(2), x + d(3), gy + 260 * sy + d(4), bw, BLACK)
        else
            capsule(D, bb, gx - 30 * sx, gy + 212 * sy, gx + 216 * sx, gy + 48 * sy, sw, GREY)
        end
    end
    local P = 96 * s
    local x0 = ctx.W / 2 - (9 * P + 30 * s) / 2
    for i = 0, 59 do
        local r, c = floor(i / 10), i % 10
        local x = x0 + c * P + (c >= 5 and 30 * s or 0)
        local y = (900 * sy) + r * P
        if i < t.min then
            disc(D, bb, x, y, 30 * s, BLACK)
        elseif i == t.min then
            D.ring(bb, x, y, 30 * s, 24 * s, BLACK)
        else
            disc(D, bb, x, y, max(4, 9 * s), GREY)
        end
    end
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    local txt = hh .. ":" .. mm .. (ctx.twelve and (" " .. ampm(t)) or "")
    local base = floor(1562 * sy)
    local f = face(ctx, INTER_M, SANS, 64 * s, ctx.font)
    D.text_baseline(bb, f, txt, x0, base, "left", BLACK)
    if ctx.show_date then
        local fd = face(ctx, INTER_M, SANS, 44 * s)
        spaced(D, bb, fd, upper_date(ctx), ctx.W - x0, base - floor(4 * sy), "right", GREY, floor(3 * s))
    end
end

return {
    { id = "f1_daygrid", name = "Day Grid", file = INTER_M, fallback = SANS, paint = paint_daygrid },
    { id = "f2_flip", name = "Flip Deck", file = BEBAS, fallback = SANS_B, paint = paint_flip },
    { id = "f3_tearoff", name = "Tear-off", file = ZILLA, fallback = SERIF_B, paint = paint_tearoff },
    { id = "f4_horizon", name = "Horizon", file = INTER_M, fallback = SANS, paint = paint_horizon },
    { id = "f5_tally", name = "Tally Wall", file = INTER_M, fallback = SANS, paint = paint_tally },
}
