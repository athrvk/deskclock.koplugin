--[[
Desk clock faces, family "Type": faces where the words and the type are the
clock (mockup E-type.html).

  e1_grid        Letter grid: a 12x12 field of pale letters; the sentence lights up
  e2_fuzzy       Fuzzy time: the time to the nearest five minutes, in prose
  e3_poster      Poster: the minute fills the screen; the hour sits in a disc
  e4_gazette     Desk Gazette: a front page whose headline is the time
  e5_typewriter  Typewriter: one log line per minute, a new page every 10 min

Each face is { id, name, file, fallback, paint(bb, ctx) }; see FACE-BRIEF /
deskclock_screen.lua. Pure Lua: no io, no os, no globals, no randomness.
Fonts not bundled yet (Instrument Serif, Anton, UnifrakturMaguntia, Courier
Prime) are listed first and fall back to bundled / KOReader fonts.
]]

local floor, max, min = math.floor, math.max, math.min

-- ================================================================ words

local ONES = { [0] = "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
    "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
    "eighteen", "nineteen" }
local TENS = { [2] = "twenty", [3] = "thirty", [4] = "forty", [5] = "fifty" }

-- 0..59 in words: 45 -> "forty-five".
local function num_words(n)
    if n < 20 then return ONES[n] end
    local t, o = floor(n / 10), n % 10
    return TENS[t] .. (o > 0 and ("-" .. ONES[o]) or "")
end

local function h12(h)
    h = h % 12
    return h == 0 and 12 or h
end

-- The hour as a spoken word. 12-hour: 15 -> "three". h24: 15 -> "fifteen", 0 -> "zero".
local function hour_word(h, h24)
    if not h24 then return ONES[h12(h)] end
    return num_words(h % 24)
end

-- The hour inside a phrase ("ten past ..."); the 24-hour clock says "midnight" for 0.
local function phrase_hour(h, h24)
    if h24 and h % 24 == 0 then return "midnight" end
    return hour_word(h, h24)
end

-- Part of the day, from the 24-hour hour.
local function part_of_day(h)
    if h >= 5 and h < 12 then return "morning" end
    if h >= 12 and h < 17 then return "afternoon" end
    if h >= 17 and h < 21 then return "evening" end
    return "night"
end

-- "twenty-five past" -> "Twenty-Five Past"; "o'clock" -> "O'Clock".
local function title_case(s)
    return (s:gsub("%f[%a]%a", string.upper))
end

local DAYS = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }
local MONTHS = { "January", "February", "March", "April", "May", "June", "July", "August",
    "September", "October", "November", "December" }

local function day_name(t) return DAYS[t.wday] or "" end
local function month_name(t) return MONTHS[t.month] or "" end

local function roman(n)
    n = max(1, floor(n))
    local out = {}
    for _, p in ipairs({ { 1000, "M" }, { 900, "CM" }, { 500, "D" }, { 400, "CD" }, { 100, "C" }, { 90, "XC" },
        { 50, "L" }, { 40, "XL" }, { 10, "X" }, { 9, "IX" }, { 5, "V" }, { 4, "IV" }, { 1, "I" } }) do
        while n >= p[1] do out[#out + 1] = p[2]; n = n - p[1] end
    end
    return table.concat(out)
end

-- Hour digits honouring the 12/24 h option: "9" / "21" (pad24: "09").
local function hour_digits(h, twelve)
    if twelve then return tostring(h12(h)) end
    return string.format("%02d", h)
end

-- E2: the time rounded to five minutes, as prose.
-- Returns hedge ("nearly" / "a little after" / nil), line2, line3, exact.
--   10:08 -> "a little after", "ten past", "ten"
--   11:58 -> "nearly", "twelve", "o'clock"
-- h24 (24-hour clock): "five past / fifteen"; on the hour "fifteen / hundred".
local function fuzzy_phrase(h, m, h24)
    local r = floor(m / 5 + 0.5) * 5
    local d = m - r
    local hr = h
    if r > 30 or r == 60 then hr = h + 1 end
    if r == 60 then r = 0 end
    local H = phrase_hour(hr, h24)
    local hedge = (d < 0 and "nearly") or (d > 0 and "a little after") or nil
    if r == 0 then
        if h24 then return hedge, hour_word(hr, true), "hundred", d == 0 end
        return hedge, H, "o\226\128\153clock", d == 0
    end
    local k = r > 30 and (60 - r) or r
    local mw = (k == 15 and "quarter") or (k == 30 and "half") or num_words(k)
    return hedge, mw .. (r > 30 and " to" or " past"), H, d == 0
end

-- E4: the headline, to the minute. "Eight Minutes Past Ten", "Quarter to Ten".
-- h24: "Seven Minutes Past Fifteen", "Fifteen Hundred", "Quarter to Midnight".
local function headline(h, m, h24)
    if m == 0 and h == 0 then return "Midnight" end
    if m == 0 and h == 12 then return "Noon" end
    local H, N = title_case(phrase_hour(h, h24)), title_case(phrase_hour(h + 1, h24))
    if m == 0 then return H .. (h24 and " Hundred" or " O\226\128\153Clock") end
    if m == 15 then return "Quarter Past " .. H end
    if m == 30 then return "Half Past " .. H end
    if m == 45 then return "Quarter to " .. N end
    local function mins(n) return title_case(num_words(n)) .. (n == 1 and " Minute" or " Minutes") end
    if m < 30 then return mins(m) .. " Past " .. H end
    return mins(60 - m) .. " to " .. N
end

-- E5: spoken time. 10:08 -> "ten oh-eight"; 10:00 -> "ten o'clock".
-- h24: 15:08 -> "fifteen oh-eight"; 15:00 -> "fifteen hundred".
local function typed_words(h, m, h24)
    local hw = hour_word(h, h24)
    if m == 0 then return hw .. (h24 and " hundred" or " o'clock") end
    if m < 10 then return hw .. " oh-" .. ONES[m] end
    return hw .. " " .. num_words(m)
end

-- ================================================================ helpers

-- UTF-8 characters of s.
local function chars(s)
    local t = {}
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do t[#t + 1] = ch end
    return t
end

-- Width of one character in a face, cached in store.cw[face][ch].
local function char_w(ctx, face, ch)
    local cw = ctx.store.cw
    if not cw then cw = {}; ctx.store.cw = cw end
    local f = cw[face]
    if not f then f = {}; cw[face] = f end
    local w = f[ch]
    if not w then w = ctx.D.text_size(face, ch); f[ch] = w end
    return w
end

-- Letter-spaced text (no kerning anyway): width, and a drawer.
local function tracked_width(ctx, face, s, track)
    local cs = chars(s)
    local w = 0
    for i = 1, #cs do w = w + char_w(ctx, face, cs[i]) end
    return w + track * max(0, #cs - 1)
end

local function tracked(bb, ctx, face, s, x, cy, align, track, color)
    local D = ctx.D
    local tw = tracked_width(ctx, face, s, track)
    if align == "center" then x = x - tw / 2 elseif align == "right" then x = x - tw end
    for _, ch in ipairs(chars(s)) do
        if ch ~= " " then D.text(bb, face, ch, floor(x + 0.5), cy, "left", color) end
        x = x + char_w(ctx, face, ch) + track
    end
    return tw
end

-- Filled disc as few rectangles as possible: rows with the same span merge
-- (same shape as D.disc, about a third of the rectangles for a big disc).
local function disc(D, bb, cx, cy, r, c)
    local r2 = r * r
    local run_y, run_x0, run_x1
    for dy = -floor(r), floor(r) + 1 do
        local x0, x1
        if dy <= floor(r) then
            local hw = math.sqrt(max(0, r2 - dy * dy))
            x0, x1 = floor(cx - hw), floor(cx - hw) + floor(2 * hw + 1)
        end
        if run_y and (x0 ~= run_x0 or x1 ~= run_x1) then
            D.rect(bb, run_x0, floor(cy) + run_y, run_x1 - run_x0, dy - run_y, c)
            run_y = nil
        end
        if x0 and not run_y then run_y, run_x0, run_x1 = dy, x0, x1 end
    end
end

-- Cached face: store["f:" .. key] = D.face(...).
local function face(ctx, key, file, fallback, px, override)
    local k = "f:" .. key
    local f = ctx.store[k]
    if not f then
        f = ctx.D.face(file, fallback, max(8, floor(px)), override)
        ctx.store[k] = f
    end
    return f
end

-- Largest face (line height <= px) in which `samples` (tracked) fit width w.
local function fit_face(ctx, key, file, fallback, px, samples, w, track_em, override)
    local k = "ff:" .. key
    local hit = ctx.store[k]
    if hit then return hit[1], hit[2] end
    local f
    local D = ctx.D
    local function widest_at(size)
        local g = D.face(file, fallback, size, override)
        local wd = 0
        for _, s in ipairs(samples) do
            wd = max(wd, tracked_width(ctx, g, s, (track_em or 0) * size * 0.8))
        end
        return g, wd
    end
    -- Measure at a small probe size, scale once, then shrink only if needed,
    -- so at most one or two big sizes ever reach the glyph cache.
    local probe = min(floor(px), 60)
    local _, wd = widest_at(probe)
    px = max(10, min(floor(px), floor(probe * w / max(1, wd) * 0.99)))
    for _ = 1, 6 do
        local widest
        f, widest = widest_at(px)
        if widest <= w or px <= 10 then break end
        px = max(10, floor(px * max(0.5, min(0.97, w / widest))))
    end
    local track = (track_em or 0) * px * 0.8
    ctx.store[k] = { f, track }
    return f, track
end

local SANS = { "Inter-Medium.ttf" }
local SANS_FB = "NotoSans-Regular.ttf"
local SANS_BOLD = { "Inter-Black.ttf" }
local SANS_BOLD_FB = "NotoSans-Bold.ttf"
local SERIF_ITALIC = { "InstrumentSerif-Italic.ttf" }   -- no italic is bundled:
local SERIF_ITALIC_FB = "NotoSerif-Italic.ttf"          -- KOReader's own italic

-- ================================================================ E1 letter grid

-- Original 12x12 grid (from the mockup). Reading order: minutes (rows 0-2),
-- PAST (row 3), hours (rows 3-7), O'CLOCK and the part of the day (rows 8-11).
local GRID = {
    "ITSKAQUARTER",
    "TWENTYXFIVEM",
    "HALFETENRTOZ",
    "PASTGONETWOS",
    "THREEMFOURQX",
    "FIVESIXSEVEN",
    "EIGHTNINETEN",
    "ELEVENTWELVE",
    "OCLOCKYINVAT",
    "THEJMORNINGS",
    "AFTERNOONQWE",
    "EVENINGNIGHT",
}
local GN = 12
local HOUR_ROWS = { 3, 7 }       -- hour words must come from these rows
local PART_ROWS = { 8, 11 }      -- IN / AT / THE / part words from these

-- First occurrence of `word` in reading order at flat index >= from (0-based),
-- within rows lo..hi. Returns the flat index of its first letter, or nil.
local function grid_find(word, from, lo, hi)
    local n = #word
    for r = lo, hi do
        local row = GRID[r + 1]
        for c = 0, GN - n do
            local at = r * GN + c
            if at >= from and row:sub(c + 1, c + n) == word then return at end
        end
    end
    return nil
end

local MIN_WORDS = { [5] = { "FIVE" }, [10] = { "TEN" }, [15] = { "A", "QUARTER" }, [20] = { "TWENTY" },
    [25] = { "TWENTY", "FIVE" }, [30] = { "HALF" } }

-- Words of the sentence, each { word, zone }: zone "min", "hour" or "part".
local function grid_words(h, m)
    local m5 = m - m % 5
    local w = { { "ITS", "min" } }
    local function add(list, zone) for _, x in ipairs(list) do w[#w + 1] = { x, zone } end end
    if m5 == 0 then
        add({ ONES[h12(h)]:upper() }, "hour")
        add({ "OCLOCK" }, "part")
    elseif m5 <= 30 then
        add(MIN_WORDS[m5], "min"); add({ "PAST" }, "min")
        add({ ONES[h12(h)]:upper() }, "hour")
    else
        add(MIN_WORDS[60 - m5], "min"); add({ "TO" }, "min")
        add({ ONES[h12(h + 1)]:upper() }, "hour")
    end
    local p = part_of_day(h)
    if p == "night" then add({ "AT", "NIGHT" }, "part")
    else add({ "IN", "THE", p:upper() }, "part") end
    return w
end

-- Lit cells for a time: set of flat indices. Errors if the sentence can't be
-- spelled in reading order inside its zone, or if two words share a cell.
local lit_cache = {}
local function grid_lit(h, m)
    local key = h * 100 + (m - m % 5)
    local lit = lit_cache[key]
    if lit then return lit end
    lit = {}
    local from = 0
    for _, wz in ipairs(grid_words(h, m)) do
        local word, zone = wz[1], wz[2]
        local lo, hi = 0, GN - 1
        if zone == "hour" then lo, hi = HOUR_ROWS[1], HOUR_ROWS[2]
        elseif zone == "part" then lo, hi = PART_ROWS[1], PART_ROWS[2] end
        local at = grid_find(word, from, lo, hi)
        if not at then
            error(("letter grid: can't spell %q after cell %d at %02d:%02d"):format(word, from, h, m))
        end
        for i = 0, #word - 1 do
            if lit[at + i] then error(("letter grid: %q overlaps at %02d:%02d"):format(word, h, m)) end
            lit[at + i] = true
        end
        from = at + #word
    end
    lit_cache[key] = lit
    return lit
end

-- Self-check: every minute of the day must be spellable.
do
    for r = 1, GN do assert(#GRID[r] == GN, "letter grid: row " .. r .. " is not 12 letters") end
    for h = 0, 23 do for m = 0, 59 do grid_lit(h, m) end end
end

local function paint_grid(bb, ctx)
    local D, W, H, t, st = ctx.D, ctx.W, ctx.H, ctx.t, ctx.store
    local sx, sy = W / 1236, H / 1648
    local cell_w, cell_h = 84 * sx, 100 * sy
    local x0 = (W - GN * cell_w) / 2
    local y0 = 150 * sy
    if not st.e1_on then
        -- Letters drawn as owned glyphs, one per cell (cheap; freed by the screen).
        local cap = min(cell_h * 0.47, cell_w * 0.6)
        st.e1_on = D.fit_digits(D.font_name(SANS_BOLD, SANS_BOLD_FB, ctx.font), SANS_BOLD_FB, 1, false, cell_w * 4, cap)
        st.e1_off = D.fit_digits(D.font_name(SANS, SANS_FB, ctx.font), SANS_FB, 1, false, cell_w * 4, cap)
    end
    local on_m, off_m = st.e1_on, st.e1_off
    local lit = grid_lit(t.hour, t.min)
    local pale = D.grey(0.27)
    for r = 0, GN - 1 do
        local row = GRID[r + 1]
        local cy = y0 + (r + 0.5) * cell_h
        local b_on, b_off = D.baseline_for(on_m, cy), D.baseline_for(off_m, cy)
        for c = 0, GN - 1 do
            local cx = x0 + (c + 0.5) * cell_w
            local ch = row:sub(c + 1, c + 1)
            if lit[r * GN + c] then
                D.draw_cells(bb, on_m, ch, cx, b_on, D.BLACK)
            else
                D.draw_cells(bb, off_m, ch, cx, b_off, pale)
            end
        end
    end
    -- Four squares count the minutes past the five-minute mark.
    local sq, step = max(8, floor(40 * sx)), 80 * sx
    local sqx = W / 2 - (3 * step + sq) / 2
    local sqy = floor(1420 * sy)
    local extra = t.min % 5
    for i = 0, 3 do
        D.rect(bb, sqx + i * step, sqy, sq, sq, i < extra and D.BLACK or D.grey(0.2))
    end
    if ctx.show_date then
        local f, tr = fit_face(ctx, "e1_date", SANS, SANS_FB, 40 * sy, { "WEDNESDAY 30 SEPTEMBER" }, W * 0.7, 0.2)
        local s = (day_name(t) .. "  " .. t.day .. " " .. month_name(t)):upper()
        tracked(bb, ctx, f, s, W / 2, 1540 * sy, "center", tr, D.grey(0.6))
    end
end

-- ================================================================ E2 fuzzy

local E2_SERIF = { "InstrumentSerif-Regular.ttf", "Fraunces-SemiBold.ttf" }
local E2_SERIF_FB = "NotoSerif-Regular.ttf"

-- Every line 2 and line 3 fuzzy_phrase() can give, per clock mode (to size once).
local E2_LINES = {}
for _, h24 in ipairs({ false, true }) do
    local l2s, l3s, s2, s3 = {}, {}, {}, {}
    for h = 0, 23 do for m = 0, 59 do
        local _, l2, l3 = fuzzy_phrase(h, m, h24)
        if not s2[l2] then s2[l2] = true; l2s[#l2s + 1] = l2 end
        if not s3[l3] then s3[l3] = true; l3s[#l3s + 1] = l3 end
    end end
    E2_LINES[h24] = { l2s, l3s }
end

local function paint_fuzzy(bb, ctx)
    local D, W, H, t = ctx.D, ctx.W, ctx.H, ctx.t
    local sx, sy = W / 1236, H / 1648
    local left = 96 * sx
    local wide = W - 2 * left
    local h24 = not ctx.twelve
    local hedge, l2, l3, exact = fuzzy_phrase(t.hour, t.min, h24)

    local f_label, tr_label = fit_face(ctx, "e2_label", SANS, SANS_FB, 54 * sy, { "IT IS, MORE OR LESS," }, wide, 0.16)
    local f_hedge = fit_face(ctx, "e2_hedge", SERIF_ITALIC, SERIF_ITALIC_FB, 150 * sy, { "a little after" }, wide)
    local lines = E2_LINES[h24]
    local f_l2 = fit_face(ctx, "e2_l2", E2_SERIF, E2_SERIF_FB, 210 * sy, lines[1], wide, 0, ctx.font)
    -- The giant hour line: one fixed size for all the strings it can show.
    local f_l3 = fit_face(ctx, "e2_l3", SERIF_ITALIC, SERIF_ITALIC_FB, 500 * sy, lines[2], wide, 0, ctx.font)

    tracked(bb, ctx, f_label, exact and "IT IS EXACTLY" or "IT IS, MORE OR LESS,", left, 216 * sy,
        "left", tr_label, D.grey(0.67))
    if hedge then D.text(bb, f_hedge, hedge, left, 400 * sy, "left", D.grey(0.47)) end
    D.text(bb, f_l2, l2, left, 590 * sy, "left", D.BLACK)
    D.text(bb, f_l3, l3, left - 6 * sx, 880 * sy, "left", D.BLACK)

    -- Foot: rule, then date . . . . . exact time.
    D.rect(bb, left, floor(1330 * sy), wide, max(4, floor(8 * sy)), D.BLACK)
    local hh = hour_digits(t.hour, ctx.twelve)
    local exact_t = hh .. ":" .. string.format("%02d", t.min) .. (ctx.twelve and (t.hour < 12 and " AM" or " PM") or "")
    local f_time = face(ctx, "e2_time", E2_SERIF, E2_SERIF_FB, 110 * sy, ctx.font)
    local f_date = face(ctx, "e2_date", SANS, SANS_FB, 54 * sy)
    local base = floor(1470 * sy)
    local tw = D.text_baseline(bb, f_time, exact_t, W - left, base, "right", D.BLACK)
    local lx = left
    if ctx.show_date then
        local dw = D.text_baseline(bb, f_date, day_name(t) .. ", " .. t.day .. " " .. month_name(t), left, base, "left", D.BLACK)
        lx = left + dw + 30 * sx
    end
    local rx = W - left - tw - 30 * sx
    local r = max(4, floor(5 * sx + 0.5))
    local gap = 72 * sx
    local n = floor((rx - lx) / gap)
    if n >= 1 then
        local step = (rx - lx) / n
        local dy = base - floor(14 * sy)
        for i = 0, n - 1 do D.disc(bb, lx + (i + 0.5) * step, dy, r, D.BLACK) end
    end
end

-- ================================================================ E3 poster

local E3_FONT = { "Anton-Regular.ttf", "Inter-Black.ttf" }
local E3_FB = "NotoSans-Bold.ttf"

local function paint_poster(bb, ctx)
    local D, W, H, t, st = ctx.D, ctx.W, ctx.H, ctx.t, ctx.store
    local sx, sy = W / 1236, H / 1648
    local left = 96 * sx
    local r = 150 * sx
    local dcx, dcy = left + r, 96 * sy + r
    if not st.e3_min then
        local name = D.font_name(E3_FONT, E3_FB, ctx.font)
        st.e3_min = D.fit_digits(name, E3_FB, 2, false, W - 2 * 48 * sx, (1490 - 450) * sy)
        st.e3_disc = D.fit_digits(name, E3_FB, 2, false, r * 1.3, r * 0.95)
    end
    -- Hour: white digits in a black disc.
    disc(D, bb, dcx, dcy, r, D.BLACK)
    local hd = st.e3_disc
    D.draw_cells(bb, hd, hour_digits(t.hour, ctx.twelve), dcx, D.baseline_for(hd, dcy), D.WHITE)

    -- "MINUTES PAST / NINE" beside it.
    local tx = 440 * sx
    local h24 = not ctx.twelve
    local hours = {}
    for i = 0, 23 do hours[#hours + 1] = phrase_hour(i, h24):upper() end
    hours[#hours + 1] = "MINUTES PAST"
    local f_lab, track = fit_face(ctx, "e3_lab", E3_FONT, E3_FB, 86 * sy, hours, W - left - tx, 0.08)
    tracked(bb, ctx, f_lab, t.min == 1 and "MINUTE PAST" or "MINUTES PAST", tx, 178 * sy, "left", track, D.BLACK)
    tracked(bb, ctx, f_lab, phrase_hour(t.hour, h24):upper(), tx, 274 * sy, "left", track, D.grey(0.47))
    local foot = ctx.show_date and (day_name(t):sub(1, 3) .. " " .. t.day .. " " .. month_name(t):sub(1, 3)):upper() or nil
    if ctx.twelve then
        local ap = t.hour < 12 and "AM" or "PM"
        foot = foot and (foot .. " \194\183 " .. ap) or ap
    end
    if foot then
        local f_d, tr_d = fit_face(ctx, "e3_date", SANS, SANS_FB, 42 * sy, { "WED 30 SEP \194\183 PM" }, W - left - tx, 0.12)
        tracked(bb, ctx, f_d, foot, tx + 2 * sx, 362 * sy, "left", tr_d, D.grey(0.6))
    end

    -- The minute, as big as it gets; a leading zero in pale grey keeps its width.
    local m = st.e3_min
    local mm = string.format("%02d", t.min)
    local cx, cy = W / 2, 975 * sy
    local base = D.baseline_for(m, cy)
    local half = (m.cell + m.gap) / 2
    local d1 = mm:sub(1, 1)
    D.draw_cells(bb, m, d1, cx - half, base, d1 == "0" and D.grey(0.2) or D.BLACK)
    D.draw_cells(bb, m, mm:sub(2, 2), cx + half, base, D.BLACK)

    -- Hour bar: fills black through the hour.
    local by, bh = floor(1556 * sy), max(4, floor(16 * sy))
    local bw = W - 2 * left
    D.rect(bb, left, by, bw, bh, D.grey(0.2))
    if t.min > 0 then D.rect(bb, left, by, max(4, floor(bw * t.min / 60)), bh, D.BLACK) end
end

-- ================================================================ E4 gazette

local E4_HEAD = { "Fraunces-SemiBold.ttf" }
local E4_HEAD_FB = "NotoSerif-Bold.ttf"
local E4_MAST = { "UnifrakturMaguntia-Book.ttf", "Fraunces-SemiBold.ttf" }

local EDITION = { morning = "MORNING EDITION", afternoon = "AFTERNOON EDITION",
    evening = "EVENING EDITION", night = "LATE EDITION" }
local PART_START = { morning = 5, afternoon = 12, evening = 17, night = 21 }
-- One dry standfirst per hour, grouped by part of the day (fixed, no randomness).
local DECKS = {
    morning = {
        "Birds file early reports.",             -- 05
        "Kettle consulted; day under way.",       -- 06
        "Morning advances; tea cooling.",         -- 07
        "Desk opens for business.",               -- 08
        "Inbox swells; coffee holds steady.",     -- 09
        "Biscuits placed under review.",          -- 10
        "Lunch sighted on the horizon.",          -- 11
    },
    afternoon = {
        "Sun at its peak; appetite follows.",     -- 12
        "Lunch concluded; nap motion tabled.",    -- 13
        "Afternoon presses on.",                  -- 14
        "Tea break enters the record.",           -- 15
        "Shadows lengthen; the list does not.",   -- 16
    },
    evening = {
        "Day's work winds down, mostly.",         -- 17
        "Evening settles on the desk.",           -- 18
        "Supper served; pages turn.",             -- 19
        "Lamps low; one more chapter urged.",     -- 20
    },
    night = {
        "Night falls; lamps outvote the sky.",    -- 21
        "Late hour noted; bed lobbies hard.",     -- 22
        "Day nears close; sources say sleep.",    -- 23
        "Midnight passes without comment.",       -- 00
        "Small hours; owls hold the floor.",      -- 01
        "Nothing to report, at length.",          -- 02
        "Quiet deepens; even the fridge hums low.", -- 03
        "Dawn rumoured; no confirmation yet.",    -- 04
    },
}

local function deck_for(h)
    local p = part_of_day(h)
    local list = DECKS[p]
    return list[((h - PART_START[p]) % 24) % #list + 1]
end

-- Split words into lines that fit width w; fewest lines, then most balanced.
local function balance(ctx, f, words, w, max_lines)
    local n = #words
    local best, best_n, best_wide
    for mask = 0, 2 ^ (n - 1) - 1 do
        local lines, cur = {}, words[1]
        local bits = mask
        for i = 2, n do
            if bits % 2 == 1 then lines[#lines + 1] = cur; cur = words[i] else cur = cur .. " " .. words[i] end
            bits = floor(bits / 2)
        end
        lines[#lines + 1] = cur
        if #lines <= max_lines and (not best_n or #lines <= best_n) then
            local wide, ok = 0, true
            for _, l in ipairs(lines) do
                local lw = ctx.D.text_size(f, l)
                if lw > w then ok = false; break end
                wide = max(wide, lw)
            end
            if ok and (not best_n or #lines < best_n or wide < best_wide) then
                best, best_n, best_wide = lines, #lines, wide
            end
        end
    end
    return best
end

-- Greedy wrap (standfirst).
local function wrap(ctx, f, text, w)
    local lines, cur = {}, nil
    for word in text:gmatch("%S+") do
        local try = cur and (cur .. " " .. word) or word
        if cur and ctx.D.text_size(f, try) > w then lines[#lines + 1] = cur; cur = word else cur = try end
    end
    if cur then lines[#lines + 1] = cur end
    return lines
end

local HEAD_LADDER = { 230, 200, 176, 156, 138, 122, 108 }

local function paint_gazette(bb, ctx)
    local D, W, H, t, st = ctx.D, ctx.W, ctx.H, ctx.t, ctx.store
    local sx, sy = W / 1236, H / 1648
    local left = 96 * sx
    local wide = W - 2 * left
    local p = part_of_day(t.hour)

    -- Top line: volume / issue and edition.
    local f_small, tr = fit_face(ctx, "e4_small", SANS, SANS_FB, 44 * sy,
        { "VOL. XLVIII \194\183 No. 366   AFTERNOON EDITION" }, wide, 0.1)
    local f_small_b = fit_face(ctx, "e4_small_b", SANS_BOLD, SANS_BOLD_FB, 44 * sy,
        { "VOL. XLVIII \194\183 No. 366   AFTERNOON EDITION" }, wide, 0.1)
    tracked(bb, ctx, f_small, "VOL. " .. roman(t.year - 1984) .. " \194\183 No. " .. t.yday, left, 92 * sy, "left", tr, D.BLACK)
    tracked(bb, ctx, f_small_b, EDITION[p], W - left, 92 * sy, "right", tr, D.BLACK)

    -- Masthead and double rule.
    local f_mast = fit_face(ctx, "e4_mast", E4_MAST, E4_HEAD_FB, 190 * sy, { "The Desk Gazette" }, wide * 0.96)
    D.text(bb, f_mast, "The Desk Gazette", W / 2, 212 * sy, "center", D.BLACK)
    D.rect(bb, left, floor(312 * sy), wide, max(4, floor(12 * sy)), D.BLACK)
    D.rect(bb, left, floor(334 * sy), wide, max(4, floor(4 * sy)), D.BLACK)

    -- Dateline (always: the date is part of a front page).
    local f_dl, tr_dl = fit_face(ctx, "e4_dl", SANS, SANS_FB, 42 * sy,
        { "WEDNESDAY, SEPTEMBER 30, 2026 \194\183 PRICE: ONE MINUTE" }, wide, 0.1)
    local dl = (day_name(t) .. ", " .. month_name(t) .. " " .. t.day .. ", " .. t.year):upper()
        .. " \194\183 PRICE: ONE MINUTE"
    tracked(bb, ctx, f_dl, dl, W / 2, 377 * sy, "center", tr_dl, D.BLACK)
    D.rect(bb, left, floor(418 * sy), wide, max(4, floor(4 * sy)), D.BLACK)

    -- Kicker.
    local f_kick, tr_k = fit_face(ctx, "e4_kick", SANS_BOLD, SANS_BOLD_FB, 46 * sy, { "THE HOUR" }, wide, 0.2)
    tracked(bb, ctx, f_kick, "THE HOUR", left, 492 * sy, "left", tr_k, D.grey(0.53))

    -- Headline (largest ladder size that fits, balanced lines) + standfirst.
    local hl = headline(t.hour, t.min, not ctx.twelve)
    local stand = hour_digits(t.hour, ctx.twelve) .. ":" .. string.format("%02d", t.min)
        .. (ctx.twelve and (t.hour < 12 and " a.m." or " p.m.") or "") .. " \226\128\148 " .. deck_for(t.hour)
    local f_sf = fit_face(ctx, "e4_sf", SERIF_ITALIC, SERIF_ITALIC_FB, 70 * sy, { "x" }, wide)
    local _, sf_h = D.text_size(f_sf, "x")
    local sf_lines = wrap(ctx, f_sf, stand, wide)
    local top, bottom = 540 * sy, 1128 * sy
    local sf_gap = 30 * sy
    -- Height of headline + standfirst, computed exactly as they are placed.
    local nsf = #sf_lines
    local function block_h(n, lh, pitch)
        return (n - 1) * pitch + lh * 0.9 + sf_gap + (nsf - 1) * sf_h * 0.95 + sf_h
    end
    st.e4_hl = st.e4_hl or {}
    local key = hl .. "|" .. nsf
    local lay = st.e4_hl[key]
    if not lay then
        local words = {}
        for wd in hl:gmatch("%S+") do words[#words + 1] = wd end
        for i, px in ipairs(HEAD_LADDER) do
            local f = face(ctx, "e4_h" .. i, E4_HEAD, E4_HEAD_FB, px * sy, ctx.font)
            local lines = balance(ctx, f, words, wide, 3)
            local _, lh = D.text_size(f, "x")
            local pitch = lh * 0.86
            if lines and block_h(#lines, lh, pitch) <= bottom - top then
                lay = { f = f, lines = lines, pitch = pitch, lh = lh }
                break
            end
        end
        if not lay then   -- not expected with this ladder; smallest size, plain wrap
            local f = face(ctx, "e4_h" .. #HEAD_LADDER, E4_HEAD, E4_HEAD_FB, HEAD_LADDER[#HEAD_LADDER] * sy, ctx.font)
            local _, lh = D.text_size(f, "x")
            lay = { f = f, lines = wrap(ctx, f, hl, wide), pitch = lh * 0.86, lh = lh }
        end
        st.e4_hl[key] = lay
    end
    local y = top
    for i, l in ipairs(lay.lines) do
        D.text(bb, lay.f, l, left, y + lay.lh / 2 + (i - 1) * lay.pitch, "left", D.BLACK)
    end
    y = y + (#lay.lines - 1) * lay.pitch + lay.lh * 0.9 + sf_gap
    for i, l in ipairs(sf_lines) do
        D.text(bb, f_sf, l, left, y + sf_h / 2 + (i - 1) * sf_h * 0.95, "left", D.BLACK)
    end
    st.e4_bottom = y + (nsf - 1) * sf_h * 0.95 + sf_h   -- (checked by the preview tests)

    -- Body copy as grey bars, two columns.
    D.rect(bb, left, floor(1150 * sy), wide, max(4, floor(4 * sy)), D.BLACK)
    local mid = W / 2 - 2 * sx
    D.rect(bb, floor(mid), floor(1190 * sy), max(4, floor(4 * sx)), floor(380 * sy), D.BLACK)
    local col_w = mid - 20 * sx - left
    local bar_h = max(4, floor(16 * sy))
    for ci = 0, 1 do
        local x = ci == 0 and left or (mid + 24 * sx)
        for i = 0, 8 do
            local short = (i + ci * 2) % 4 == 3
            local bw = short and (col_w * (220 + ((i * 97 + ci * 53) % 200)) / 500) or col_w
            D.rect(bb, x, floor((1196 + i * 42) * sy), bw, bar_h, D.grey(0.27))
        end
    end
end

-- ================================================================ E5 typewriter

local E5_REG = { "CourierPrime-Regular.ttf" }
local E5_BOLD = { "CourierPrime-Bold.ttf" }
local E5_FB = "DroidSansMono.ttf"

local function paint_typewriter(bb, ctx)
    local D, W, H, t, st = ctx.D, ctx.W, ctx.H, ctx.t, ctx.store
    local sx, sy = W / 1236, H / 1648
    local left = 96 * sx
    local wide = W - 2 * left
    if not st.e5 then
        -- Size so the longest line + a gap + the cursor fits the page width:
        -- "11:37 eleven thirty-seven" (27 cells), 24-hour "23:37 twenty-three
        -- thirty-seven" (33 cells).
        local cells = ctx.twelve and 27 or 33
        local px = floor(80 * sy)
        local f, cw
        for _ = 1, 8 do
            f = D.face(E5_REG, E5_FB, px, ctx.font)
            cw = D.text_size(f, "M")
            if cells * cw <= wide then break end
            px = max(10, floor(px * min(0.97, wide / (cells * cw))))
        end
        local fb = D.face(E5_BOLD, E5_FB, px, ctx.font)
        local _, lh = D.text_size(f, "M")
        local bold_name = D.font_name(E5_BOLD, E5_FB, ctx.font)
        st.e5 = { f = f, fb = fb, cw = cw, lh = lh, fake_bold = (bold_name == E5_FB) or ctx.font ~= nil }
        st.e5.head = D.face(E5_BOLD, E5_FB, floor(50 * sy), ctx.font)
        st.e5.headr = D.face(E5_REG, E5_FB, floor(50 * sy), ctx.font)
        st.e5.folio = D.face(E5_REG, E5_FB, floor(46 * sy), ctx.font)
    end
    local L = st.e5
    local emb = max(1, floor(2 * sx + 0.5))   -- fake-bold offset when no bold font

    local function bold_text(f, s, x, y, align, color)
        D.text(bb, f, s, x, y, align, color)
        if L.fake_bold then D.text(bb, f, s, x + emb, y, align, color) end
    end

    -- Header.
    bold_text(L.head, ctx.twelve and ("DESK LOG \194\183 " .. (t.hour < 12 and "AM" or "PM")) or "DESK LOG",
        left, 112 * sy, "left", D.BLACK)
    if ctx.show_date then
        local ds = day_name(t):sub(1, 3) .. " " .. t.day .. " " .. month_name(t):sub(1, 3) .. " " .. t.year
        D.text(bb, L.headr, ds, W - left, 112 * sy, "right", D.BLACK)
    end
    D.rect(bb, left, floor(162 * sy), wide, max(4, floor(6 * sy)), D.BLACK)

    -- This page's lines: minutes floor(min/10)*10 .. min.
    local m0 = t.min - t.min % 10
    local grey = D.grey(0.47)
    for k = m0, t.min do
        local cy = (236 + (k - m0) * 112 + 36) * sy
        local ts
        if ctx.twelve then ts = string.format("%2d:%02d", h12(t.hour), k)
        else ts = string.format("%02d:%02d", t.hour, k) end
        local words = typed_words(t.hour, k, not ctx.twelve)
        if k == t.min then
            bold_text(L.fb, ts, left, cy, "left", D.BLACK)
            D.text(bb, L.f, words, left + 6 * L.cw, cy, "left", D.BLACK)
            -- Solid block cursor, one cell after the text.
            local cx = left + (6 + #words + 1) * L.cw
            local ch = L.lh * 0.78
            D.rect(bb, cx, floor(cy - ch * 0.55), max(4, floor(L.cw)), floor(ch), D.BLACK)
        else
            D.text(bb, L.f, ts .. " " .. words, left, cy, "left", grey)
        end
    end

    -- Folio.
    local page = floor((t.hour * 60 + t.min) / 10) + 1
    D.text(bb, L.folio, "-- page " .. page .. " of 144 --", W / 2, 1540 * sy, "center", grey)
end

-- ================================================================ faces

local faces = {
    { id = "e1_grid", name = "Letter grid",
        file = { "Inter-Black.ttf" }, fallback = "NotoSans-Bold.ttf", paint = paint_grid },
    { id = "e2_fuzzy", name = "Fuzzy time",
        file = E2_SERIF, fallback = E2_SERIF_FB, paint = paint_fuzzy },
    { id = "e3_poster", name = "Poster",
        file = E3_FONT, fallback = E3_FB, paint = paint_poster },
    { id = "e4_gazette", name = "Desk Gazette",
        file = E4_HEAD, fallback = E4_HEAD_FB, paint = paint_gazette },
    { id = "e5_typewriter", name = "Typewriter",
        file = E5_REG, fallback = E5_FB, paint = paint_typewriter },
}

-- Pure phrase functions, for tests (string key: ipairs() skips it).
faces._test = {
    fuzzy_phrase = fuzzy_phrase, headline = headline, typed_words = typed_words,
    grid_words = grid_words, grid_lit = grid_lit, part_of_day = part_of_day, deck_for = deck_for,
    roman = roman, GRID = GRID,
}

return faces
