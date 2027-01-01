--[[
Desk clock faces, family "Type": faces where the words and the type are the
clock (mockup E-type.html).

  e1_grid        Letter grid: a 12x12 field of pale letters; the sentence lights up
  e2_fuzzy       Fuzzy time: the time to the nearest five minutes, in prose
  e3_poster      Poster: the minute fills the screen; one line under it says the rest
  e4_gazette     Desk Gazette: a front page whose headline is the time
  e5_typewriter  Typewriter: the time typed big under a short log, a new page every 10 min
  e6_lanky       Lanky: one row of stretched Six Caps digits, edge to edge

Each face is { id, name, file, fallback, paint(bb, ctx) }; see FACE-BRIEF /
deskclock_screen.lua. Pure Lua: no io, no os, no globals, no randomness.
Fonts not bundled yet (Instrument Serif, Anton, UnifrakturMaguntia, Courier
Prime) are listed first and fall back to bundled / KOReader fonts.
]]

local Battery = require("deskclock_battery")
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
-- h24 (24-hour clock): "five past / fifteen"; on the hour "fifteen / hundred";
-- at midnight "the stroke of / midnight" (23:58 -> "nearly", "the stroke of", "midnight").
local function fuzzy_phrase(h, m, h24)
    local r = floor(m / 5 + 0.5) * 5
    local d = m - r
    local hr = h
    if r > 30 then hr = h + 1 end
    if r == 60 then r = 0 end
    local H = phrase_hour(hr, h24)
    local hedge = (d < 0 and "nearly") or (d > 0 and "a little after") or nil
    if r == 0 then
        if h24 and hr % 24 == 0 then return hedge, "the stroke of", "midnight", d == 0 end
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

-- Grey tokens shared by the family (ink N/15; pass to D.grey at paint time).
local INK = 1          -- heroes, rules, lit things (D.BLACK)
local MID = 7 / 15     -- secondary words: hedge, past log lines, kicker, folio
local LABEL = 9 / 15   -- Fuzzy's leader dots (text that tells the time or date is black)
local TEXTURE = 4 / 15 -- unlit grid letters, Gazette body-copy bars
local PALE = 3 / 15    -- large fills: Poster's leading zero, bar track

-- Letter-spaced text on a baseline.
local function tracked_b(bb, ctx, face, s, x, base, align, track, color)
    local D = ctx.D
    local tw = tracked_width(ctx, face, s, track)
    if align == "center" then x = x - tw / 2 elseif align == "right" then x = x - tw end
    for _, ch in ipairs(chars(s)) do
        if ch ~= " " then D.text_baseline(bb, face, ch, floor(x + 0.5), floor(base + 0.5), "left", color) end
        x = x + char_w(ctx, face, ch) + track
    end
    return tw
end

--[[
Text tiers (face-design-pass.md). Small text is sized from S = min(W, H) of
the area the face draws in, never from the height alone: sizing from H made
the date and AM/PM 2 mm tall in portrait and smaller still in landscape, and
S also keeps the proportions when the face is drawn in a small TRMNL box.
  tier 2  date, AM/PM, labels: cap height 4.5 % S (x-height 3.8 % S for
          mixed case), solid black, upright
  tier 3  decoration (eyebrows, mastheads, folios): cap height 3 % S
The heights are measured on the real glyphs ("H" / "x"), so a fallback or
override font with other proportions still lands on the target.
]]
local TIER2_CAP, TIER2_X, TIER3_CAP = 0.045, 0.038, 0.03

local function S_of(ctx) return min(ctx.W, ctx.H) end
local function margin(ctx) return 0.078 * S_of(ctx) end   -- 96 px on the 1236 px side

-- Ink height above the baseline of `ch` in face f, cached per face.
local function ink_top(ctx, f, ch)
    local c = ctx.store.ink_top
    if not c then c = {}; ctx.store.ink_top = c end
    local fc = c[f]
    if not fc then fc = {}; c[f] = fc end
    if not fc[ch] then
        local tmp = { face = f, glyphs = {}, owned = {} }
        local g = ctx.D.own_glyph(tmp, ch)
        local _, h = ctx.D.text_size(f, ch)
        fc[ch] = (g and g.t > 0) and g.t or h * (ch == "x" and 0.45 or 0.6)
        ctx.D.free_glyphs(tmp)
    end
    return fc[ch]
end

-- The line height (what D.face takes) at which `ch` ("H": cap height, "x":
-- x-height) stands `target` px tall in this font.
local function px_for(ctx, file, fallback, target, ch, override)
    local probe = ctx.D.face(file, fallback, 100, override)
    -- (+3 %: D.face rounds the size down; land on or just above the target)
    return 103 * target / max(1, ink_top(ctx, probe, ch or "H"))
end

-- The family label token: Inter Medium caps, black. Tier 2 (date, AM/PM,
-- the Fuzzy eyebrow) or tier 3 (decoration), shrunk only if a sample would
-- not fit the width between the margins (a narrow box).
local LABEL_SAMPLES = { "IT IS, MORE OR LESS,", "WED 30 SEP \194\183 PM" }
local function label_face(ctx, tier)
    local key = "label" .. (tier or 2)
    local hit = ctx.store[key]
    if hit then return hit[1], hit[2] end
    local cap = ((tier == 3) and TIER3_CAP or TIER2_CAP) * S_of(ctx)
    local f, tr = fit_face(ctx, key, SANS, SANS_FB, px_for(ctx, SANS, SANS_FB, cap), LABEL_SAMPLES,
        ctx.W - 2 * margin(ctx), (tier == 3) and 0.1 or 0.06)
    ctx.store[key] = { f, tr }
    return f, tr
end

local function label(bb, ctx, text, x, base, align, tier, color)
    local f, tr = label_face(ctx, tier)
    return tracked_b(bb, ctx, f, text, x, base, align, tr, color or ctx.D.BLACK)
end

local function label_cap(ctx, tier)
    return ink_top(ctx, (label_face(ctx, tier)), "H")
end

-- The battery in the label font (never the user's: neither is the date here).
local function label_battery(ctx, style, tier)
    local key = "battery" .. (tier or 2)
    local p = ctx.store[key]
    if not p then
        p = Battery.new(ctx.D, { face = (label_face(ctx, tier)), style = style, cap = label_cap(ctx, tier) })
        ctx.store[key] = p
    end
    return p
end

-- Date token: "THU 10 DEC".
local function date_token(t)
    return (day_name(t):sub(1, 3) .. " " .. t.day .. " " .. month_name(t):sub(1, 3)):upper()
end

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

-- Spoken grid English is 12-hour: the part of the day (IN THE MORNING, AT
-- NIGHT) is the AM/PM signal, so 12 h and 24 h draw the same grid.
--[[
Geometry, fixed per area and date option: the four minute marks sit just
above and below the grid's corners, the date (tier 2) under the grid, and
the whole block is centred. The cell pitch is the largest that fits both
ways; cells may be a little taller than wide (portrait) or a little wider
than tall (landscape), never more, so a wide screen gives a compact grid
with letters sized from the vertical pitch, not a stretched one.
]]
local function grid_layout(ctx)
    local D, W, H, st = ctx.D, ctx.W, ctx.H, ctx.store
    local foot = ctx.show_date or ctx.show_battery
    local key = W .. "x" .. H .. (foot and "d" or "") .. "|" .. tostring(ctx.font)
    local L = st.e1
    if L and L.key == key then return L end
    local S = S_of(ctx)
    local mgx, mgy = margin(ctx), 0.05 * S
    local ms = max(6, floor(0.034 * S + 0.5))         -- minute mark: 42 px on the Kindle
    local mgap = 0.2 * ms                             -- between a mark and its cell
    local date_h = 0
    if foot then date_h = 0.05 * S + label_cap(ctx, 2) end
    local cell_h = (H - 2 * mgy - 2 * (ms + mgap) - date_h) / GN
    local cell_w = (W - 2 * mgx) / GN
    cell_h = min(cell_h, cell_w * 1.2)
    cell_w = min(cell_w, cell_h * 1.25)
    local block = 2 * (ms + mgap) + GN * cell_h + date_h
    L = { key = key, cell_w = cell_w, cell_h = cell_h, ms = ms, mgap = mgap }
    L.x0 = (W - GN * cell_w) / 2
    L.y0 = (H - block) / 2 + ms + mgap
    L.date_base = L.y0 + GN * cell_h + ms + mgap + date_h
    -- Letters drawn as owned glyphs, one per cell (cheap; freed by the screen).
    if st.e1_on then D.free_glyphs(st.e1_on); D.free_glyphs(st.e1_off) end
    local cap = min(cell_h * 0.56, cell_w * 0.6)
    st.e1_on = D.fit_digits(D.font_name(SANS_BOLD, SANS_BOLD_FB, ctx.font), SANS_BOLD_FB, 1, false, cell_w * 4, cap)
    st.e1_off = D.fit_digits(D.font_name(SANS, SANS_FB, ctx.font), SANS_FB, 1, false, cell_w * 4, cap)
    st.e1 = L
    return L
end

local function paint_grid(bb, ctx)
    local D, W, t, st = ctx.D, ctx.W, ctx.t, ctx.store
    local L = grid_layout(ctx)
    local cell_w, cell_h, x0, y0 = L.cell_w, L.cell_h, L.x0, L.y0
    local on_m, off_m = st.e1_on, st.e1_off
    local lit = grid_lit(t.hour, t.min)
    local tex = D.grey(TEXTURE)
    local b_row0
    for r = 0, GN - 1 do
        local row = GRID[r + 1]
        local cy = y0 + (r + 0.5) * cell_h
        local b_on, b_off = D.baseline_for(on_m, cy), D.baseline_for(off_m, cy)
        if r == 0 then b_row0 = b_on end
        for c = 0, GN - 1 do
            local cx = x0 + (c + 0.5) * cell_w
            local ch = row:sub(c + 1, c + 1)
            if lit[r * GN + c] then
                D.draw_cells(bb, on_m, ch, cx, b_on, D.BLACK)
            else
                D.draw_cells(bb, off_m, ch, cx, b_off, tex)
            end
        end
    end
    -- IT'S: a lit apostrophe between T and S (ITS is always lit; skipped
    -- silently by draw_cells if the face has no such glyph).
    D.draw_cells(bb, on_m, "'", x0 + 2 * cell_w, b_row0, D.BLACK)

    -- Four corner marks count the minutes past the five-minute mark,
    -- clockwise from top-left: a black disc when lit, a ring when not (a
    -- pale square was invisible at arm's length). Above and below the grid's
    -- outer columns, just outside the cell boxes.
    local ms = L.ms
    local r = ms / 2
    local xl, xr = x0 + (cell_w - ms) / 2 + r, x0 + GN * cell_w - (cell_w - ms) / 2 - r
    local yt, yb = y0 - L.mgap - r, y0 + GN * cell_h + L.mgap + r
    local extra = t.min % 5
    local ring_in = r - max(2, floor(ms * 0.13 + 0.5))
    local corners = { { xl, yt }, { xr, yt }, { xr, yb }, { xl, yb } }
    for i = 1, 4 do
        local c = corners[i]
        D.ring(bb, floor(c[1] + 0.5), floor(c[2] + 0.5), r, i <= extra and 0 or ring_in, D.BLACK)
    end
    -- the date and the battery, as one group
    local b, x = ctx.battery, W / 2
    if b then
        local p = label_battery(ctx, "line")
        local w, gap = Battery.width(p, b), 0
        if ctx.show_date then
            local f, tr = label_face(ctx, 2)
            gap = label_cap(ctx, 2)
            w = w + gap + tracked_width(ctx, f, date_token(t), tr)
        end
        x = W / 2 - w / 2
        Battery.draw(bb, p, b, x + w, L.date_base, "right")
    end
    if ctx.show_date then label(bb, ctx, date_token(t), x, L.date_base, b and "left" or "center") end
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

--[[
The layout, fixed per clock mode and area: the eyebrow, the hedge slot, line
2 and line 3 (measured at its largest size), then the foot (rule, date and
exact time), stacked as one block and centred, so the foot follows the
phrase instead of leaving a gap above it. The big lines shrink together (by
`s`) only when the block would not fit the height (landscape); tier-2 text
never shrinks with them. The geometry is the same every minute (hedge slot
and descender always reserved), so nothing jumps when the hedge comes or goes.
]]
local function fuzzy_layout(ctx, h24)
    local D, W, H, st = ctx.D, ctx.W, ctx.H, ctx.store
    local mk = h24 and "24" or "12"
    local L = st["e2L:" .. mk]
    if L then return L end
    local S = S_of(ctx)
    local u = S / 1236
    local mg, mgy = margin(ctx), 0.06 * S
    local wide = W - 2 * mg
    local lines = E2_LINES[h24]
    local lab_cap = label_cap(ctx, 2)
    local f_time = face(ctx, "e2_time", E2_SERIF, E2_SERIF_FB,
        px_for(ctx, E2_SERIF, E2_SERIF_FB, 0.06 * S, "H", ctx.font), ctx.font)
    local time_cap = ink_top(ctx, f_time, "H")
    local function build(s)
        local k = mk .. ":" .. s
        L = { s = s, f_time = f_time }
        L.f_hedge = fit_face(ctx, "e2_hedge:" .. s, SERIF_ITALIC, SERIF_ITALIC_FB, 150 * u * s, { "a little after" }, wide)
        L.f_l2 = fit_face(ctx, "e2_l2:" .. k, E2_SERIF, E2_SERIF_FB, 220 * u * s, lines[1], wide, 0, ctx.font)
        -- The giant hour line: three discrete sizes; the first one the word fits.
        local plain = {}
        for _, w in ipairs(lines[2]) do if not w:find("-", 1, true) then plain[#plain + 1] = w end end
        L.tiers = {
            face(ctx, "e2_t1:" .. s, SERIF_ITALIC, SERIF_ITALIC_FB, 500 * u * s, ctx.font),
            (fit_face(ctx, "e2_t2:" .. k, SERIF_ITALIC, SERIF_ITALIC_FB, 500 * u * s, plain, wide, 0, ctx.font)),
            (fit_face(ctx, "e2_t3:" .. k, SERIF_ITALIC, SERIF_ITALIC_FB, 500 * u * s, lines[2], wide, 0, ctx.font)),
        }
        -- Offsets from line 3's baseline (B3 = 0), upwards then down to the foot.
        local _, L2 = D.text_size(L.f_l2, "x")
        local _, L3 = D.text_size(L.tiers[1], "x")
        local _, Lh = D.text_size(L.f_hedge, "x")
        L.b2 = -0.62 * L3 - 0.30 * L2
        L.bh = L.b2 - 0.66 * L2 - 0.30 * Lh
        L.bl = L.bh - 0.56 * Lh - 0.05 * S              -- eyebrow baseline
        local top_rel = L.bl - lab_cap
        L.rule = 0.24 * L3 + 0.05 * S                     -- below line 3's descenders
        L.foot = L.rule + 0.05 * S + max(time_cap, lab_cap)
        L.h = L.foot - top_rel
        L.top_rel = top_rel
    end
    build(1)
    -- The battery: on the eyebrow's line where it fits beside it, else in the
    -- top right corner, with the phrase under it.
    local battery = ctx.show_battery and label_battery(ctx, "hair")
    local beside, top = false, mgy
    if battery then
        local f, tr = label_face(ctx, 2)
        beside = tracked_width(ctx, f, "IT IS, MORE OR LESS,", tr) + 0.05 * S + battery.maxw <= wide
        if not beside then top = max(mgy + lab_cap + 0.06 * S, mgy) end
    end
    local room = H - top - mgy
    local fixed = lab_cap + 0.15 * S + max(time_cap, lab_cap)   -- tier-2 parts and gaps: don't shrink
    for _ = 1, 3 do
        if L.h <= room then break end
        build(floor(L.s * max(0.3, (room - fixed) / max(1, L.h - fixed)) * 100) / 100)
    end
    L.B3 = top + max(0, 0.45 * (room - L.h)) - L.top_rel
    if battery then
        L.battery = battery
        -- beside the eyebrow: on its line; else in the corner above it
        L.battery_base = beside and floor(L.B3 + L.bl) or floor(mgy + lab_cap)
    end
    L.pick = {}
    st["e2L:" .. mk] = L
    return L
end

local function paint_fuzzy(bb, ctx)
    local D, W, t = ctx.D, ctx.W, ctx.t
    local S = S_of(ctx)
    local left = margin(ctx)
    local wide = W - 2 * left
    local h24 = not ctx.twelve
    local hedge, l2, l3, exact = fuzzy_phrase(t.hour, t.min, h24)
    local L = fuzzy_layout(ctx, h24)
    local f_l3 = L.pick[l3]
    if not f_l3 then
        f_l3 = L.tiers[3]
        for i = 1, 2 do
            if D.text_size(L.tiers[i], l3) <= wide then f_l3 = L.tiers[i]; break end
        end
        L.pick[l3] = f_l3
    end
    local B3 = L.B3

    label(bb, ctx, exact and "IT IS EXACTLY" or "IT IS, MORE OR LESS,", left, B3 + L.bl, "left")
    if hedge then D.text_baseline(bb, L.f_hedge, hedge, left, floor(B3 + L.bh), "left", D.grey(MID)) end
    D.text_baseline(bb, L.f_l2, l2, left, floor(B3 + L.b2), "left", D.BLACK)
    D.text_baseline(bb, f_l3, l3, left - 0.005 * S, floor(B3), "left", D.BLACK)

    if ctx.battery then Battery.draw(bb, L.battery, ctx.battery, W - left, L.battery_base, "right") end

    -- Foot: rule, then DATE . . . . . 10:08 PM (AM/PM as big as the time).
    D.rect(bb, left, floor(B3 + L.rule), wide, max(2, floor(0.0032 * S + 0.5)), D.BLACK)
    local base = floor(B3 + L.foot)
    local exact_t = hour_digits(t.hour, ctx.twelve) .. ":" .. string.format("%02d", t.min)
    if ctx.twelve then exact_t = exact_t .. " " .. (t.hour < 12 and "AM" or "PM") end
    local rx = W - left
    local tw = D.text_baseline(bb, L.f_time, exact_t, rx, base, "right", D.BLACK)
    if ctx.show_date then
        local dw = label(bb, ctx, date_token(t), left, base, "left")
        local a, b = left + dw + 0.03 * S, rx - tw - 0.03 * S
        if b >= a then
            local r = max(2, floor(0.004 * S + 0.5))
            local dy = base - 0.008 * S
            local n = floor((b - a) / (0.04 * S)) + 1
            local c = D.grey(LABEL)
            if n == 1 then
                D.disc(bb, floor((a + b) / 2), floor(dy), r, c)
            else
                local step = (b - a) / (n - 1)
                for i = 0, n - 1 do D.disc(bb, floor(a + i * step + 0.5), floor(dy), r, c) end
            end
        end
    end
end

-- ================================================================ E3 poster

local E3_FONT = { "Anton-Regular.ttf", "Inter-Black.ttf" }
local E3_FB = "NotoSans-Bold.ttf"

-- The line under the giant minutes, read straight on from them:
-- "45 / MINUTES PAST NINE · PM", "00 / NINE O’CLOCK · PM".
-- 24-hour: "MINUTES PAST TWENTY-ONE", "TWENTY-ONE HUNDRED", "MIDNIGHT".
local function poster_line(h, m, twelve)
    local s
    if m == 0 then
        if twelve then s = ONES[h12(h)]:upper() .. " O\226\128\153CLOCK"
        elseif h % 24 == 0 then s = "MIDNIGHT"
        else s = hour_word(h, true):upper() .. " HUNDRED" end
    else
        s = (m == 1 and "MINUTE PAST " or "MINUTES PAST ") .. phrase_hour(h, not twelve):upper()
    end
    if twelve then s = s .. " \194\183 " .. (h < 12 and "AM" or "PM") end
    return s
end

--[[
Layout, fixed per area, clock mode and date option, top to bottom: the date
(tier 2), the giant minutes, one black line saying what they count (cap
6.5 % S: it carries the hour, so it is bigger than tier 2), the hour bar.
The minutes and their line form one block, centred in the room the date and
the bar leave; the minutes take all the room the width allows.
]]
local function poster_layout(ctx)
    local D, W, H, st = ctx.D, ctx.W, ctx.H, ctx.store
    local head = ctx.show_date or ctx.show_battery
    local mk = (ctx.twelve and "12" or "24") .. (head and "d" or "")
    local key = W .. "x" .. H .. mk .. "|" .. tostring(ctx.font)
    local L = st.e3
    if L and L.key == key then return L end
    local S = S_of(ctx)
    local mg = margin(ctx)
    local wide = W - 2 * mg
    local gap = 0.05 * S
    L = { key = key, mg = mg, wide = wide }
    local top = mg
    if head then
        L.date_base = mg + label_cap(ctx, 2)
        top = L.date_base + gap
    end
    L.bh = max(4, floor(0.013 * S + 0.5))
    L.by = floor(H - mg - L.bh)
    local samples = {}
    for h = 0, 23 do
        for _, m in ipairs({ 0, 1, 5 }) do samples[#samples + 1] = poster_line(h, m, ctx.twelve) end
    end
    L.f_line, L.track = fit_face(ctx, "e3_line:" .. mk, E3_FONT, E3_FB,
        px_for(ctx, E3_FONT, E3_FB, 0.065 * S, "H", ctx.font), samples, wide, 0.03, ctx.font)
    local lcap = ink_top(ctx, L.f_line, "H")
    -- The minutes: as big as the width and the remaining height allow.
    local room = L.by - gap - top - lcap - gap
    if st.e3_min then D.free_glyphs(st.e3_min) end
    st.e3_min = D.fit_digits(D.font_name(E3_FONT, E3_FB, ctx.font), E3_FB, 2, false, wide, room)
    local m = st.e3_min
    local mh = m.top + m.bottom
    local y0 = top + max(0, (room - mh) / 2)
    L.base = floor(y0 + m.top + 0.5)
    L.line_base = floor(y0 + mh + gap + lcap + 0.5)
    st.e3 = L
    return L
end

local function paint_poster(bb, ctx)
    local D, W, t, st = ctx.D, ctx.W, ctx.t, ctx.store
    local L = poster_layout(ctx)
    if ctx.show_date then label(bb, ctx, date_token(t), L.mg, L.date_base, "left") end
    if ctx.battery then Battery.draw(bb, label_battery(ctx, "square"), ctx.battery, W - L.mg, L.date_base, "right") end

    -- The minute, as big as it gets; a leading zero in pale grey keeps its width.
    local m = st.e3_min
    local mm = string.format("%02d", t.min)
    local cx = W / 2
    local half = (m.cell + m.gap) / 2
    local d1 = mm:sub(1, 1)
    D.draw_cells(bb, m, d1, cx - half, L.base, d1 == "0" and D.grey(PALE) or D.BLACK)
    D.draw_cells(bb, m, mm:sub(2, 2), cx + half, L.base, D.BLACK)
    tracked_b(bb, ctx, L.f_line, poster_line(t.hour, t.min, ctx.twelve), cx, L.line_base, "center", L.track, D.BLACK)

    -- Hour bar on the bottom margin: fills black through the hour.
    D.rect(bb, L.mg, L.by, L.wide, L.bh, D.grey(PALE))
    if t.min > 0 then D.rect(bb, L.mg, L.by, max(4, floor(L.wide * t.min / 60)), L.bh, D.BLACK) end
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

-- Headline sizes (line height on the 1236 px side), largest first.
local HEAD_LADDER = { 340, 300, 260, 230, 200, 176, 156, 138, 122, 108 }
local E4_ROMAN = { "InstrumentSerif-Regular.ttf" }
local E4_ROMAN_FB = "NotoSerif-Regular.ttf"

-- The dateline, day-month order like every other face: the longest form
-- whose widest date fits the width at tier 2 (chosen once per layout).
local E4_DATE_FORMS = {
    function(t) return (day_name(t) .. " " .. t.day .. " " .. month_name(t) .. " " .. t.year):upper() end,
    function(t) return (day_name(t) .. " " .. t.day .. " " .. month_name(t):sub(1, 3) .. " " .. t.year):upper() end,
    function(t) return (day_name(t):sub(1, 3) .. " " .. t.day .. " " .. month_name(t):sub(1, 3) .. " " .. t.year):upper() end,
}

--[[
The page, top to bottom, fixed per area and date option: the folio line
(tier 3), the masthead, a double rule, the dateline (the date at tier 2; with
the date off, the motto at tier 3), a rule, then the lead: kicker, headline
(the largest ladder rung that fits) and standfirst ("9:45 PM" in roman at
tier 2, then the day's deck in italic). Body copy, as grey bars, gets what
is left when there is room for it (none in landscape).
]]
local function gazette_layout(ctx)
    local D, W, H, st = ctx.D, ctx.W, ctx.H, ctx.store
    local key = W .. "x" .. H .. (ctx.show_date and "d" or "") .. "|" .. tostring(ctx.font)
    local L = st.e4
    if L and L.key == key then return L end
    local S = S_of(ctx)
    local u = S / 1236
    local mg = margin(ctx)
    local wide = W - 2 * mg
    L = { key = key, S = S, mg = mg, wide = wide, hl = {} }
    local cap3, cap2 = TIER3_CAP * S, TIER2_CAP * S

    local y = 0.06 * S
    -- Folio line at tier 3: "VOL. XLII \194\183 No. 344 ... LATE EDITION" when it fits
    -- (landscape), else just "No. 344 ... LATE EDITION" (the volume goes first).
    local samples = { "VOL. XLVIII \194\183 No. 366   AFTERNOON EDITION", "No. 366   AFTERNOON EDITION" }
    local px3 = px_for(ctx, SANS, SANS_FB, cap3)
    local probe = face(ctx, "e4_small_probe", SANS_BOLD, SANS_BOLD_FB, px3)
    L.vol = tracked_width(ctx, probe, samples[1], 0.06 * px3 * 0.8) <= wide
    local sample = { samples[L.vol and 1 or 2] }
    L.f_small, L.tr = fit_face(ctx, "e4_small" .. key, SANS, SANS_FB, px3, sample, wide, 0.06)
    L.f_small_b = fit_face(ctx, "e4_small_b" .. key, SANS_BOLD, SANS_BOLD_FB, px3, sample, wide, 0.06)
    y = y + ink_top(ctx, L.f_small, "H")
    L.top_base = y

    -- A smaller masthead than the mockup's: the room goes to the headline.
    L.f_mast = fit_face(ctx, "e4_mast", E4_MAST, E4_HEAD_FB, 118 * u, { "The Desk Gazette" }, wide * 0.8)
    local _, mast_lh = D.text_size(L.f_mast, "x")
    y = y + 0.03 * S + ink_top(ctx, L.f_mast, "T")
    L.mast_base = y
    y = y + 0.26 * mast_lh
    L.rule1 = y
    y = y + 0.01 * S + 0.008 * S
    L.rule2 = y
    y = y + 0.0032 * S

    if ctx.show_date then
        local px = px_for(ctx, SANS, SANS_FB, cap2)
        local probe = face(ctx, "e4_dl_probe", SANS, SANS_FB, px)
        local track = 0.02 * px * 0.8
        for i, form in ipairs(E4_DATE_FORMS) do
            local widest, wsample = 0, nil
            for wd = 1, 7 do for mo = 1, 12 do
                local sample = form({ wday = wd, day = 28, month = mo, year = 2028 })
                local w = tracked_width(ctx, probe, sample, track)
                if w > widest then widest, wsample = w, sample end
            end end
            if widest <= wide or i == #E4_DATE_FORMS then
                L.date_form = form
                L.f_dl, L.tr_dl = fit_face(ctx, "e4_dl" .. key, SANS, SANS_FB, px, { wsample }, wide, 0.02)
                break
            end
        end
    else
        -- The motto at tier 3; its price goes when it would not fit (portrait).
        L.motto = "PRINTED EVERY MINUTE \194\183 PRICE: ONE MINUTE"
        local mprobe = face(ctx, "e4_motto_probe", SANS, SANS_FB, px3)
        if tracked_width(ctx, mprobe, L.motto, 0.08 * px3 * 0.8) > wide then L.motto = "PRINTED EVERY MINUTE" end
        L.f_dl, L.tr_dl = fit_face(ctx, "e4_motto" .. key, SANS, SANS_FB, px3, { L.motto }, wide, 0.08)
    end
    y = y + 0.03 * S + ink_top(ctx, L.f_dl, "H")
    L.dl_base = y
    y = y + 0.03 * S
    L.rule3 = y
    y = y + 0.0032 * S

    L.f_kick, L.tr_k = fit_face(ctx, "e4_kick", SANS_BOLD, SANS_BOLD_FB, px_for(ctx, SANS_BOLD, SANS_BOLD_FB, cap3),
        { "THE HOUR" }, wide, 0.16)
    L.kick_cap = ink_top(ctx, L.f_kick, "H")
    -- Standfirst: the time in roman at tier 2, the deck in italic at the same size.
    local sf_px = px_for(ctx, E4_ROMAN, E4_ROMAN_FB, 0.05 * S)
    L.f_sf = face(ctx, "e4_sf", E4_ROMAN, E4_ROMAN_FB, sf_px)
    L.f_sfi = face(ctx, "e4_sfi", SERIF_ITALIC, SERIF_ITALIC_FB, sf_px)
    local _, sf_h = D.text_size(L.f_sf, "x")
    L.sf_h = sf_h

    -- Body copy only when the lead still has room for a 3-line headline.
    local bottom = H - mg
    local rest = bottom - y
    local body_h = 0
    if rest > 0.8 * S then body_h = min(0.15 * S, rest - 0.7 * S) end
    L.body_top = body_h > 0 and floor(bottom - body_h) or nil
    L.slot_top = y + 0.035 * S
    L.slot_h = (L.body_top or bottom) - 0.035 * S - L.slot_top
    st.e4 = L
    return L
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

-- Greedy wrap of words that each carry their own face: { text, face } runs.
-- Returns lines of { text, face, x }.
local function wrap_runs(ctx, runs, w)
    local D = ctx.D
    local lines, cur, x = {}, {}, 0
    for _, r in ipairs(runs) do
        local rw = D.text_size(r[2], r[1])
        local sp = #cur > 0 and (D.text_size(r[2], "a a") - D.text_size(r[2], "aa")) or 0
        if #cur > 0 and x + sp + rw > w then
            lines[#lines + 1] = cur
            cur, x, sp = {}, 0, 0
        end
        cur[#cur + 1] = { r[1], r[2], x + sp }
        x = x + sp + rw
    end
    if #cur > 0 then lines[#lines + 1] = cur end
    return lines
end

local function paint_gazette(bb, ctx)
    local D, W, t = ctx.D, ctx.W, ctx.t
    local L = gazette_layout(ctx)
    local S, left, wide = L.S, L.mg, L.wide
    local p = part_of_day(t.hour)

    -- Folio line: volume / issue and edition (tier 3).
    local issue = "No. " .. t.yday
    if L.vol then issue = "VOL. " .. roman(t.year - 1984) .. " \194\183 " .. issue end
    tracked_b(bb, ctx, L.f_small, issue, left, L.top_base, "left", L.tr, D.BLACK)
    tracked_b(bb, ctx, L.f_small_b, EDITION[p], W - left, L.top_base, "right", L.tr, D.BLACK)

    -- Masthead and double rule.
    D.text_baseline(bb, L.f_mast, "The Desk Gazette", W / 2, floor(L.mast_base), "center", D.BLACK)
    D.rect(bb, left, floor(L.rule1), wide, max(4, floor(0.01 * S)), D.BLACK)
    D.rect(bb, left, floor(L.rule2), wide, max(2, floor(0.0032 * S + 0.5)), D.BLACK)

    -- Dateline: the date (tier 2), or with the date off, the motto (tier 3).
    local dl = L.date_form and L.date_form(t) or L.motto
    tracked_b(bb, ctx, L.f_dl, dl, W / 2, L.dl_base, "center", L.tr_dl, D.BLACK)
    D.rect(bb, left, floor(L.rule3), wide, max(2, floor(0.0032 * S + 0.5)), D.BLACK)

    -- Lead block (kicker + headline + standfirst), sized to the largest ladder
    -- rung that fits the slot, then placed a little above the slot's centre.
    local hl = headline(t.hour, t.min, not ctx.twelve)
    local runs = {}
    local stamp = hour_digits(t.hour, ctx.twelve) .. ":" .. string.format("%02d", t.min)
    runs[#runs + 1] = { stamp, L.f_sf }
    if ctx.twelve then runs[#runs + 1] = { t.hour < 12 and "AM" or "PM", L.f_sf } end
    runs[#runs + 1] = { "\226\128\148", L.f_sf }
    for wd in deck_for(t.hour):gmatch("%S+") do runs[#runs + 1] = { wd, L.f_sfi } end
    local sf_lines = wrap_runs(ctx, runs, wide)
    local sf_h = L.sf_h
    local kick_h, kick_gap = L.kick_cap, 0.03 * S
    local budget = L.slot_h - kick_h - kick_gap
    local sf_gap = 0.025 * S
    -- Height of headline + standfirst, computed exactly as they are placed.
    local nsf = #sf_lines
    local function block_h(n, lh, pitch)
        return (n - 1) * pitch + lh * 0.9 + sf_gap + (nsf - 1) * sf_h * 0.95 + sf_h
    end
    local key = hl .. "|" .. nsf
    local lay = L.hl[key]
    if not lay then
        local words = {}
        for wd in hl:gmatch("%S+") do words[#words + 1] = wd end
        local u = S / 1236
        for i, px in ipairs(HEAD_LADDER) do
            local f = face(ctx, "e4_h" .. i, E4_HEAD, E4_HEAD_FB, px * u, ctx.font)
            local lines = balance(ctx, f, words, wide, 3)
            local _, lh = D.text_size(f, "x")
            local pitch = lh * 0.86
            if lines and block_h(#lines, lh, pitch) <= budget then
                lay = { f = f, lines = lines, pitch = pitch, lh = lh, bh = block_h(#lines, lh, pitch) }
                break
            end
        end
        if not lay then   -- a very short area; smallest size, plain wrap
            local f = face(ctx, "e4_h" .. #HEAD_LADDER, E4_HEAD, E4_HEAD_FB, HEAD_LADDER[#HEAD_LADDER] * u, ctx.font)
            local _, lh = D.text_size(f, "x")
            local lines = balance(ctx, f, words, wide, 8) or { hl }
            lay = { f = f, lines = lines, pitch = lh * 0.86, lh = lh, bh = block_h(#lines, lh, lh * 0.86) }
        end
        L.hl[key] = lay
    end
    local top = max(L.slot_top, L.slot_top + 0.4 * (L.slot_h - (kick_h + kick_gap + lay.bh)))
    tracked_b(bb, ctx, L.f_kick, "THE HOUR", left, top + kick_h, "left", L.tr_k, D.grey(MID))
    if ctx.battery then Battery.draw(bb, label_battery(ctx, "hair", 3), ctx.battery, W - left, top + kick_h, "right") end
    local y = top + kick_h + kick_gap
    for i, l in ipairs(lay.lines) do
        D.text(bb, lay.f, l, left, y + lay.lh / 2 + (i - 1) * lay.pitch, "left", D.BLACK)
    end
    y = y + (#lay.lines - 1) * lay.pitch + lay.lh * 0.9 + sf_gap
    for i, line in ipairs(sf_lines) do
        local cy = y + sf_h / 2 + (i - 1) * sf_h * 0.95
        for _, r in ipairs(line) do D.text(bb, r[2], r[1], left + r[3], cy, "left", D.BLACK) end
    end

    -- Body copy as grey bars, two columns, when there is room for it.
    if not L.body_top then return end
    local y0, y1 = L.body_top, ctx.H - left
    D.rect(bb, left, y0, wide, max(2, floor(0.0032 * S + 0.5)), D.BLACK)
    local mid = W / 2 - 0.002 * S
    local pitch = 0.026 * S
    local first = y0 + 0.035 * S
    local n = floor((y1 - first) / pitch) + 1
    if n < 1 then return end
    local bar_h = max(3, floor(0.01 * S))
    D.rect(bb, floor(mid), floor(first - 0.01 * S), max(2, floor(0.0032 * S + 0.5)),
        floor((n - 1) * pitch + bar_h + 0.01 * S), D.BLACK)
    local col_w = mid - 0.016 * S - left
    local indent = 0.03 * S
    local tex = D.grey(TEXTURE)
    for ci = 0, 1 do
        local x = ci == 0 and left or (mid + 0.02 * S)
        local after_short = false
        for i = 0, n - 1 do
            local short = (i + ci * 2) % 4 == 3
            local bw = short and (col_w * (220 + ((i * 97 + ci * 53) % 200)) / 500) or col_w
            local bx = x
            if after_short then bx, bw = x + indent, bw - indent end   -- paragraph indent
            D.rect(bb, floor(bx), floor(first + i * pitch), floor(bw), bar_h, tex)
            after_short = short
        end
    end
end

-- ================================================================ E5 typewriter

local E5_REG = { "CourierPrime-Regular.ttf" }
local E5_BOLD = { "CourierPrime-Bold.ttf" }
local E5_FB = "DroidSansMono.ttf"

--[[
The page, fixed per area, clock mode and date option:
  header   DESK LOG (tier 3)  .........  Thu 10 Dec 2026 (tier 2; the year
           only when it fits)
  history  the three minutes before, one log line each, tier-3 grey
  the clock  the time big (cap about 15 % S, as wide as the width allows
           with AM/PM beside it), then the words at tier 2 and the block
           cursor. Courier is wide, so the words break after the hour word
           when the line would not fit; two lines are always reserved, so
           nothing below moves.
  folio    -- page 131 of 144 -- (tier 3); with the battery: page 131 [####-] 72%
The history and the clock form one block, centred between header and folio.
]]
local function typewriter_layout(ctx)
    local D, W, H, st = ctx.D, ctx.W, ctx.H, ctx.store
    local twelve = ctx.twelve
    local key = W .. "x" .. H .. (twelve and "t" or "") .. (ctx.show_date and "d" or "") .. (ctx.show_battery and "b" or "") .. "|" .. tostring(ctx.font)
    local L = st.e5
    if L and L.key == key then return L end
    local S = S_of(ctx)
    local mg = margin(ctx)
    local wide = W - 2 * mg
    local function cap_px(file, target, ch) return px_for(ctx, file, E5_FB, target, ch, ctx.font) end
    local function fit_px(px, need)   -- shrink px so a line `need` wide at px fits
        return need > wide and max(8, floor(px * wide / need)) or px
    end
    local function space(f) return D.text_size(f, "M M") - D.text_size(f, "MM") end
    L = { key = key, S = S, mg = mg, wide = wide }
    local bold_name = D.font_name(E5_BOLD, E5_FB, ctx.font)
    L.fake_bold = (bold_name == E5_FB) or ctx.font ~= nil
    L.emb = max(1, floor(0.0016 * S + 0.5))       -- fake-bold offset when no bold font

    -- Every hour and minute word of this mode (to size once).
    local hparts, hwords = {}, {}
    if twelve then
        for h = 1, 12 do hparts[#hparts + 1] = string.format("%2d:59", h); hwords[#hwords + 1] = ONES[h] end
    else
        for h = 0, 23 do hparts[#hparts + 1] = string.format("%02d:59", h); hwords[#hwords + 1] = num_words(h) end
    end
    local mwords = { twelve and "o'clock" or "hundred" }
    for m = 1, 59 do mwords[#mwords + 1] = m < 10 and ("oh-" .. ONES[m]) or num_words(m) end
    local function widest(f, list)
        local w = 0
        for _, x in ipairs(list) do w = max(w, (D.text_size(f, x))) end
        return w
    end

    -- Header: DESK LOG (tier 3) and the date (tier 2), on one baseline.
    L.head = D.face(E5_BOLD, E5_FB, cap_px(E5_BOLD, TIER3_CAP * S), ctx.font)
    local head_w = D.text_size(L.head, "DESK LOG")
    if ctx.show_date then
        local px = cap_px(E5_REG, TIER2_X * S, "x")
        local f = D.face(E5_REG, E5_FB, px, ctx.font)
        local room = wide - head_w - 0.04 * S
        L.year = D.text_size(f, "Wed 30 Sep 2026") <= room
        L.headr = D.face(E5_REG, E5_FB, fit_px(px, D.text_size(f, L.year and "Wed 30 Sep 2026" or "Wed 30 Sep") * wide / max(1, room)), ctx.font)
    end
    local y = 0.06 * S + max(ink_top(ctx, L.head, "H"), L.headr and ink_top(ctx, L.headr, "H") or 0)
    L.head_base = y
    L.rule = y + 0.03 * S

    -- Folio (tier 3, grey).
    L.folio = D.face(E5_REG, E5_FB, cap_px(E5_REG, TIER3_CAP * S), ctx.font)
    L.folio_base = H - mg
    if ctx.show_battery then                       -- at its right end: "page 125" and the battery
        local room = wide - D.text_size(L.folio, "page 144") - 0.05 * S
        L.battery = Battery.fit(D, room, cap_px(E5_BOLD, TIER3_CAP * S), function(px)
            return { face = D.face(E5_BOLD, E5_FB, px, ctx.font), style = "typed", font = ctx.font }
        end)
    end

    -- History lines (tier 3): widest timestamp + widest words must fit.
    do
        local px = cap_px(E5_REG, 0.034 * S)
        local f = D.face(E5_REG, E5_FB, px, ctx.font)
        local need = widest(f, hparts) + space(f) + widest(f, hwords) + space(f) + widest(f, mwords)
        if need > wide then
            -- Too wide at tier 3 (24 h in portrait: "23:27 twenty-three
            -- twenty-seven" is 31 cells): the log drops the hour word, which
            -- the timestamp already gives, except on the hour.
            L.hist_short = true
            local whole = {}
            for _, w in ipairs(hwords) do whole[#whole + 1] = w .. (twelve and " o'clock" or " hundred") end
            need = widest(f, hparts) + space(f) + max(widest(f, mwords), widest(f, whole))
        end
        L.hist = D.face(E5_REG, E5_FB, fit_px(px, need), ctx.font)
        L.hist_wx = mg + widest(L.hist, hparts) + space(L.hist)
        local _, lh = D.text_size(L.hist, "M")
        L.hist_pitch = lh * 1.6
        L.hist_cap = ink_top(ctx, L.hist, "H")
    end

    -- The words (tier 2 x-height), at most two lines: hour word / minute words + cursor.
    do
        local px = cap_px(E5_REG, TIER2_X * S, "x")
        local f = D.face(E5_REG, E5_FB, px, ctx.font)
        local cw = D.text_size(f, "M")
        local need = max(widest(f, hwords), widest(f, mwords) + space(f) + cw)
        L.words = D.face(E5_REG, E5_FB, fit_px(px, need), ctx.font)
        L.cw = D.text_size(L.words, "M")
        L.sp = space(L.words)
        local _, lh = D.text_size(L.words, "M")
        L.words_pitch = lh * 1.1
        L.words_cap = ink_top(ctx, L.words, "H")
    end

    -- The big time, with AM/PM (tier 2 and up) beside it in 12-hour mode.
    do
        local px = cap_px(E5_BOLD, 0.15 * S)
        local f = D.face(E5_BOLD, E5_FB, px, ctx.font)
        local reserve = 0
        if twelve then
            L.ampm = D.face(E5_BOLD, E5_FB, cap_px(E5_BOLD, 0.055 * S), ctx.font)
            L.ampm_gap = 0.025 * S
            reserve = L.ampm_gap + widest(L.ampm, { "AM", "PM" })
        end
        local need = widest(f, { twelve and "12:59" or "23:59", "00:00" })
        if need > wide - reserve then px = max(8, floor(px * (wide - reserve) / need)) end
        L.big = D.face(E5_BOLD, E5_FB, px, ctx.font)
        L.big_cap = ink_top(ctx, L.big, "8")
    end

    -- The block: history, gap, big time, gap, two word lines; then centre it.
    local g1, g2 = 0.07 * S, 0.05 * S
    local clock_h = L.big_cap + g2 + L.words_cap + L.words_pitch
    local top, bottom = L.rule + 0.05 * S, L.folio_base - ink_top(ctx, L.folio, "H") - 0.05 * S
    local room = bottom - top
    -- Short areas (landscape): the big time gives up height before the
    -- history drops below two lines, down to a cap of 10 % S.
    local short = 2 * L.hist_pitch + g1 + clock_h - room
    if short > 0 then
        local cap = max(0.10 * S, L.big_cap - short - 0.02 * S)   -- (sizes round)
        if cap < L.big_cap then
            local px = cap_px(E5_BOLD, cap)
            L.big = D.face(E5_BOLD, E5_FB, px, ctx.font)
            L.big_cap = ink_top(ctx, L.big, "8")
            clock_h = L.big_cap + g2 + L.words_cap + L.words_pitch
        end
    end
    local n = 3
    while n > 0 and n * L.hist_pitch + g1 + clock_h > room do n = n - 1 end
    L.n = n
    local block = (n > 0 and (n * L.hist_pitch + g1) or 0) + clock_h
    local y0 = top + max(0, 0.45 * (room - block))
    L.hist_base = y0 + L.hist_cap                 -- first history line's baseline
    L.big_base = y0 + (n > 0 and (n * L.hist_pitch + g1) or 0) + L.big_cap
    L.words_base = L.big_base + g2 + L.words_cap
    st.e5 = L
    return L
end

local function paint_typewriter(bb, ctx)
    local D, W, t = ctx.D, ctx.W, ctx.t
    local L = typewriter_layout(ctx)
    local S, left = L.S, L.mg

    local function bold_base(f, s, x, b, align, color)
        D.text_baseline(bb, f, s, x, b, align, color)
        if L.fake_bold then D.text_baseline(bb, f, s, x + L.emb, b, align, color) end
    end

    -- Header.
    local hb = floor(L.head_base + 0.5)
    bold_base(L.head, "DESK LOG", left, hb, "left", D.BLACK)
    if ctx.show_date then
        local ds = day_name(t):sub(1, 3) .. " " .. t.day .. " " .. month_name(t):sub(1, 3)
        if L.year then ds = ds .. " " .. t.year end
        D.text_baseline(bb, L.headr, ds, W - left, hb, "right", D.BLACK)
    end
    D.rect(bb, left, floor(L.rule), L.wide, max(2, floor(0.0032 * S + 0.5)), D.BLACK)

    -- History: the minutes just before, oldest first (across the hour too).
    local now_m = t.hour * 60 + t.min
    local grey = D.grey(MID)
    for i = 1, L.n do
        local k = (now_m - (L.n - i + 1)) % 1440
        local h, m = floor(k / 60), k % 60
        local ts = ctx.twelve and string.format("%2d:%02d", h12(h), m) or string.format("%02d:%02d", h, m)
        local b = floor(L.hist_base + (i - 1) * L.hist_pitch + 0.5)
        D.text_baseline(bb, L.hist, ts, left, b, "left", grey)
        local words = typed_words(h, m, not ctx.twelve)
        if L.hist_short and m > 0 then words = words:sub(#hour_word(h, not ctx.twelve) + 2) end
        D.text_baseline(bb, L.hist, words, L.hist_wx, b, "left", grey)
    end

    -- The clock: big time, AM/PM top-aligned beside it, the words, the cursor.
    local bb_base = floor(L.big_base + 0.5)
    local ts = hour_digits(t.hour, ctx.twelve) .. ":" .. string.format("%02d", t.min)
    local tw = D.text_size(L.big, ts)
    bold_base(L.big, ts, left, bb_base, "left", D.BLACK)
    if ctx.twelve then
        local ab = floor(L.big_base - L.big_cap + ink_top(ctx, L.ampm, "M") + 0.5)
        bold_base(L.ampm, t.hour < 12 and "AM" or "PM", left + tw + L.ampm_gap, ab, "left", D.BLACK)
    end
    local hw = hour_word(t.hour, not ctx.twelve)
    local words = typed_words(t.hour, t.min, not ctx.twelve)
    local lines = { words }
    -- (the cursor may stand in the right margin, as a carriage runs past it)
    if D.text_size(L.words, words) + L.sp + L.cw > L.wide + 0.5 * left then
        lines = { hw, words:sub(#hw + 2) }
    end
    local wb, ww = L.words_base, 0
    for i, l in ipairs(lines) do
        wb = floor(L.words_base + (i - 1) * L.words_pitch + 0.5)
        ww = D.text_baseline(bb, L.words, l, left, wb, "left", D.BLACK)
    end
    -- Solid block cursor, one space after the words, standing on the baseline.
    local ch = floor(L.words_cap)
    D.rect(bb, floor(left + ww + L.sp), wb - ch, max(4, floor(L.cw)), ch, D.BLACK)

    -- Folio.
    local page = floor((t.hour * 60 + t.min) / 10) + 1
    if ctx.battery then
        D.text_baseline(bb, L.folio, "page " .. page, left, floor(L.folio_base), "left", grey)
        Battery.draw(bb, L.battery, ctx.battery, W - left, L.folio_base, "right")
    else
        D.text_baseline(bb, L.folio, "-- page " .. page .. " of 144 --", W / 2, floor(L.folio_base), "center", grey)
    end
end

-- ================================================================ E6 lanky

--[[
One row, H:MM, edge to edge: Six Caps digits stretched to the full screen
height (about 1:6 in portrait; landscape stretches less), with a colon of two
tall ovals. The stretched glyphs are made once per layout (see
D.stretch_bb) and kept in the store, where the screen frees them.
The colon's column also carries the date, as one stack (THU / 10 / DEC)
above the ovals, and AM/PM alone below them. Six Caps is thin, so they are
set at a cap height of 10 % S, and the column widens to fit them (the
digits give up a few per cent of their width). 12-hour hours have no
leading zero: from 1 to 9 o'clock the row has four cells and is centred,
with the same glyphs. Positions depend only on the area, font, options and
the hour's digit count: nothing moves between minutes.
The battery stands under the ovals, as tall and thin as the rest, its number below.
]]

local E6_FONT = { "SixCaps.ttf", "Anton-Regular.ttf" }
local E6_FB = "NotoSans-Bold.ttf"
local E6_DAYS = { "MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN" }
local E6_MONTHS = { "JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC" }

-- A tall oval between y0 and y1, centred on x = 0, w wide. Spans.
local function oval(out, y0, y1, w)
    local h = y1 - y0
    for y = floor(y0), floor(y1) do
        local t = (y + 0.5 - y0) / h
        if t > 0 and t < 1 then
            local hw = w / 2 * math.sqrt(1 - (2 * t - 1) ^ 2)
            local a = floor(-hw + 0.5)
            local b = floor(hw + 0.5)
            if b > a then out[#out + 1] = a; out[#out + 1] = y; out[#out + 1] = b - a end
        end
    end
end

local function lanky_layout(ctx)
    local D, W, H, st = ctx.D, ctx.W, ctx.H, ctx.store
    local key = W .. "x" .. H .. (ctx.show_date and "d" or "") .. (ctx.twelve and "t" or "") .. (ctx.show_battery and "b" or "") .. "|" .. tostring(ctx.font)
    local L = st.e6
    if L and L.key == key then return L end
    if st.e6s then D.free_glyphs(st.e6s); st.e6s = nil end
    local S = S_of(ctx)
    local u = S / 1236
    local mgx, mgy = floor(10 * u), floor(14 * u)
    local gp = 0.045                                   -- gap between cells, of a cell
    local row_w = W - 2 * mgx

    -- The column's words, measured first: they set the column's width.
    local samples = {}
    if ctx.show_date then
        for _, d in ipairs(E6_DAYS) do samples[#samples + 1] = d end
        for _, d in ipairs({ "28", "30", "08", "10" }) do samples[#samples + 1] = d end
        for _, d in ipairs(E6_MONTHS) do samples[#samples + 1] = d end
    end
    if ctx.twelve then samples[#samples + 1] = "AM"; samples[#samples + 1] = "PM" end
    local px = px_for(ctx, E6_FONT, E6_FB, 0.102 * S, "H", ctx.font)
    local need = 0
    if #samples > 0 then
        local f = face(ctx, "e6_probe:" .. floor(px), E6_FONT, E6_FB, px, ctx.font)
        for _, s in ipairs(samples) do need = max(need, (D.text_size(f, s))) end
    end
    if ctx.show_battery then need = max(need, 0.7 * D.text_size(face(ctx, "e6_probe:" .. floor(px), E6_FONT, E6_FB, px, ctx.font), "100%")) end
    -- cells: digit, digit, colon (x wide), digit, digit; four small gaps.
    -- The column is at least 0.34 of a cell, and at most a fifth of the row.
    local x = max(0.34 * row_w / (4.34 + 4 * gp), need / 0.92)
    x = min(x, 0.2 * row_w)
    local c = (row_w - x) / (4 + 4 * gp)
    L = { key = key, c = c, colw = x * 0.92 }
    if #samples > 0 then
        -- (shrinks only if the column hit its limit: a narrow box)
        L.f_col = fit_face(ctx, "e6_col:" .. key, E6_FONT, E6_FB, px, samples, L.colw, 0, ctx.font)
        L.cap = ink_top(ctx, L.f_col, "H")
    end

    local name = D.font_name(E6_FONT, E6_FB, ctx.font)
    local m = D.fit_digits(name, E6_FB, 1, false, c, 100000)
    local ink = max(1, m.top + m.bottom)
    local f = (H - 2 * mgy) / ink                 -- the vertical stretch
    -- stretch the ten digits once (narrow ones like 1 and 7 also widen to
    -- nearly the cell, so no wide gaps open up); the plain glyphs are freed
    local set = { glyphs = {}, owned = {} }
    for d = 0, 9 do
        local ch = tostring(d)
        local g = D.own_glyph(m, ch)
        if g then
            local sbb = D.stretch_bb(g.bb, max(g.bb:getWidth(), c * 0.96), g.bb:getHeight() * f)
            set.owned[#set.owned + 1] = sbb
            set.glyphs[ch] = { bb = sbb, t = floor(g.t * f + 0.5) }
        end
    end
    D.free_glyphs(m)
    st.e6s = set
    L.base = mgy + floor(m.top * f + 0.5)

    -- Cell centres: five cells edge to edge, or four (12 h, 1-9 o'clock) centred.
    local gap = gp * c
    local function centres(widths, x0)
        local out, xx = {}, x0
        for i, w in ipairs(widths) do out[i] = xx + w / 2; xx = xx + w + gap end
        return out
    end
    L.cx5 = centres({ c, c, x, c, c }, mgx)
    L.cx4 = centres({ c, x, c, c }, (W - (3 * c + x + 3 * gap)) / 2)

    -- Vertical: date stack above the ovals, AM/PM below; without them the
    -- ovals keep their classic 15 % margins.
    local span = H - 2 * mgy
    local pad = 0.025 * S
    local r0, r1 = mgy + 0.15 * span, H - mgy - 0.15 * span
    if ctx.show_date then
        L.pitch = L.cap * 1.3
        local ht = L.cap + 2 * L.pitch
        r0 = mgy + ht + 2 * pad
        L.date_top = mgy + pad + L.cap               -- first baseline
    end
    if ctx.twelve then
        r1 = H - mgy - L.cap - 2 * pad
        L.ampm_base = H - mgy - pad
    end
    if ctx.show_battery then
        local low = ctx.twelve and L.ampm_base - L.cap - 2 * pad or H - mgy - pad
        -- the number: smaller than AM/PM, and as wide as the column at most
        L.f_batt = fit_face(ctx, "e6_batt:" .. key, E6_FONT, E6_FB,
            px_for(ctx, E6_FONT, E6_FB, 0.07 * S, "H", ctx.font), { "100%" }, L.colw, 0, ctx.font)
        local cap = ink_top(ctx, L.f_batt, "8")
        local bh = min(0.13 * S, 0.3 * (low - r0))          -- leave room for the ovals
        L.batt = { base = low, y = low - cap - 0.6 * pad - bh, w = min(0.5 * bh, 0.7 * L.colw), h = bh }
        r1 = L.batt.y - 1.6 * pad
    end
    local oh = 0.42 * (r1 - r0)
    if ctx.show_battery then x = min(x, 0.8 * oh) end       -- (a short column: still ovals)
    L.colon = {}
    oval(L.colon, r0, r0 + oh, x)
    oval(L.colon, r1 - oh, r1, x)
    st.e6 = L
    return L
end

local function paint_lanky(bb, ctx)
    local D, t, st = ctx.D, ctx.t, ctx.store
    local L = lanky_layout(ctx)
    local set = st.e6s
    local hh, mm = ctx.logic.clock_parts(ctx.now, ctx.twelve)
    local digits, cx, col
    if #hh < 2 then
        digits, cx, col = { hh, nil, mm:sub(1, 1), mm:sub(2, 2) }, L.cx4, 2
    else
        digits, cx, col = { hh:sub(1, 1), hh:sub(2, 2), nil, mm:sub(1, 1), mm:sub(2, 2) }, L.cx5, 3
    end
    for i = 1, #cx do
        local g = digits[i] and set.glyphs[digits[i]]
        if g then
            local w, h = g.bb:getWidth(), g.bb:getHeight()
            bb:colorblitFrom(g.bb, floor(cx[i] - w / 2), L.base - g.t, 0, 0, w, h, D.BLACK)
        end
    end
    local ccx = floor(cx[col] + 0.5)
    local sp = L.colon
    for i = 1, #sp, 3 do D.rect(bb, ccx + sp[i], sp[i + 1], sp[i + 2], 1, D.BLACK) end

    local b, B = ctx.battery, L.batt
    if b then
        Battery.standing(D, bb, b, ccx, B.y, B.w, B.h, 0.0035 * S_of(ctx), D.BLACK, D.WHITE)
        D.text_baseline(bb, L.f_batt, b.pct .. "%", ccx, floor(B.base), "center", D.BLACK)
    end

    -- The date stack and AM/PM in the colon's column.
    if ctx.show_date then
        local lines = { E6_DAYS[(t.wday + 5) % 7 + 1], tostring(t.day), E6_MONTHS[t.month] }
        for i = 1, 3 do
            tracked_b(bb, ctx, L.f_col, lines[i], ccx, floor(L.date_top + (i - 1) * L.pitch + 0.5), "center", 0, D.BLACK)
        end
    end
    if ctx.twelve then
        tracked_b(bb, ctx, L.f_col, t.hour < 12 and "AM" or "PM", ccx, floor(L.ampm_base + 0.5), "center", 0, D.BLACK)
    end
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
    { id = "e6_lanky", name = "Lanky",
        file = E6_FONT, fallback = E6_FB, paint = paint_lanky },
}

-- Pure phrase functions, for tests (string key: ipairs() skips it).
faces._test = {
    fuzzy_phrase = fuzzy_phrase, headline = headline, typed_words = typed_words,
    grid_words = grid_words, grid_lit = grid_lit, part_of_day = part_of_day, deck_for = deck_for,
    roman = roman, GRID = GRID,
}

return faces
