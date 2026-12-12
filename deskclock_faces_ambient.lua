--[[
Desk clock faces, family F: "Ambient". Time read through shapes and patterns.

  f1_daygrid  Day Grid   144 ten-minute cells; the current one fills as it passes
  f2_flip     Flip Deck  two flip cards with a split line and a thinning deck
  f3_tearoff  Tear-off   an hour per page; the corner curls as the minutes pass
  f4_horizon  Horizon    the sun crosses the sky by day, the moon by night
  f5_tally    Tally Wall a scratched bar per finished hour, 60 minute dots
  f6_chalk    Chalkboard hatched chalk numerals, the month up the side

Layout is authored in device pixels (1236 x 1648) and scaled by W and H.
Everything that varies (birds, stars, the lean of tally bars) comes from a
small arithmetic hash (the tally leans from the hour; Horizon's birds and
stars from a random seed drawn once a minute), so a face never shimmers
between repaints of the same minute.
]]

local floor, max, min, sqrt = math.floor, math.max, math.min, math.sqrt
local cos, sin, pi = math.cos, math.sin, math.pi
-- LuaJIT starts every run with the same random sequence: mix in the clock.
math.randomseed(os.time() + floor((os.clock() * 1e6) % 1e6))

-- ---------------------------------------------------------------- helpers

-- Font lists: the first one present in fonts/ wins, then the KOReader fallback.
local INTER_M = { "Inter-Medium.ttf" }
local INTER_B = { "Inter-Black.ttf" }
local BEBAS = { "BebasNeue-Regular.ttf", "Inter-Black.ttf" }
local ZILLA = { "ZillaSlab-Bold.ttf", "Fraunces-SemiBold.ttf" }
local FRAUNCES = { "Fraunces-SemiBold.ttf" }
local COURIER = { "CourierPrime-Bold.ttf", "ZillaSlab-Bold.ttf" }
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

-- Family LABEL style (date and AM/PM): Inter Medium 44 px, upper case,
-- tracked 4 px. Never grey.
local function label_face(ctx)
    local _, _, s = scale(ctx)
    return face(ctx, INTER_M, SANS, 44 * s)
end

local function label(ctx, bb, text, x, baseline, align, color)
    local _, _, s = scale(ctx)
    return spaced(ctx.D, bb, label_face(ctx), text, x, baseline, align, color, floor(4 * s))
end

-- Width of a LABEL without drawing it.
local function label_width(ctx, text)
    local _, _, s = scale(ctx)
    local f, n, total = label_face(ctx), 0, 0
    for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        total = total + ctx.D.text_size(f, ch)
        n = n + 1
    end
    return total + floor(4 * s) * max(0, n - 1)
end

-- Cap height of the LABEL face (Inter caps are 0.727 em; the em is 44/1.21).
local function label_cap(ctx)
    local _, _, s = scale(ctx)
    return floor(0.6 * 44 * s)
end

-- AM/PM as a "superscript" LABEL: its cap top sits on the digits' ink top.
local function ampm_sup(ctx, bb, t, x, digit_top, color)
    return label(ctx, bb, ampm(t), x, digit_top + label_cap(ctx), "left", color)
end

-- hh:mm in tabular cells with a tight colon (the colon cell from fit_digits
-- leaves the colon floating). Fixed layout per hour-digit count, so nothing
-- jitters from minute to minute. Returns the total width.
local function clock_line(D, bb, m, hh, mm, x, baseline, color)
    local wh = cells_left(D, bb, m, hh, x, baseline, color)
    local cc = floor(0.36 * m.cell)
    local g = D.own_glyph(m, ":")
    if g then cc = max(cc, g.bb:getWidth() + 2 * m.gap) end   -- heavy override colons
    D.draw_cells(bb, m, ":", x + wh + m.gap + cc / 2, baseline, color)
    local wm = cells_left(D, bb, m, mm, x + wh + 2 * m.gap + cc, baseline, color)
    return wh + 2 * m.gap + cc + wm
end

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
    local C, P, GUT = floor(70 * s), floor(90 * s), floor(30 * s)
    local gx = floor((ctx.W - (11 * P + C)) / 2)
    local GR = gx + 11 * P + C                         -- grid right edge
    local gy = floor(96 * sy)
    local cur = t.hour * 6 + floor(t.min / 10)
    local b = max(4, floor(9 * s))
    local dot = max(4, 6.5 * s)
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

    -- the readout: time on the grid's left edge, date on its right edge,
    -- one shared baseline
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    local m = digits(ctx, "dg", INTER_M, SANS, 4, true, 600 * sx, 168 * sy, ctx.font)
    local base = floor(1548 * sy)
    local w = clock_line(D, bb, m, hh, mm, gx, base, BLACK)
    if ctx.twelve then ampm_sup(ctx, bb, t, gx + w + 24 * s, base - m.top, BLACK) end
    if ctx.show_date then label(ctx, bb, upper_date(ctx), GR, base, "right", BLACK) end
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
    local w, h, r = floor(980 * sx), floor(540 * sy), floor(44 * s)
    local m = digits(ctx, "flip", BEBAS, SANS_B, 2, false, 0.80 * w, 0.78 * h, ctx.font)
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    -- one column, optically centred (the -10 balances the right-falling shadow);
    -- without a date line the pair drops a little to stay centred
    local x = floor((ctx.W - w) / 2 - 10 * s)
    local dy = ctx.show_date and 0 or floor(48 * sy)
    local hy, my = floor(112 * sy) + dy, floor(816 * sy) + dy
    flip_card(D, bb, ctx, m, x, hy, w, h, r, hh, math.ceil((24 - t.hour) / 6))
    flip_card(D, bb, ctx, m, x, my, w, h, r, mm, math.ceil((60 - t.min) / 20))
    if ctx.twelve then           -- fixed corner spot: never moves with the hour
        label(ctx, bb, ampm(t), x + w - floor(40 * s), hy + floor(40 * s) + label_cap(ctx), "right", D.WHITE)
    end
    if ctx.show_date then
        label(ctx, bb, upper_date(ctx), floor(ctx.W / 2), floor(1552 * sy), "center", D.BLACK)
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
    local X0, Y0, X1, Y1 = floor(84 * sx), floor(200 * sy), floor(1152 * sx), floor(1568 * sy)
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
    local mh = digits(ctx, "tear_h", FRAUNCES, SERIF_B, 2, false, 760 * sx, 540 * sy, ctx.font)
    local hb = D.baseline_for(mh, 873 * sy)            -- centred between perforation and rule
    D.draw_cells(bb, mh, hh, cx, hb, BLACK)
    if ctx.twelve then
        local ax = cx + D.cells_width(mh, hh) / 2 + 24 * s
        ax = min(ax, X1 - bd - 28 * s - label_width(ctx, ampm(t)))
        ampm_sup(ctx, bb, t, ax, hb - mh.top, BLACK)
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
local function draw_moon(D, bb, x, y, r, p, s)
    disc(D, bb, x, y, r, D.grey(11 / 15))
    -- thin light rim, so a near-new moon still reads as a moon on black
    D.ring(bb, x, y, r + 5 * s, r + 1 * s, D.grey(6 / 15))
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
    local GREY = D.grey(8 / 15)                        -- future arc dots, the tree
    local GROUND = D.grey(10 / 15)                     -- dark enough for white text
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
    local fm = face(ctx, INTER_B, SANS_B, 72 * s, ctx.font)
    local mm_txt = string.format("%02d", t.min)
    local lw = D.text_size(fm, mm_txt)
    local off = 205 * s
    local lx, ly = cx + (R0 + off) * cos(a), HY - (R0 + off) * sin(a)
    local margin = 30 * s
    if lx - lw / 2 < margin or lx + lw / 2 > W - margin or ly < 60 * sy or ly > HY - 60 * sy then
        lx, ly = bx - off * cos(a), min(by + off * sin(a), HY - 56 * sy)   -- inside the arc
    end

    -- birds by day, stars by night: truly random places, new every minute
    -- (kept for repaints within the same minute, e.g. when controls show)
    local st, stamp = ctx.store, ((t.year * 400 + t.yday) * 24 + t.hour) * 60 + t.min
    if st.hz_stamp ~= stamp then
        st.hz_stamp, st.hz_seed = stamp, math.random(1, 1000000000)
    end
    local seed = st.hz_seed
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

    -- arc dots (the passed ones filled). The two end points sit on the horizon
    -- line and are left out, and so are dots under the sun's rays or the moon.
    local clear2 = ((night and 96 or 150) * s) ^ 2
    for k = 1, 11 do
        local ak = pi * (1 - k / 12)
        local dx, dyy = cx + R0 * cos(ak), HY - R0 * sin(ak)
        if (dx - bx) ^ 2 + (dyy - by) ^ 2 >= clear2 then
            disc(D, bb, dx, dyy, (k == 6 and 15 or 10) * s, k <= el and fg or GREY)
        end
    end

    -- sun or moon
    if night then
        draw_moon(D, bb, bx, by, 62 * s, moon_phase(ctx.now), s)
    else
        disc(D, bb, bx, by, 64 * s, BLACK)
        for j = 0, 7 do
            local b = j * pi / 4
            capsule(D, bb, bx + 92 * s * cos(b), by + 92 * s * sin(b),
                bx + 130 * s * cos(b), by + 130 * s * sin(b), 12 * s, BLACK)
        end
    end

    -- ground, horizon, the lone tree (in front of a setting sun)
    D.rect(bb, 0, HY, W, H - HY, GROUND)
    D.rect(bb, 0, HY - floor(7 * sy), W, max(4, floor(14 * sy)), BLACK)
    D.rect(bb, floor(1142 * sx), HY - floor(56 * sy), max(4, floor(16 * s)), floor(56 * sy), GREY)
    disc(D, bb, 1150 * sx, HY - 92 * sy, 46 * s, GREY)

    D.text(bb, fm, mm_txt, lx, ly, "center", fg)

    -- the full time, centred in the ground; the date on the same baseline
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    local m = digits(ctx, "hz", INTER_M, SANS, 4, true, 600 * sx, 168 * sy, ctx.font)
    local base = D.baseline_for(m, (HY + H) / 2)
    local left = floor(84 * sx)
    local tw = clock_line(D, bb, m, hh, mm, left, base, WHITE)
    if ctx.twelve then ampm_sup(ctx, bb, t, left + tw + 24 * s, base - m.top, WHITE) end
    if ctx.show_date then label(ctx, bb, upper_date(ctx), W - left, base, "right", WHITE) end
end

-- ---------------------------------------------------------------- F5 Tally Wall
-- Every finished hour adds a scratched bar; every fifth is a grey strike. Each
-- bar's small lean is fixed by its hour. Minutes are 60 dots in rows of ten.

local function paint_tally(bb, ctx)
    local D, t = ctx.D, ctx.t
    local sx, sy, s = scale(ctx)
    local BLACK, GREY = D.BLACK, D.grey(0.47)
    local bw, sw = 16 * s, 14 * s
    local L = 250 * sy                                 -- bar length
    local fr = max(4, 9 * s)                           -- "future" dot, hours and minutes alike
    for i = 0, 23 do
        local g, j = floor(i / 5), i % 5
        local gx = (175 + (g % 3) * 350) * sx
        local gy = (120 + floor(g / 3) * 320) * sy
        if i >= t.hour then
            if j < 4 then disc(D, bb, gx + j * 62 * sx, gy + L / 2, fr, GREY) end   -- hour to come
        elseif j < 4 then
            local x = gx + j * 62 * sx
            local function d(k) return floor((hash01(i * 7 + k + 1000) - 0.5) * 22 * s + 0.5) end
            capsule(D, bb, x + d(1), gy + d(2), x + d(3), gy + L + d(4), bw, BLACK)
        else
            capsule(D, bb, gx - 30 * sx, gy + 0.815 * L, gx + 216 * sx, gy + 0.185 * L, sw, GREY)
        end
    end
    local P = 96 * s
    local x0 = ctx.W / 2 - (9 * P + 30 * s) / 2
    for i = 0, 59 do
        local r, c = floor(i / 10), i % 10
        local x = x0 + c * P + (c >= 5 and 30 * s or 0)
        local y = (820 * sy) + r * P
        if i < t.min then
            disc(D, bb, x, y, 30 * s, BLACK)
        elseif i == t.min then
            D.ring(bb, x, y, 30 * s, 24 * s, BLACK)
        else
            disc(D, bb, x, y, fr, GREY)
        end
    end
    -- footer clock, on the ink edges of the dot grid
    local XL = floor(x0 - 30 * s)
    local XR = ctx.W - XL
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    local m = digits(ctx, "tally", INTER_M, SANS, 4, true, 480 * sx, 96 * sy, ctx.font)
    local base = floor(1548 * sy)
    local w = clock_line(D, bb, m, hh, mm, XL, base, BLACK)
    if ctx.twelve then ampm_sup(ctx, bb, t, XL + w + 24 * s, base - m.top, BLACK) end
    if ctx.show_date then label(ctx, bb, upper_date(ctx), XR, base, "right", BLACK) end
end

-- ---------------------------------------------------------------- F6 Chalkboard
-- White chalk on a black board: the month climbs the left side along a dashed
-- rule, the time is two rows of big hatched numerals (one row in landscape),
-- and the weekday and date sit under a ruled line. The date is part of the
-- design, so it always shows. The lettering is drawn by deskclock_chalk.lua
-- and kept in the store: digits for the layout's life, words until midnight.

-- Fixed names: Chalk.text draws ASCII only, os.date follows the locale.
local DAYS = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }
local MONTHS = { "JANUARY", "FEBRUARY", "MARCH", "APRIL", "MAY", "JUNE", "JULY", "AUGUST",
    "SEPTEMBER", "OCTOBER", "NOVEMBER", "DECEMBER" }

local function ordinal(d)
    local e = d % 10
    if floor(d / 10) == 1 or e < 1 or e > 3 then return d .. "th" end
    return d .. ({ "st", "nd", "rd" })[e]
end

local function chalk_layout(ctx)
    local D, W, H, st = ctx.D, ctx.W, ctx.H, ctx.store
    local key = W .. "x" .. H .. "|" .. tostring(ctx.font)
    local L = st.f6
    if L and L.key == key then return L end
    if st.f6_digits then D.free_glyphs(st.f6_digits) end
    if st.f6_words then D.free_glyphs(st.f6_words) end
    st.f6_words = nil
    local _, _, s = scale(ctx)
    if W > H then s = H / 1236 end
    L = { key = key, s = s, wide = W > H }
    L.mx = floor(66 * s)                          -- month: its left edge ...
    L.mcap = floor(150 * s)                       -- ... its height ...
    L.my0, L.my1 = floor(70 * s), H - floor(70 * s)   -- ... and the run it may fill
    L.dash = floor(258 * s)
    L.x0, L.x1 = floor(318 * s), W - floor(52 * s)
    L.rule = H - floor(246 * s)
    L.word = H - floor(96 * s)                    -- weekday baseline
    local y0, y1 = floor(76 * s), L.rule - floor(62 * s)
    local rows, cols = L.wide and 1 or 2, L.wide and 4 or 2
    local gap = floor(20 * s)
    L.colon = L.wide and floor(120 * s) or 0
    L.cw = (L.x1 - L.x0 - L.colon - (cols - 1) * gap) / cols
    L.gap = gap
    L.rh = (y1 - y0 - (rows - 1) * floor(34 * s)) / rows
    L.ry = { y0 + L.rh / 2, y1 - L.rh / 2 }
    local thin = L.wide and 0.8 or 1
    L.o = { fat = 8 * s * thin, depth = 36 * s * thin, line = 7 * s, gap = 5 * s, pitch = 13 * s }
    local spare = 2 * L.o.fat + L.o.depth
    local name = D.font_name(COURIER, SERIF_B, ctx.font)
    local m = D.fit_digits(name, SERIF_B, 1, false, L.cw - spare, L.rh - spare)
    L.o.tall = max(1, min(L.wide and 1.6 or 1.45, (L.rh - spare) / max(1, m.top + m.bottom)))
    L.m = m
    L.dy = -(m.top - m.bottom) / 2                -- ink box centre above the baseline
    st.f6_src = m                                 -- top level: freed with the store
    st.f6_digits = { glyphs = {}, owned = {} }
    st.f6 = L
    return L
end

local function paint_chalk(bb, ctx)
    local Chalk = require("deskclock_chalk")
    local D, t, st = ctx.D, ctx.t, ctx.store
    local WHITE = D.WHITE
    local L = chalk_layout(ctx)
    local s = L.s
    D.rect(bb, 0, 0, ctx.W, ctx.H, D.BLACK)
    local function put(m, x, y)
        bb:colorblitFrom(m, floor(x), floor(y), 0, 0, m:getWidth(), m:getHeight(), WHITE)
    end

    -- one numeral centred on (cx, cy); the 3-D edge hangs to the lower right
    local set = st.f6_digits
    local function numeral(ch, cx, cy)
        local e = set.glyphs[ch]
        if not e then
            local g = D.own_glyph(L.m, ch)
            if not g then return end
            L.o.seed = ch:byte() - 47
            local mask, ox, oy = Chalk.block(g.bb, L.o)
            e = { bb = mask, dx = g.bb:getWidth() / 2 + ox + L.o.depth / 2,
                dy = oy + L.o.depth / 2 + (g.t + L.dy) * L.o.tall }
            set.glyphs[ch] = e
            set.owned[#set.owned + 1] = mask
        end
        put(e.bb, cx - e.dx, cy - e.dy)
    end
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    local function pair(text, x0, cy)
        local x = x0 + L.cw / 2
        if #text == 1 then x = x + (L.wide and 1 or 0.5) * (L.cw + L.gap) end
        for i = 1, #text do
            numeral(text:sub(i, i), x, cy)
            x = x + L.cw + L.gap
        end
    end
    if L.wide then
        local cy = (L.ry[1] + L.ry[2]) / 2
        -- a one-digit hour leaves an empty cell: centre what is there
        local dx = #hh == 1 and -(L.cw + L.gap) / 2 or 0
        pair(hh, L.x0 + dx, cy)
        local xm = L.x1 - 2 * L.cw - L.gap + dx
        numeral(":", (L.x0 + dx + 2 * L.cw + L.gap + xm) / 2, cy)
        pair(mm, xm, cy)
    else
        pair(hh, L.x0, L.ry[1])
        pair(mm, L.x0, L.ry[2])
    end

    -- month, weekday, AM/PM and the rules: drawn once a day
    local wkey = os.date("%Y%m%d", ctx.now) .. (ctx.twelve and ampm(t) or "")
    local words = st.f6_words
    if not words or words.key ~= wkey then
        if words then D.free_glyphs(words) end
        words = { key = wkey, owned = {}, glyphs = {} }
        st.f6_words = words
        local function keep(m) words.owned[#words.owned + 1] = m; return m end
        local function fit(text, w, cap, file, fb, track)
            local name = D.font_name(file, fb)
            local probe = D.get_face(name, D.PROBE, fb)
            local pc = D.own_glyph({ face = probe, glyphs = {}, owned = words.owned }, "H")
            local k = min(w / (D.text_size(probe, text) + track / cap * (#text - 1) * (pc and pc.t or 70)),
                cap / max(1, pc and pc.t or 70))
            return D.get_face(name, max(8, floor(D.PROBE * k)), fb)
        end
        local month = MONTHS[t.month]
        local track = 14 * s
        words.month = keep(Chalk.text(fit(month, L.my1 - L.my0, L.mcap, INTER_B, SANS_B, track), month,
            { rotate = true, track = track, pressure = 0.80, seed = 3 }))
        local day = DAYS[t.wday] .. " " .. ordinal(t.day)
        local dw = L.x1 - L.x0 - 40 * s - (ctx.twelve and floor(250 * s) or 0)
        local f = fit(day, dw, 84 * s, INTER_B, SANS_B, 3 * s)
        words.day, words.day_top = Chalk.text(f, day, { track = 3 * s, pressure = 0.82, seed = 5 })
        keep(words.day)
        if ctx.twelve then
            words.ap, words.ap_top = Chalk.text(f, ampm(t), { track = 3 * s, pressure = 0.82, seed = 6 })
            keep(words.ap)
        end
        words.rule = keep(Chalk.stroke(L.x1 - L.x0 - 40 * s, 8 * s, nil, 7))
        local on, off = floor(44 * s), floor(20 * s)       -- whole dashes only
        local run = floor((L.my1 - L.my0 + off) / (on + off)) * (on + off) - off
        words.dash = keep(Chalk.stroke(8 * s, run, { on, off }, 8))
    end
    put(words.month, L.mx + (L.mcap - words.month:getWidth()) / 2, L.my1 - words.month:getHeight())
    put(words.dash, L.dash, (L.my0 + L.my1 - words.dash:getHeight()) / 2)
    put(words.rule, L.x0 + 20 * s, L.rule)
    if words.ap then
        put(words.day, L.x0 + 20 * s, L.word - words.day_top)
        put(words.ap, L.x1 - 20 * s - words.ap:getWidth(), L.word - words.ap_top)
    else
        put(words.day, (L.x0 + L.x1 - words.day:getWidth()) / 2, L.word - words.day_top)
    end
end

return {
    { id = "f1_daygrid", name = "Day Grid", file = INTER_M, fallback = SANS, paint = paint_daygrid },
    { id = "f2_flip", name = "Flip Deck", file = BEBAS, fallback = SANS_B, paint = paint_flip },
    { id = "f3_tearoff", name = "Tear-off", file = ZILLA, fallback = SERIF_B, paint = paint_tearoff },
    { id = "f4_horizon", name = "Horizon", file = INTER_M, fallback = SANS, paint = paint_horizon },
    { id = "f5_tally", name = "Tally Wall", file = INTER_M, fallback = SANS, paint = paint_tally },
    { id = "f6_chalk", name = "Chalkboard", file = COURIER, fallback = SERIF_B, paint = paint_chalk },
}
