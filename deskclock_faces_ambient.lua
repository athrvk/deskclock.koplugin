--[[
Desk clock faces, family F: "Ambient". Time read through shapes and patterns.

  f1_daygrid  Day Grid   144 ten-minute cells; the current one fills as it passes
  f4_horizon  Horizon    the sun crosses the sky by day, the moon by night
  f5_tally    Tally Wall a scratched bar per finished hour, 60 minute dots
  f6_chalk    Chalkboard hatched chalk numerals, the month up the side
  f7_field    Field Watch stacked digits, the weather and your reading

Shapes are authored in device pixels (1236 x 1648) and scaled by W and H.
Text that must be read from across a desk (the date, AM/PM, the footer time)
is sized from S, the short side of the area the face draws in, so turning
the Kindle or drawing in a small TRMNL box never shrinks it below the
design's floor (date and AM/PM: cap 4.7 % of S, 5 mm on a Kindle).
Everything that varies (birds, stars, the lean of tally bars) comes from a
small arithmetic hash (the tally leans from the hour; Horizon's birds and
stars from a random seed drawn once a minute), so a face never shimmers
between repaints of the same minute.
]]

local Battery = require("deskclock_battery")
local floor, max, min, sqrt = math.floor, math.max, math.min, math.sqrt
local cos, sin, pi = math.cos, math.sin, math.pi
-- LuaJIT starts every run with the same random sequence: mix in the clock.
math.randomseed(os.time() + floor((os.clock() * 1e6) % 1e6))

-- ---------------------------------------------------------------- helpers

-- Font lists: the first one present in fonts/ wins, then the KOReader fallback.
local INTER_M = { "Inter-Medium.ttf" }
local INTER_B = { "Inter-Black.ttf" }
local COURIER = { "CourierPrime-Bold.ttf" }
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

-- Text with extra letter spacing `ls` (px), on a baseline. With no bb it
-- only measures. Returns the width.
local function spaced(D, bb, f, text, x, baseline, align, color, ls)
    local chars, widths, total = {}, {}, 0
    for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        local w = D.text_size(f, ch)
        chars[#chars + 1], widths[#widths + 1] = ch, w
        total = total + w
    end
    total = total + ls * max(0, #chars - 1)
    if not bb then return total end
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

-- S: the short side of the area the face draws in.
local function short(ctx) return min(ctx.W, ctx.H) end

-- Family LABEL style (date and AM/PM): Inter Medium, upper case, tracked,
-- black (white on a dark ground), never grey. Its line is 7.8 % of S and an
-- Inter cap is 0.6 of the line, so the cap is ~4.7 % of S: 58 px (5 mm) on a
-- Kindle, readable at a glance from across a desk, in either orientation.
local LABEL = 0.078
local function label_px(ctx) return LABEL * short(ctx) end

local function label_face(ctx)
    return face(ctx, INTER_M, SANS, label_px(ctx))
end

-- Draws (or, with no bb, measures) a LABEL. Returns its width.
local function label(ctx, bb, text, x, baseline, align, color)
    return spaced(ctx.D, bb, label_face(ctx), text, x, baseline, align, color, floor(0.004 * short(ctx)))
end

-- Cap height of the LABEL face (Inter caps are 0.727 em; the em is line/1.21).
local function label_cap(ctx)
    return floor(0.6 * label_px(ctx))
end

-- AM/PM as a "superscript" LABEL: its cap top sits on the digits' ink top.
local function ampm_sup(ctx, bb, t, x, digit_top, color)
    return label(ctx, bb, ampm(t), x, digit_top + label_cap(ctx), "left", color)
end

-- Width of hh:mm in tabular cells with a tight colon (the colon cell from
-- fit_digits leaves the colon floating), and the colon cell.
local function clock_width(D, m, hh, mm)
    local cc = floor(0.36 * m.cell)
    local g = D.own_glyph(m, ":")
    if g then cc = max(cc, g.bb:getWidth() + 2 * m.gap) end   -- heavy override colons
    return D.cells_width(m, hh) + 2 * m.gap + cc + D.cells_width(m, mm), cc
end

-- hh:mm drawn with its left edge at x. Fixed layout per hour-digit count, so
-- nothing jitters from minute to minute. Returns the total width.
local function clock_line(D, bb, m, hh, mm, x, baseline, color)
    local w, cc = clock_width(D, m, hh, mm)
    local wh = cells_left(D, bb, m, hh, x, baseline, color)
    D.draw_cells(bb, m, ":", x + wh + m.gap + cc / 2, baseline, color)
    cells_left(D, bb, m, mm, x + wh + 2 * m.gap + cc, baseline, color)
    return w
end

-- ---------------------------------------------------------------- footer readout
-- Day Grid, Tally Wall and Horizon end in the same readout: the time, AM/PM
-- as a superscript right after the minutes, and the date. When all of it fits
-- on one line the date sits on the right edge, on the time's baseline. When
-- it does not (a portrait Kindle: a 5 mm date is ~540 px wide), the date gets
-- its own line under the time, on the same left edge.
--
-- The choice is made from the widest time ("12:45 PM", "22:45") and the date
-- (or a wide reference date, if wider), never from the current minute, so the
-- date never jumps between lines when the hour gains a digit.
--
-- The battery stands on the right edge: on the date's own line under the time,
-- above a date that shares the time's line, or in the place of no date.

local ROW_GAP = 0.04                -- time baseline to date cap top, of S
local SIDE = 0.06                   -- least gap between the time and the date on one line

-- A wide date in the clock's own language: Wednesday 30 September.
local WIDE_DATE = os.time{ year = 2026, month = 9, day = 30, hour = 12 }

-- Plan for a readout whose time has a cap of about `cap`, inside x0..x1.
-- Kept in the store; it only changes with the day (the date's width).
local function readout_plan(ctx, key, cap, x0, x1, style)
    local date = ctx.show_date and upper_date(ctx) or nil
    local k = table.concat({ ctx.W, ctx.H, tostring(ctx.twelve), tostring(date), floor(cap), floor(x0), floor(x1), tostring(ctx.show_battery) }, "|")
    local P = ctx.store["ro|" .. key]
    if P and P.k == k then return P end
    local D, S = ctx.D, short(ctx)
    P = { k = k, gap = floor(0.022 * S) }              -- minutes to AM/PM
    local ap = 0
    if ctx.twelve then
        ap = P.gap + max(label(ctx, nil, "AM", 0, 0, "left"), label(ctx, nil, "PM", 0, 0, "left"))
    end
    local avail = x1 - x0
    -- the time may not be wider than the readout: in a narrow box it shrinks
    local m = digits(ctx, key .. "|" .. floor(cap) .. "|" .. floor(avail - ap), INTER_M, SANS, 4, true,
        max(1, avail - ap), cap / 0.98, ctx.font)
    P.m = m
    P.time_w = clock_width(D, m, ctx.twelve and "12" or "22", "45") + ap   -- the widest
    P.date_w = 0
    if date then
        P.date_w = max(label(ctx, nil, date, 0, 0, "left"),
            label(ctx, nil, ctx.logic.short_date_text(WIDE_DATE):upper(), 0, 0, "left"))
    end
    if ctx.show_battery then
        P.battery = Battery.new(D, { face = label_face(ctx), style = style, cap = label_cap(ctx) })
        P.date_w = max(P.date_w, P.battery.maxw)           -- the widest thing on the right
    end
    P.side = floor(SIDE * S)
    P.rows = (P.date_w > 0 and not (P.time_w + P.side + P.date_w <= avail)) and 2 or 1
    P.row_gap = floor(ROW_GAP * S)
    P.height = m.top + (P.rows == 2 and P.row_gap + label_cap(ctx) or 0)
    if P.rows == 1 and date and P.battery then P.height = max(P.height, 2 * label_cap(ctx) + P.row_gap) end
    ctx.store["ro|" .. key] = P
    return P
end

-- Does the one-line readout fit between x0 and x1?
local function readout_fits(P, x0, x1)
    return P.time_w + (P.date_w > 0 and P.side + P.date_w or 0) <= x1 - x0
end

-- Draw the readout: time on the left edge xl; `base` is the baseline of the
-- lowest line (the date's line when there are two).
local function readout_draw(ctx, bb, P, xl, xr, base, color, ground)
    local D, m = ctx.D, P.m
    if P.battery and P.rows == 2 and ctx.show_date then
        -- the date and the battery on one line: wider than a narrow grid, if they must be
        local need = label(ctx, nil, upper_date(ctx), 0, 0, "left") + P.side + P.battery.maxw
        local mx = floor(0.071 * short(ctx))
        xr = max(xr, min(ctx.W - mx, xl + need))
        xl = min(xl, max(mx, xr - need))
    end
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    local tb = P.rows == 2 and base - label_cap(ctx) - P.row_gap or base
    local w = clock_line(D, bb, m, hh, mm, xl, tb, color)
    if ctx.twelve then ampm_sup(ctx, bb, ctx.t, xl + w + P.gap, tb - m.top, color) end
    if ctx.show_date then
        if P.rows == 2 then
            label(ctx, bb, upper_date(ctx), xl, base, "left", color)
        else
            label(ctx, bb, upper_date(ctx), xr, base, "right", color)
        end
    end
    if ctx.battery then
        local y = P.rows == 1 and ctx.show_date and base - label_cap(ctx) - P.row_gap or base
        Battery.draw(bb, P.battery, ctx.battery, xr, y, "right", color, ground)
    end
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

-- ---------------------------------------------------------------- F1 Day Grid
-- One row = 2 hours (12 cells of 10 minutes). A wider gutter every 3 rows
-- splits the day into quarters. Sleep hours (fixed 22:00-06:00) are grey.

local function paint_daygrid(bb, ctx)
    local D, t, W, H = ctx.D, ctx.t, ctx.W, ctx.H
    local BLACK, WHITE, GREY = D.BLACK, D.WHITE, D.grey(0.47)
    local S = short(ctx)
    local top, mx, bottom = floor(0.078 * S), floor(0.071 * S), floor(0.08 * S)
    -- the readout first (time cap 13.5 % of S): the grid gets what is left
    local RO = readout_plan(ctx, "dg", 0.135 * S, mx, W - mx, "squares")
    local foot = RO.height + bottom + floor(0.05 * S)
    -- a cell pitch P: the grid is 11 P + C wide, 11 P + C + 3 gutters tall
    local P = max(4, floor(min((W - 2 * mx) / (11 + 7 / 9), (H - top - foot) / (11 + 7 / 9 + 1))))
    local C, GUT = floor(P * 7 / 9), floor(P / 3)
    local gx = floor((W - (11 * P + C)) / 2)
    local GR = gx + 11 * P + C                         -- grid right edge
    local gy = top + max(0, floor((H - top - foot - (11 * P + C + 3 * GUT)) / 2))
    local s = P / 90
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

    -- the readout: time on the grid's left edge, the date on its right edge
    -- (one shared baseline) or under the time. When one line is wider than
    -- the grid (landscape), it spans the face's margins instead.
    local xl, xr = gx, GR
    if RO.rows == 1 and not readout_fits(RO, gx, GR) then xl, xr = mx, W - mx end
    xl = max(mx, min(xl, W - mx - RO.time_w))          -- a narrow grid: keep "12:45 PM" inside
    readout_draw(ctx, bb, RO, xl, xr, H - bottom, BLACK)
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
    local BLACK, WHITE = D.BLACK, D.WHITE
    local GREY = D.grey(8 / 15)                        -- future arc dots, the tree
    -- dark enough for white text to read at a glance; not black, so the
    -- horizon still shows under a night sky
    local GROUND = D.grey(12 / 15)
    -- the readout (time cap 15 % of S) sits in the ground, its last line on
    -- the same baseline and margin as Day Grid's and Tally Wall's (the date
    -- stays put when you switch faces); the ground keeps its authored third
    -- of the face unless the readout needs more
    local S = short(ctx)
    local mx, bottom = floor(0.071 * S), floor(0.08 * S)
    local RO = readout_plan(ctx, "hz", 0.15 * S, mx, W - mx, "line")
    local HY = min(floor(1100 * H / 1648), H - RO.height - bottom - floor(0.1 * S))
    local sx, sy = W / 1236, HY / 1100                 -- the sky's own scale
    local s = min(sx, sy)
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
    local cx, R0 = floor(W / 2), 470 * s
    local sky, fg = night and BLACK or WHITE, night and WHITE or BLACK
    D.rect(bb, 0, 0, W, HY, sky)

    -- the disc and the minute label positions
    local a = pi * (1 - el / 12)
    local bx, by = cx + R0 * cos(a), HY - R0 * sin(a)
    -- the minute label: 72 px on a Kindle in either orientation (from S)
    local fm = face(ctx, INTER_B, SANS_B, 72 * S / 1236, ctx.font)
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

    -- the full time and the date
    readout_draw(ctx, bb, RO, mx, W - mx, H - bottom, WHITE, GROUND)
end

-- ---------------------------------------------------------------- F5 Tally Wall
-- Every finished hour adds a scratched bar; every fifth is a grey strike. Each
-- bar's small lean is fixed by its hour. Minutes are 60 dots in rows of ten.

local function paint_tally(bb, ctx)
    local D, t, W, H = ctx.D, ctx.t, ctx.W, ctx.H
    local BLACK, GREY = D.BLACK, D.grey(0.47)
    -- the readout first (time cap 13.5 % of S); the bars and dots, authored
    -- in y 0..1340, are fitted into the height above it
    local S = short(ctx)
    local mx, bottom = floor(0.071 * S), floor(0.08 * S)
    local RO = readout_plan(ctx, "tally", 0.135 * S, mx, W - mx, "dots")
    local sx = W / 1236
    local sy = (H - RO.height - bottom - floor(0.05 * S)) / 1340
    local s = min(sx, sy)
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
    local x0 = W / 2 - (9 * P + 30 * s) / 2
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
    -- footer readout, on the ink edges of the dot grid; a line wider than the
    -- grid (landscape) spans the face's margins instead
    local XL = floor(x0 - 30 * s)
    local XR = W - XL
    if RO.rows == 1 and not readout_fits(RO, XL, XR) then XL, XR = mx, W - mx end
    XL = max(mx, min(XL, W - mx - RO.time_w))
    readout_draw(ctx, bb, RO, XL, XR, H - bottom, BLACK)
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
    local key = W .. "x" .. H .. "|" .. tostring(ctx.font) .. tostring(ctx.show_battery)
    local L = st.f6
    if L and L.key == key then return L end
    if st.f6_digits then D.free_glyphs(st.f6_digits) end
    if st.f6_words then D.free_glyphs(st.f6_words) end
    st.f6_words = nil
    if st.f6_battery then D.free_glyphs(st.f6_battery); st.f6_battery = nil end
    local _, _, s = scale(ctx)
    if W > H then s = H / 1236 end
    L = { key = key, s = s, wide = W > H }
    L.mx = floor(66 * s)                          -- month: its left edge ...
    L.mcap = floor(150 * s)                       -- ... its height ...
    L.my0, L.my1 = floor(70 * s), H - floor(70 * s)   -- ... and the run it may fill
    L.month0 = L.my0
    -- the battery: upright above the month (the number under it), else top right
    if ctx.show_battery and not L.wide then L.month0 = L.my0 + floor(190 * s) end
    L.dash = floor(258 * s)
    L.x0, L.x1 = floor(318 * s), W - floor(52 * s)
    L.rule = H - floor(246 * s)
    L.word = H - floor(96 * s)                    -- weekday baseline
    local y0, y1 = floor(76 * s), L.rule - floor(62 * s)
    if ctx.show_battery and L.wide then y0 = floor(168 * s) end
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
            return D.get_face(name, max(8, floor(D.PROBE * k)), fb), k * (pc and pc.t or 70)   -- face, cap
        end
        local month = MONTHS[t.month]
        local track = 14 * s
        words.month = keep(Chalk.text(fit(month, L.my1 - L.month0, L.mcap, INTER_B, SANS_B, track), month,
            { rotate = true, track = track, pressure = 0.80, seed = 3 }))
        local day = DAYS[t.wday] .. " " .. ordinal(t.day)
        -- AM/PM has its own size: at least a 5 % S cap (tier 2 is 4.5 %; the
        -- chalk texture eats ~3 px of the edges), or the weekday's if bigger.
        -- Its room is reserved at that size (the wider of AM and PM, so the
        -- weekday does not change size at noon).
        local T2, gap = 0.05 * min(ctx.W, ctx.H), floor(60 * s)
        local total = L.x1 - L.x0 - 40 * s
        local function room_for(c)                     -- AM/PM at cap c, and its gap
            if not ctx.twelve then return 0 end
            local f2 = fit("AM", 10 * total, max(T2, c), INTER_B, SANS_B, 3 * s)
            return max(D.text_size(f2, "AM"), D.text_size(f2, "PM")) + 3 * s + gap
        end
        local f, cap = fit(day, total - room_for(T2), 84 * s, INTER_B, SANS_B, 3 * s)
        if ctx.twelve and cap > T2 then                -- room for an AM/PM as big as the weekday
            f, cap = fit(day, total - room_for(cap), 84 * s, INTER_B, SANS_B, 3 * s)
        end
        words.day, words.day_top = Chalk.text(f, day, { track = 3 * s, pressure = 0.82, seed = 5 })
        keep(words.day)
        if ctx.twelve then
            local ap = ampm(t)
            local room = total - gap - (D.text_size(f, day) + 3 * s * (#day - 1))   -- what the weekday left
            local fa = fit(ap, room, max(cap, T2), INTER_B, SANS_B, 3 * s)
            words.ap, words.ap_top = Chalk.text(fa, ap, { track = 3 * s, pressure = 0.82, seed = 6 })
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

    -- the battery, sketched in the same chalk; drawn again when it changes
    local b = ctx.battery
    if not b then return end
    local bkey = b.pct .. tostring(b.charging)
    local B = st.f6_battery
    if not B or B.key ~= bkey then
        if B then D.free_glyphs(B) end
        local cap = (L.wide and 56 or 50) * s
        local face = face(ctx, INTER_B, SANS_B, cap / 0.6)
        local w, h = floor((L.wide and 112 or 124) * s), floor((L.wide and 58 or 62) * s)
        local pad = math.ceil(h * 0.3)
        local icon = Chalk.drawn(w + 3 * pad, h + 2 * pad, WHITE, 0.86, 9, function(to)
            Battery.sketch(D, to, b, pad, pad + h / 2, w, h, max(3, 7 * s), WHITE, D.BLACK)
        end)
        local num, top = Chalk.text(face, b.pct .. "%", { track = 2 * s, pressure = 0.82, seed = 11 })
        B = { key = bkey, icon = icon, num = num, top = top, pad = pad, w = w, h = h, owned = { icon, num }, glyphs = {} }
        st.f6_battery = B
    end
    if L.wide then
        local base, x = floor(76 * s) + B.top, L.x1 - 20 * s - B.num:getWidth()
        put(B.num, x, base - B.top)
        put(B.icon, x - 26 * s - B.w - B.h * 0.2 - B.pad, base - B.top / 2 - B.h / 2 - B.pad)
    else
        local cx = L.mx + L.mcap / 2
        put(B.icon, cx - (B.w + B.h * 0.2) / 2 - B.pad, L.my0 - B.pad)
        put(B.num, cx - B.num:getWidth() / 2, L.my0 + B.h + floor(20 * s))
    end
end

-- ---------------------------------------------------------------- F7 Field Watch
-- A field watch's data screen: hours over minutes (black over grey), the date
-- climbing a rule beside them with the weather below it, and a strip with the
-- book you are reading and the reading streak (and the battery). In landscape the digits take the
-- full height and everything else stacks on the right. The date is part of the
-- design: always shown. Without weather the next sunset or sunrise takes its
-- place; without reading statistics, the week and the day of the year.

-- The next sunrise or sunset as label, "17:52". Without a usable location it
-- is the rough estimate, so it is rounded to 15 minutes and marked "~".
local function next_sun(ctx)
    local tt = ctx.t.hour + ctx.t.min / 60
    local function at(now, month)
        local loc = ctx.loc
        local rise, set
        if loc then rise, set = ctx.logic.sun_times(now, loc.lat, loc.lon) end
        if rise then return rise, set, true end
        rise, set = sun_times(month)
        return floor(rise * 4 + 0.5) / 4, floor(set * 4 + 0.5) / 4, false
    end
    local rise, set, real = at(ctx.now, ctx.t.month)
    local day = tt >= rise and tt < set
    local h = day and set or rise
    if tt >= set then                                  -- tonight: tomorrow's sunrise
        local tm = ctx.now + 86400
        h, set, real = at(tm, os.date("*t", tm).month)
    end
    local m = floor(h * 60 + 0.5) % 1440
    local hh = floor(m / 60)
    if ctx.twelve then hh = (hh + 11) % 12 + 1 end
    return day, day and "SUNSET" or "SUNRISE",
        (real and "" or "~") .. string.format(ctx.twelve and "%d:%02d" or "%02d:%02d", hh, m % 60)
end

-- What each kind of weather (deskclock_weather) is called, by day and by night.
local SKY = { clear = "SUNNY", partly = "CLOUDY", overcast = "OVERCAST", fog = "FOG",
    drizzle = "DRIZZLE", rain = "RAIN", snow = "SNOW", storm = "STORM" }
local SKY_NIGHT = { clear = "CLEAR" }

-- A line-drawn weather symbol that fits in a circle of radius R around (x, y).
local function sky_icon(D, bb, kind, day, x, y, R)
    local BLACK, WHITE = D.BLACK, D.WHITE
    local w = max(3, R * 0.095)                        -- pen width
    local function sun(cx, cy, r)
        for k = 0, 11 do
            local x0, y0 = D.polar(cx, cy, r * 1.42, k * pi / 6)
            local xe, ye = D.polar(cx, cy, r * 1.80, k * pi / 6)
            capsule(D, bb, x0, y0, xe, ye, w, BLACK)
        end
        disc(D, bb, cx, cy, r, BLACK)
        disc(D, bb, cx, cy, r - w, WHITE)
    end
    local function moon(cx, cy, r)
        disc(D, bb, cx, cy, r, BLACK)
        disc(D, bb, cx + r * 0.44, cy - r * 0.29, r * 0.83, WHITE)
    end
    -- a cloud `cw` wide whose flat base is at `cy`: black, then white inside
    local function cloud(cx, cy, cw)
        for pass = 0, 1 do
            local in_, c = pass * w, pass == 0 and BLACK or WHITE
            disc(D, bb, cx - cw * 0.30, cy - cw * 0.20, cw * 0.20 - in_, c)
            disc(D, bb, cx - cw * 0.04, cy - cw * 0.34, cw * 0.27 - in_, c)
            disc(D, bb, cx + cw * 0.28, cy - cw * 0.22, cw * 0.22 - in_, c)
            D.rect(bb, cx - cw * 0.30, cy - cw * 0.30 + in_, cw * 0.58, cw * 0.30 - 2 * in_, c)
        end
    end
    if kind == "clear" then
        if day then sun(x, y, R * 0.55) else moon(x, y, R * 0.78) end
    elseif kind == "partly" then
        if day then sun(x + R * 0.34, y - R * 0.30, R * 0.36) else moon(x + R * 0.40, y - R * 0.40, R * 0.46) end
        cloud(x - R * 0.12, y + R * 0.72, R * 1.55)
    elseif kind == "fog" then
        for i = 0, 3 do
            local dx = (i % 2 == 0 and -1 or 1) * R * 0.14
            capsule(D, bb, x - R * 0.70 + dx, y - R * 0.60 + i * R * 0.40, x + R * 0.70 + dx, y - R * 0.60 + i * R * 0.40, w, BLACK)
        end
    elseif kind == "overcast" then
        cloud(x, y + R * 0.50, R * 1.85)
    else
        cloud(x, y + R * 0.22, R * 1.65)
        local top = y + R * 0.44
        if kind == "storm" then
            capsule(D, bb, x + R * 0.12, top - R * 0.06, x - R * 0.14, top + R * 0.26, w, BLACK)
            capsule(D, bb, x - R * 0.14, top + R * 0.26, x + R * 0.12, top + R * 0.26, w, BLACK)
            capsule(D, bb, x + R * 0.12, top + R * 0.26, x - R * 0.12, top + R * 0.56, w, BLACK)
        else
            for i = -1, 1 do
                local dx = x + i * R * 0.46
                if kind == "snow" then
                    disc(D, bb, dx, top + R * (i == 0 and 0.42 or 0.14), R * 0.105, BLACK)
                elseif kind == "drizzle" then
                    capsule(D, bb, dx + R * 0.04, top + R * 0.06, dx - R * 0.04, top + R * 0.22, w, BLACK)
                else
                    capsule(D, bb, dx + R * 0.10, top, dx - R * 0.10, top + R * 0.48, w, BLACK)
                end
            end
        end
    end
end

local function field_layout(ctx)
    local D, W, H, st = ctx.D, ctx.W, ctx.H, ctx.store
    local key = W .. "x" .. H .. "|" .. tostring(ctx.font)
    local L = st.f7
    if L and L.key == key then return L end
    if st.f7_src then D.free_glyphs(st.f7_src) end
    if st.f7_digits then D.free_glyphs(st.f7_digits) end
    if st.f7_date then D.free_glyphs(st.f7_date) end
    st.f7_date = nil
    local wide = W > H
    local s = min(W, H) / 1236
    L = { key = key, s = s, wide = wide, line = max(3, floor(6 * s)) }
    local M = floor(84 * s)
    L.M = M
    if wide then
        L.vx, L.v0, L.v1 = floor(W * 0.52), M, H - M           -- the rule by the date
        L.dw, L.top, L.bot = L.vx - M - floor(52 * s), M, H - M
        L.px0, L.px1 = L.vx + floor(214 * s), W - M            -- the stacked panels
    else
        L.hy = H - floor(318 * s)                               -- the rule under the digits
        L.vx, L.v0, L.v1 = floor(W * 0.685), M, L.hy - floor(56 * s)
        L.dw, L.top, L.bot = L.vx - M - floor(48 * s), M, L.hy - floor(56 * s)
    end
    local gap = floor(54 * s)
    L.rh = floor((L.bot - L.top - gap) / 2)
    local name = D.font_name(INTER_B, SANS_B, ctx.font)
    local m = D.fit_digits(name, SANS_B, 2, false, L.dw, L.rh)
    L.m, L.tall = m, max(1, min(1.3, L.rh / max(1, m.top + m.bottom)))
    L.step = L.dw - m.cell                             -- second digit flush with the rule's gap
    st.f7_src = m
    st.f7_digits = { glyphs = {}, owned = {} }
    st.f7 = L
    return L
end

local function paint_field(bb, ctx)
    local D, t, st = ctx.D, ctx.t, ctx.store
    local BLACK, GREY = D.BLACK, D.grey(0.47)
    local L = field_layout(ctx)
    local s, m = L.s, L.m

    -- the digits, stretched to fill their row
    local set = st.f7_digits
    local ih = (m.top + m.bottom) * L.tall
    local function row(text, y0, color)
        local base = y0 + (L.rh - ih) / 2 + m.top * L.tall
        for i = 1, 2 do
            local ch = text:sub(i, i)
            local g = D.own_glyph(m, ch)
            if g then
                local b = set.glyphs[ch]
                if not b then
                    b = D.stretch_bb(g.bb, g.bb:getWidth(), g.bb:getHeight() * L.tall)
                    set.glyphs[ch] = b
                    set.owned[#set.owned + 1] = b
                end
                local w, h = b:getWidth(), b:getHeight()
                bb:colorblitFrom(b, floor(L.M + (i - 1) * L.step + (m.cell - w) / 2),
                    floor(base - g.t * L.tall), 0, 0, w, h, color)
            end
        end
    end
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    if #hh == 1 then hh = "0" .. hh end                -- a watch always fills both places
    row(hh, L.top, BLACK)
    row(mm, L.bot - L.rh, GREY)

    -- the rule, and the date (with AM/PM) climbing it: drawn once a day
    D.rect(bb, L.vx, L.v0, L.line, L.v1 - L.v0, BLACK)
    local text = DAYS[t.wday]:sub(1, 3):upper() .. " " .. t.day .. " " .. MONTHS[t.month]:sub(1, 3)
    if ctx.twelve then text = text .. "  " .. ampm(t) end
    local words = st.f7_date
    if not words or words.text ~= text then
        if words then D.free_glyphs(words) end
        -- cap 60 px on a portrait Kindle (tier 2: read at a glance), 72 in landscape
        -- In a tall, narrow box it gives way to the weather below it.
        local px = (L.wide and 120 or 100) * s
        local f = face(ctx, INTER_B, SANS_B, px)
        local run = L.wide and (L.v1 - L.v0) or (L.v1 - floor(428 * s) - L.v0)
        local len = D.text_size(f, text) + 5 * s * (#text - 1)
        if len > run then f = face(ctx, INTER_B, SANS_B, px * run / len) end
        local mask = require("deskclock_chalk").text(f, text, { rotate = true, plain = true, track = 5 * s })
        words = { text = text, bb = mask, owned = { mask }, glyphs = {} }
        st.f7_date = words
    end
    local dw, dh = words.bb:getWidth(), words.bb:getHeight()
    local dx = L.vx + L.line + floor(52 * s)
    bb:colorblitFrom(words.bb, dx, L.wide and floor((L.v0 + L.v1 - dh) / 2) or L.v0, 0, 0, dw, dh, BLACK)

    -- data labels (BOOK, RAIN, ...): cap 38 px, above the 3 % S floor for
    -- text that is decoration rather than the time or date
    local fl = face(ctx, INTER_M, SANS, 64 * s)
    local function value(text, px, x, base, align)
        D.text_baseline(bb, face(ctx, INTER_B, SANS_B, px * s), text, x, base, align, BLACK)
    end
    local function name(text, x, base, align, room)
        local f, ls = fl, floor(3 * s)
        if room then                                   -- "OVERCAST" in the narrow column
            if spaced(D, nil, f, text, 0, 0, align, BLACK, ls) > room then
                ls = 0                                 -- first drop the tracking, then shrink
                local w = spaced(D, nil, f, text, 0, 0, align, BLACK, 0)
                if w > room then f = face(ctx, INTER_M, SANS, 64 * s * room / w) end
            end
        end
        spaced(D, bb, f, text, x, base, align, BLACK, ls)
    end

    -- the sky: the weather now, or else the next sunset or sunrise
    local day, sun_label, sun_time = next_sun(ctx)
    local big, word, icon, px = sun_time, sun_label, "clear", L.wide and 124 or 80
    if ctx.weather then
        local temp, kind = ctx.weather(ctx.now)
        if temp then
            big, icon, px = temp .. "\194\176", kind, L.wide and 176 or 152
            if #tostring(temp) > 2 and not L.wide then px = 120 end   -- "-12", "104"
            word = not day and SKY_NIGHT[kind] or SKY[kind] or ""
        end
    end

    -- the strip: book and streak; calendar facts stand in for gaps
    local read = ctx.reading and ctx.reading(ctx.now) or {}
    local cells, spare = {}, {
        { "WEEK", tostring(tonumber(os.date("%V", ctx.now)) or "-") },
        { "DAY", tostring(t.yday) },
    }
    local function cell(have, label_text, text)
        cells[#cells + 1] = have and { label_text, text } or table.remove(spare, 1)
    end
    cell(read.percent, "BOOK", (read.percent or 0) .. "%")
    cell(read.streak, "STREAK", (read.streak or 0) .. "d")
    if ctx.battery then cells[#cells + 1] = { false, ctx.battery.pct .. "%" } end
    local n = #cells
    local function battery(cx, cy)                     -- its drawing stands where the others have a name
        local p = st.f7_battery
        if not p then
            p = Battery.new(D, { face = fl, style = "line", cap = 54 * s })
            p.t, p.pad = L.line, 0.8                   -- the pen of the rules
            st.f7_battery = p
        end
        Battery.icon(bb, p, ctx.battery, cx or L.px0 + p.w / 2, cy)
    end

    if L.wide then
        local cx, rh = floor((L.px0 + L.px1) / 2), floor((n > 2 and 182 or 236) * s)
        sky_icon(D, bb, icon, day, cx, L.v0 + 124 * s, 124 * s)
        value(big, px, cx, L.v0 + floor(412 * s), "center")
        name(word, cx, L.v0 + floor(490 * s), "center")
        for i, c in ipairs(cells) do
            local y = L.v1 - (n + 1 - i) * rh
            D.rect(bb, L.px0, y, L.px1 - L.px0, L.line, BLACK)
            local base = y + floor(rh / 2 + 40 * s)
            if c[1] then name(c[1], L.px0, base, "left") else battery(nil, base - 40 * s) end
            value(c[2], 124, L.px1, base, "right")
        end
    else
        local x1 = ctx.W - L.M
        local cx = floor((L.vx + L.line + x1) / 2) + floor(8 * s)
        sky_icon(D, bb, icon, day, cx, L.v1 - 84 * s, 84 * s)
        -- the word may reach a little into the right margin, never the rule
        name(word, cx, L.v1 - floor(206 * s), "center", 2 * (cx - L.vx - L.line - floor(16 * s)))
        value(big, px, cx, L.v1 - floor(276 * s), "center")
        D.rect(bb, L.M, L.hy, x1 - L.M, L.line, BLACK)
        local b0, b1 = L.hy + floor(48 * s), ctx.H - L.M
        local cw, base = (x1 - L.M) / n, floor((b0 + b1) / 2 + 72 * s)
        for i, c in ipairs(cells) do
            local x = L.M + (i - 0.5) * cw
            if i > 1 then D.rect(bb, x - cw / 2 - L.line / 2, b0, L.line, b1 - b0, BLACK) end
            if c[1] then name(c[1], x, base - floor(102 * s), "center") else battery(x, base - 121 * s) end
            value(c[2], n > 2 and 108 or 116, x, base, "center")
        end
    end
end

return {
    { id = "f1_daygrid", name = "Day Grid", file = INTER_M, fallback = SANS, paint = paint_daygrid },
    { id = "f4_horizon", name = "Horizon", file = INTER_M, fallback = SANS, paint = paint_horizon, heavy = true },
    { id = "f5_tally", name = "Tally Wall", file = INTER_M, fallback = SANS, paint = paint_tally },
    { id = "f6_chalk", name = "Chalkboard", file = COURIER, fallback = SERIF_B, paint = paint_chalk, dark = true },
    { id = "f7_field", name = "Field Watch", file = INTER_B, fallback = SANS_B, paint = paint_field },
}
