--[[
Desk clock: the full-screen widget. It only draws and reports taps; timing and
state live in main.lua (the controller).

Screens:
  clock  - only the time, in one of the faces (+ optional date line)
  calm   - My day: the same face a little shorter, with the next item under it
  reminder - My day: the same, with the reminder's text, black and white swapped
  grid   - My day: a TRMNL picture, with the face and the line in the clock's box
  timer  - big minutes-left countdown, progress bar, small clock
  done   - "Done" after the timer ends (tap or 60 s to dismiss)
A tap shows a control strip along the bottom for a few seconds:
  [ 5 min ] [ 10 min ] [ 20 min ]      (timer running: [ +5 min ] [ Cancel ])
  ‹  face name  ›   battery 72%   ( Close clock )

Digits are drawn glyph by glyph, each centred in a fixed-width cell, so the
time never shifts sideways when a digit changes (fonts' tabular-figure
features can't be switched on from KOReader).
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local RenderText = require("ui/rendertext")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local Controls = require("deskclock_controls")
local Day = require("deskclock_day")
local logic = require("deskclock_logic")
local logger = require("logger")
local Screen = Device.screen

local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local floor, max, min = math.floor, math.max, math.min

-- ---------------------------------------------------------------- faces

-- file: optional font in <plugin>/fonts/ (open licence, downloaded separately).
-- fallback: a font KOReader ships, used until the file is installed.
-- Clock-only extras (the countdown, "Done" and the face menu use file/fallback):
-- digit_w: digit width as a part of the screen width (default: the frame);
-- row_gap: ink gap between stacked rows as a part of the height (default: the
-- frame margin); cap_file/cap_fallback: font of the date/AM-PM line (default:
-- the face's own; AM/PM beside the time uses it too); cap_upper: that line in
-- capitals; jitter: hand-lettered baseline (each digit sits a little up or
-- down, always the same way).
-- battery: how the battery is drawn (see deskclock_battery); corner: in the top
-- right corner, not beside the date;
-- margin, height_cap: the side margin (of the width) and the height cap (of the
-- height) of the single-line layout (0.07 and 0.40 when not set); date_scale:
-- the date line's size as a multiple of tier 2 (1 when not set).
local FACES = {
    { id = "classic", name = "Classic", file = "Inter-Medium.ttf", fallback = "NotoSans-Regular.ttf", layout = "single", sep = "none",
        battery = "line", corner = true },
    { id = "classic_big", name = "Classic Big", file = "Inter-Medium.ttf", fallback = "NotoSans-Regular.ttf", layout = "single", sep = "none",
        battery = "line", corner = true, margin = 0.03, height_cap = 0.60, date_scale = 2.0 },
    { id = "classic_stack", name = "Classic Stacked", file = "Inter-Medium.ttf", fallback = "NotoSans-Regular.ttf", layout = "stacked", sep = "none",
        battery = "line" },
    { id = "serif", name = "Serif", file = "Fraunces-SemiBold.ttf", fallback = "NotoSerif-Regular.ttf", layout = "stacked", sep = "bar",
        row_gap = 0.075, cap_file = "InstrumentSerif-Regular.ttf", cap_fallback = "NotoSerif-Regular.ttf", battery = "hair" },
    { id = "bold", name = "Bold", file = "Inter-Black.ttf", fallback = "NotoSans-Bold.ttf", layout = "stacked", sep = "rule",
        row_gap = 0.07, cap_file = "Inter-Medium.ttf", cap_fallback = "NotoSans-Regular.ttf", cap_upper = true, battery = "heavy" },
    { id = "hand", name = "Handwritten", file = "Caveat-Medium.ttf", fallback = "NotoSans-Regular.ttf", layout = "stacked", sep = "none",
        jitter = true, battery = "pen" },
    -- Kaushan's small capitals read wrongly ("PM" as "PN"): date and AM/PM in Inter.
    { id = "callig", name = "Calligraphy", file = "KaushanScript-Regular.ttf", fallback = "NotoSerif-BoldItalic.ttf", layout = "stacked", sep = "none",
        row_gap = 0.08, cap_file = "Inter-Medium.ttf", cap_fallback = "NotoSans-Regular.ttf", cap_upper = true, battery = "line" },
    -- Alignment variants of the stacked faces (align: left, right, stagger, corners).
    { id = "serif_left", name = "Serif Left", file = "Fraunces-SemiBold.ttf", fallback = "NotoSerif-Regular.ttf", layout = "stacked", sep = "bar", align = "left",
        digit_w = 0.78, row_gap = 0.075, cap_file = "InstrumentSerif-Regular.ttf", cap_fallback = "NotoSerif-Regular.ttf", battery = "hair" },
    { id = "callig_right", name = "Calligraphy Right", file = "KaushanScript-Regular.ttf", fallback = "NotoSerif-BoldItalic.ttf", layout = "stacked", sep = "none", align = "right",
        digit_w = 0.78, row_gap = 0.08, cap_file = "Inter-Medium.ttf", cap_fallback = "NotoSans-Regular.ttf", cap_upper = true, battery = "line" },
    { id = "hand_stagger", name = "Handwritten Staggered", file = "Caveat-Medium.ttf", fallback = "NotoSans-Regular.ttf", layout = "stacked", sep = "none", align = "stagger",
        digit_w = 0.72, row_gap = 0.03, jitter = true, battery = "pen" },
    { id = "bold_corners", name = "Bold Corners", file = "Inter-Black.ttf", fallback = "NotoSans-Bold.ttf", layout = "stacked", sep = "none", align = "corners",
        digit_w = 0.70, cap_file = "Inter-Medium.ttf", cap_fallback = "NotoSans-Regular.ttf", cap_upper = true, battery = "heavy" },
    { id = "words", name = "Words", file = "DancingScript-SemiBold.ttf", fallback = "NotoSerif-Italic.ttf", layout = "words",
        battery = "pen", corner = true },
}
-- More faces live in family modules (see deskclock_faces_*.lua): each returns
-- a list of face defs with a paint(bb, ctx) function. A module that fails to
-- load is skipped, so one broken face can't stop the clock.
local FAMILIES = {
    { module = "deskclock_faces_dials", name = "Dials" },
    { module = "deskclock_faces_type", name = "Type" },
    { module = "deskclock_faces_ambient", name = "Ambient" },
}
for _, fam in ipairs(FACES) do fam.family = fam.family or "Digits" end
for _, fam in ipairs(FAMILIES) do
    local ok, list = pcall(require, fam.module)
    if ok and type(list) == "table" then
        for _, f in ipairs(list) do
            if type(f) == "table" and f.id and type(f.paint) == "function" then
                f.family = f.family or fam.name
                f.layout = "module"
                FACES[#FACES + 1] = f
            end
        end
    else
        logger.warn("deskclock: face module not loaded:", fam.module, list)
    end
end
local FACE_BY_ID = {}
for i, f in ipairs(FACES) do f.index = i; FACE_BY_ID[f.id] = f end

local D = require("deskclock_draw")
local Battery = require("deskclock_battery")
local PROBE = D.PROBE
local path_to_font_name, get_face, own_glyph, free_glyphs = D.path_to_font_name, D.get_face, D.own_glyph, D.free_glyphs
local fit_digits, draw_cells, baseline_for, fit_text, draw_text, outline =
    D.fit_digits, D.draw_cells, D.baseline_for, D.fit_text, D.draw_text, D.outline
local function font_name(face_def, override) return D.font_name(face_def.file, face_def.fallback, override) end

-- ---------------------------------------------------------------- clock layout helpers

local SEP = "  \194\183  "          -- between the date and AM/PM
-- Hand-lettered baseline: a fixed nudge per digit value 0..9, in units of
-- JIT_F x the digit ink height (positive = down). The same digit always sits
-- the same way, so it adds no per-minute churn.
local JIT = { [0] = 0, 2, -1, 1, -2, 1, -1, 2, -1, 0 }
local JIT_F = 0.012

-- A glyph from the font itself (nil if the font lacks it: KOReader would
-- borrow it from a fallback font, whose metrics would mislead the sizing).
local function font_glyph(face, code)
    local ok, has = pcall(function() return face.ftsize:hasGlyph(code) end)
    if ok and not has then return nil end
    local ok2, g = pcall(RenderText.getGlyph, RenderText, face, code)
    if ok2 and g and g.bb and g.t and g.t > 0 then return g end
    return nil
end

-- Width of the ink of one digit glyph (the cell width if it has none).
local function ink_w(m, ch)
    local g = own_glyph(m, ch)
    return g and g.bb:getWidth() or m.cell
end

-- Gap between a digit's ink and the side of its cell.
local function inset(m, ch)
    return (m.cell - ink_w(m, ch)) / 2
end

-- draw_cells with two extras: colon_dy moves the ':' (optical centring), and
-- jit (px per JIT unit) nudges each digit by its value. Same cells as draw_cells.
local function draw_row(bb, m, text, cx, baseline, colon_dy, jit)
    local x = cx - D.cells_width(m, text) / 2
    for i = 1, #text do
        local ch = text:sub(i, i)
        local cell = (ch == ":") and m.colon_cell or m.cell
        local g = own_glyph(m, ch)
        if g then
            local gw, gh = g.bb:getWidth(), g.bb:getHeight()
            local dy = 0
            if ch == ":" then dy = colon_dy or 0
            elseif jit then dy = (JIT[tonumber(ch) or 0] or 0) * jit end
            bb:colorblitFrom(g.bb, floor(x + (cell - gw) / 2), floor(baseline - g.t + dy), 0, 0, gw, gh, BLACK)
        end
        x = x + cell + m.gap
    end
end

-- Ink that an italic/script glyph hangs past its advance at the aligned edge
-- of `s` (right: last glyph, left: first), so the ink, not the advance,
-- lines up with the frame. 0 for centred text or unknown metrics.
local function edge_overhang(face, s, align)
    if align ~= "left" and align ~= "right" then return 0 end
    local ch = (align == "right") and s:sub(-1) or s:sub(1, 1)
    local g = font_glyph(face, ch:byte())
    if not g then return 0 end
    local w, l = g.bb:getWidth(), g.l or 0
    local oh
    if align == "right" then
        local adv = g.ax or g.r
        if not adv then return 0 end
        oh = l + w - adv
    else
        oh = -l
    end
    return max(0, min(oh, w / 2))
end

-- Text sizes come from S = min(W, H) of the area the face draws in, never from
-- the height alone: a desk clock is read from arm's length, and landscape must
-- not make the small text smaller than upright. Tier 2 (date, AM/PM): cap
-- height 4.5 % of S, or x-height 3.8 % of S for mixed case (about 2-3 mm on
-- a 6" screen read at 70 cm is too small to glance at).
local T2_CAP, T2_X = 0.045, 0.038
-- AM/PM beside the digits: about a third of the digit height where it fits,
-- never under a fifth (the digits shrink a little first) nor under tier 2.
local AMPM_F, AMPM_MIN = 0.32, 0.20

-- A face of font `name` whose "H" ink (or "x" ink when x_height) is at least
-- px tall: sized from a probe, then nudged up, because rounding at small
-- sizes can leave it a pixel under the floor. Returns face, size (nil if the
-- font lacks the letter).
local function ink_face(name, fb, px, x_height)
    local code = x_height and 120 or 72
    local g = font_glyph(get_face(name, PROBE, fb), code)
    if not g then return nil end
    local size = max(8, math.ceil(PROBE * px / g.t))
    local face = get_face(name, size, fb)
    for _ = 1, 4 do
        local h = font_glyph(face, code)
        if not h or h.t >= px then break end
        size = size + max(1, floor(size * 0.02))
        face = get_face(name, size, fb)
    end
    return face, size
end

-- Font of the date and AM/PM: the face's cap_file, else its own.
local function info_font(face_def, override)
    local file, cfb = face_def.file, face_def.fallback
    if face_def.cap_file then file, cfb = face_def.cap_file, face_def.cap_fallback or cfb end
    return D.font_name(file, cfb, override), cfb
end

-- The info line under the digits (the date; Words adds AM/PM, having no
-- digits to put it beside): tier 2 of S, smaller only if it would not fit
-- maxw. Sets L.f_info, L.info_upper, L.cap_h, L.info_desc.
local function info_setup(L, face_def, override, S, maxw, show_date, with_ampm, scale)
    local cname, cfb = info_font(face_def, override)
    local upper = face_def.cap_upper and true or false
    local sample = (show_date and with_ampm and ("Wed 30 Sep" .. SEP .. "PM")) or (show_date and "Wed 30 Sep") or "PM"
    if upper then sample = sample:upper() end
    local face, size = ink_face(cname, cfb, (upper and T2_CAP or T2_X) * S * (scale or face_def.date_scale or 1), not upper)
    if face then
        local tw = D.text_size(face, sample)
        if tw > maxw then face = get_face(cname, max(8, floor(size * maxw / tw)), cfb) end
    else
        face = fit_text(cname, { sample }, maxw, S * 0.07, cfb)
    end
    local hgt, asc = face.ftsize:getHeightAndAscender()
    local hg = font_glyph(face, 72)
    L.f_info, L.info_upper = face, upper
    L.cap_h = hg and hg.t or floor(asc * 0.75)
    L.info_desc = upper and 0 or max(0, hgt - asc)
end

-- AM/PM beside the digits, in the info font, capitals, cap height `cap`
-- (measured). Returns face, measured cap height, width of the wider of the two.
local function ampm_face(face_def, override, cap)
    local cname, cfb = info_font(face_def, override)
    local f = ink_face(cname, cfb, cap) or fit_text(cname, { "PM" }, cap * 4, cap * 1.4, cfb)
    local hg = font_glyph(f, 72)
    -- (+ the ink a slanted "M" hangs past its advance)
    local w = max(D.text_size(f, "AM"), D.text_size(f, "PM")) + edge_overhang(f, "M", "right")
    return f, hg and hg.t or cap, w
end

-- Space between the digit ink and AM/PM.
local AMPM_GAP = 0.45
local function ampm_gap(cap)
    return floor(AMPM_GAP * cap)
end

-- ---------------------------------------------------------------- widget

local ClockScreen = InputContainer:extend{
    name = "DeskClockScreen",
    covers_fullscreen = true,
    -- SimpleUI closes its Home screen under any full-screen window and opens
    -- it again when that window closes, so leaving the clock flashed the
    -- library first. This flag (SimpleUI's own opt-out) keeps Home alive
    -- underneath, so closing the clock goes straight back to it.
    _sui_keep_homescreen = true,
    stop_events_propagation = true,   -- swipes etc. must not reach the reader/FM
    controller = nil,                 -- main.lua controller (required)
}
ClockScreen.FACES = FACES
ClockScreen.FACE_BY_ID = FACE_BY_ID

-- For menus: a face at `size` showing a face's own font, or a font file path
-- from KOReader's font list. nil if it can't be loaded (menu uses its font).
function ClockScreen.menuFaceFor(face_def, size)
    local ok, f = pcall(Font.getFace, Font, font_name(face_def), size)
    return ok and f or nil
end

function ClockScreen.menuFaceForPath(path, size)
    local ok, f = pcall(Font.getFace, Font, path_to_font_name(path), size)
    return ok and f or nil
end

function ClockScreen:init()
    self.inverted = false
    self.cache = {}
    self.buttons = {}
    self:setSize(Screen:getWidth(), Screen:getHeight())
end

-- Everything that depends on the screen size. Works in portrait and
-- landscape: the clock takes the orientation KOReader is in.
function ClockScreen:setSize(W, H)
    self.W, self.H = W, H
    self.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }
    self.strip_y = Controls.top(W, H)
    self.btn_faces = nil
    local pf = get_face("cfont", PROBE)
    local lh = pf.ftsize:getHeightAndAscender()
    local function ui_face(font, px) return get_face(font, max(8, floor(PROBE * px / lh))) end
    local S = min(W, H)
    self.f_button = ui_face("tfont", S * 0.046)   -- the control strip: the same size upright
    self.f_arrow = ui_face("tfont", S * 0.085)
    self.f_note = ui_face("cfont", S * 0.04)
    -- "tap to dismiss": a hint (tier 3, cap 3 % of S); the wall clock under
    -- the countdown: tier 2 and a little more (see T2_CAP).
    self.f_label = ink_face("cfont", nil, S * 0.032) or ui_face("cfont", S * 0.05)
    self.f_clock_small = ink_face("cfont", nil, S * 0.05) or ui_face("cfont", S * 0.07)
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = Geom:new{ x = 0, y = 0, w = W, h = H } } },
    }
end

-- Layout for the current face + options, computed once and cached. area: the
-- part of the screen the face gets, { w, h } (default: all of it).
function ClockScreen:layout(face_def, show_date, override, area)
    local area_w, area_h = area and area.w or self.W, area and area.h or self.H
    local twelve = self.controller and self.controller:twelveHour() or false
    -- (only whether the battery shows: its charge must not lay everything out again)
    local battery = self.controller and self.controller:showBattery() or false
    local key = face_def.id .. (show_date and "d" or "") .. (battery and "b" or "") .. (twelve and "t" or "") .. area_w .. "x" .. area_h .. "|" .. (override or "")
    local L = self.cache[key]
    if L then return L end
    -- Only one layout at a time: free the big glyphs of the previous one.
    self:clearCache()
    local W, H = self.W, self.H
    local name = font_name(face_def, override)
    local fb = face_def.fallback
    L = { name = name, W = area_w, H = area_h }
    local layout = face_def.layout
    L.layout = layout
    if layout == "module" then
        L.store = {}            -- the face's own cache (faces, sizes, glyphs)
        L.override = override
    else
        self:clockLayout(L, face_def, name, fb, override, show_date, twelve, battery)
    end
    -- Timer screen: two digit cells that fit inside the ring, "Done" in the face font.
    local S = self:ringSize()
    L.tm = fit_digits(name, fb, 2, false, S * 0.56, S * 0.34)
    L.f_done = fit_text(name, { "Done" }, W * 0.70, H * 0.22, fb)
    L.f_phase = fit_text(name, { "LONG BREAK", "POMODORO" }, W * 0.80, min(W, H) * 0.10, fb)
    -- paused: one size for every phase, so the widest sets it
    L.f_paused = fit_text(name, { "LONG BREAK" .. SEP .. "PAUSED" }, W * 0.90, min(W, H) * 0.10, fb)
    self.cache[key] = L
    return L
end

--[[
Clock layout of the Digits faces. One frame: margin M = 7 % of the width on
every side. The date line sits G = 5 % of S under the lowest digit ink, on the
face's alignment axis; digits + date line are centred as one group, lifted 1 %
above the middle. Words and Bold Corners pin the date line to the bottom of
the frame instead.
In 12-hour mode AM/PM belongs to the time, not the date line: after the
minutes on Classic (baseline-aligned), beside the hour row on the stacked
faces (top-aligned with the digit ink, on the open side). Words has no digits
and keeps it on its line. It is about a third of the digit height where there
is room beside the widest hour ("10".."12"), never under tier 2; if even that
does not fit, the digits shrink.
Every position depends only on the layout key (face, date, 12h, font), so
nothing moves from minute to minute: rows use the ink box of all ten digits.
(The hour row and AM/PM may move on the hour.)
The battery stands beside the date (in its place with the date off), or on
Classic and Words in the top right corner, which the digits then keep clear of.
]]
function ClockScreen:clockLayout(L, face_def, name, fb, override, show_date, twelve, battery)
    local W, H = L.W, L.H
    local S = min(W, H)
    local M = floor(W * 0.07)
    local G = S * 0.05
    local fw = W - 2 * M
    local mid = H / 2 - H * 0.01
    local a = face_def.align
    local words = face_def.layout == "words"
    local corner = battery and face_def.corner
    local beside = battery and not corner
    local strip = show_date or beside or (words and twelve)
    L.M, L.align = M, a
    -- The battery in the font of the date line T (the heavy one in the digits' own).
    local function battery_part(T)
        local f = face_def.battery == "heavy" and ink_face(name, fb, T.cap_h) or nil
        return Battery.new(D, { face = f or T.f_info, style = face_def.battery, font = override, cap = not f and T.cap_h or nil })
    end
    local top, info_h, desc = M, 0, 0
    if strip then
        local maxw = fw
        for _ = 1, 4 do
            info_setup(L, face_def, override, S, maxw, show_date or beside, words and twelve)
            if not beside then break end
            L.battery = battery_part(L)
            L.battery_gap = show_date and L.cap_h or 0
            local date = L.info_upper and "WED 30 SEP" or "Wed 30 Sep"
            local dw = D.text_size(L.f_info, date)
            local w = (show_date and dw or 0) + L.battery_gap + L.battery.maxw
            if w <= fw then break end
            maxw = dw * fw / w * 0.98                      -- both smaller, to fit one line
        end
        L.show_date, L.info_ampm = show_date, words and twelve
        info_h, desc = G + L.cap_h, L.info_desc
        if a == nil then L.info_x, L.info_align = W / 2, "center"
        elseif a == "left" then L.info_x, L.info_align = M, "left"
        else L.info_x, L.info_align = W - M, "right" end
    end
    if corner then
        local T = {}
        info_setup(T, face_def, override, S, fw, true, false, 1)
        L.battery, L.battery_x, L.battery_base = battery_part(T), W - M, floor(M + T.cap_h)
        if not words then top = M + T.cap_h + G end
    end
    -- height left for the digits
    local avail = H - top - M - info_h - desc
    -- top of a group of height h, centred (lifted) and kept inside the frame
    local function group_top(h)
        return max(top, min(mid - h / 2, H - M - desc - h))
    end
    local t2 = T2_CAP * S

    if face_def.layout == "single" then
        -- HH:MM on one line (+ AM/PM). The colon is narrow and optically
        -- centred, so fit to a little more than the frame, then shrink until
        -- "00:00" (and AM/PM) fits. Up to 40 % of the height: in landscape the
        -- width is the limit, not a fixed share of the height. A face's margin
        -- and height_cap widen the frame and raise the cap.
        local Ms = face_def.margin and floor(W * face_def.margin) or M
        local fws = W - 2 * Ms
        local hcap = min(H * (face_def.height_cap or 0.40), H - top - Ms - info_h - desc)
        local m, wtry = nil, fws * 1.06
        for i = 1, 8 do
            m = fit_digits(name, fb, 4, true, wtry, hcap)
            local cg = own_glyph(m, ":")
            m.colon_cell = floor((cg and cg.bb:getWidth() or m.cell * 0.25) + 0.20 * m.cell)
            local w = D.cells_width(m, "00:00")
            if twelve then
                local f, cap, aw = ampm_face(face_def, override, max(t2, AMPM_F * m.top))
                L.f_ampm, L.ampm_cap, L.ampm_w, L.ampm_gap = f, cap, aw, ampm_gap(cap)
                w = w + L.ampm_gap + aw
            end
            if w <= fws or i == 8 then break end
            free_glyphs(m)
            wtry = wtry * fws / w * 0.99
        end
        L.m = m
        local cg = own_glyph(m, ":")
        L.colon_dy = cg and ((cg.t - cg.bb:getHeight() / 2) - (m.top - m.bottom) / 2) or 0
        local ink = m.top + m.bottom
        local y0 = max(top, min(mid - (ink + info_h) / 2, H - Ms - desc - (ink + info_h)))
        L.base1 = floor(y0 + m.top)
        L.info_base = floor(y0 + ink + info_h)
    elseif face_def.layout == "stacked" then
        local dw = face_def.digit_w and W * face_def.digit_w or fw
        local bottom = strip and (H - M - L.cap_h - G) or (H - M)   -- corners
        local gap = face_def.row_gap and H * face_def.row_gap or M
        local function fit_rows(w)
            if a == "corners" then
                -- hours top-left, minutes bottom-right, date line pinned under them
                return fit_digits(name, fb, 2, false, w, (bottom - M - H * 0.08) / 2)
            end
            local row_h = (avail - gap) / 2
            -- the jitter reaches 2 units above and below the ink box
            if face_def.jitter then row_h = row_h / (1 + 4 * JIT_F) end
            return fit_digits(name, fb, 2, false, w, row_h)
        end
        local m
        for i = 1, 5 do
            m = fit_rows(dw)
            if not twelve then break end
            -- AM/PM beside the widest hour row: as big as the room left in
            -- the frame allows, up to AMPM_F of the digit height, at least tier 2.
            local hour = 0
            for _, hh in ipairs({ "10", "11", "12" }) do
                hour = max(hour, D.cells_width(m, hh) - inset(m, hh:sub(1, 1)) - inset(m, hh:sub(-1)))
            end
            local f, cap, aw = ampm_face(face_def, override, t2)
            -- a cap height c takes c x per of the width (AM/PM and its gap)
            local per = aw / cap + AMPM_GAP
            local c_min = max(t2, AMPM_MIN * m.top)
            local room = fw - hour
            if room >= c_min * per or i == 5 then
                local want = max(t2, min(AMPM_F * m.top, room / per * 0.97))
                if want > cap * 1.03 then f, cap, aw = ampm_face(face_def, override, want) end
                L.f_ampm, L.ampm_cap, L.ampm_w, L.ampm_gap = f, cap, aw, ampm_gap(cap)
                break
            end
            -- Shrink the digits by r: the hour takes hour x r, AM/PM at least
            -- max(t2, AMPM_MIN x top x r) x per. (From the width the digits
            -- have now: they may be held by the height.)
            local a_min = AMPM_MIN * m.top * per
            local r = fw / (hour + a_min)
            if a_min * r < t2 * per then r = (fw - t2 * per) / hour end
            dw = D.cells_width(m, "00") * r * 0.99
            free_glyphs(m)
        end
        L.m = m
        if a == "corners" then
            L.base1 = floor(M + m.top)
            L.base2 = floor(bottom - m.bottom)
            L.info_base = H - M
        else
            local j2 = 0
            if face_def.jitter then
                L.jit = JIT_F * (m.top + m.bottom)
                j2 = 2 * L.jit
            end
            local et, eb = m.top + j2, m.bottom + j2
            local ink = et + eb
            local group = 2 * ink + gap + info_h
            local y0 = group_top(group)
            L.base1 = floor(y0 + et)
            L.base2 = floor(y0 + ink + gap + et)
            L.sep_y = y0 + ink + gap / 2
            L.info_base = floor(y0 + group)
        end
        -- Minutes rows flush to a side use one inset for every minute (the
        -- smallest of the digits that can stand at that edge: the widest ink
        -- touches the frame), so the row never shifts when a digit changes.
        local edge = (a == "left") and "012345" or "0123456789"
        L.inset0 = math.huge
        for i = 1, #edge do L.inset0 = min(L.inset0, inset(m, edge:sub(i, i))) end
        -- (The corners layout sets no sep_y: a separator needs one.)
        local sep = L.sep_y and face_def.sep or nil
        if sep == "bar" then
            -- hairline rule, centred (or from the left edge of the ink)
            local w, t = floor(0.72 * m.cell), max(4, floor(0.012 * m.cell))
            local x = (a == "left") and M or floor(W / 2 - w / 2)
            L.sep_rect = { x, floor(L.sep_y - t / 2), w, t }
        elseif sep == "rule" then
            -- a short bar, one digit cell wide: a rule across both digits
            -- made "9 / 45" read like a fraction
            local w, t = floor(m.cell), max(10, floor(0.028 * m.cell))
            L.sep_rect = { floor(W / 2 - w / 2), floor(L.sep_y - t / 2), w, t }
        end
    else -- words
        -- 2-3 lines ("eleven / forty / seven"). The minute lines share one
        -- size for the whole day (the widest minute line fits the frame); the
        -- hour line uses it too unless its word is wider (24 h "twenty-three").
        -- Fixed line slots: line i is centred at cy + (i - 1.75) x pitch, so
        -- the hour line never moves within the hour.
        L.word_name, L.word_fb = name, fb
        local bottom = strip and (H - M - L.cap_h - G) or (H - M)
        L.word_fw = fw
        local pf = get_face(name, PROBE, fb)
        local lh = pf.ftsize:getHeightAndAscender()
        local widest, hour, seen = 1, 1, {}
        for _, h24 in ipairs({ false, true }) do
            for mm = 0, 59 do
                local lines = logic.word_lines(os.time{ year = 2026, month = 1, day = 1, hour = corner and mm % 24 or 1, min = mm }, h24)
                if corner then hour = max(hour, D.text_size(pf, lines[1])) end
                for i = 2, #lines do
                    if not seen[lines[i]] then
                        seen[lines[i]] = true
                        widest = max(widest, D.text_size(pf, lines[i]))
                    end
                end
            end
        end
        -- line 3 reaches 1.25 pitch + half a line below cy: 3.05 line heights
        local s = min(fw / widest, (bottom - top) / (3.05 * lh))
        if corner then
            -- the widest hour would touch the battery: start under it
            local y = (top + bottom) / 2 - (0.75 * 0.82 + 0.42) * s * lh
            if y < L.battery_base + G / 2 and (W + min(fw, hour * s)) / 2 > W - M - L.battery.maxw - G then
                top = L.battery_base + G / 2
                s = min(fw / widest, (bottom - top) / (3.05 * lh))
            end
        end
        L.word_cy = (top + bottom) / 2
        L.word_size = max(12, floor(PROBE * s * 0.98))
        L.word_face = get_face(name, L.word_size, fb)
        L.word_pitch = L.word_face.ftsize:getHeightAndAscender() * 0.82
        L.word_faces = {}
        L.info_x, L.info_align, L.info_base = W / 2, "center", H - M
    end
end

-- area: where the face goes (default: the whole screen). A face draws from the
-- top left corner, so anywhere else it gets a bitmap of its own first. Not
-- bb:viewport(): KOReader fills a rectangle as wide as a viewport over whole
-- screen rows, and so past the end of the screen's memory. box: the clock's
-- box in a TRMNL picture; a dark face is dark in there only.
function ClockScreen:paintClock(bb, L, face_def, now, area, box)
    if not area or (area.x == 0 and area.y == 0 and area.w == self.W and not box) then
        -- A dark face is dark all over, also under its own part.
        if area and face_def.dark then bb:paintRect(0, area.h, self.W, self.H - area.h, BLACK) end
        return self:paintFace(bb, L, face_def, now)
    end
    local part = Blitbuffer.new(area.w, area.h, Blitbuffer.TYPE_BB8)
    part:fill(WHITE)
    local ok, err = pcall(self.paintFace, self, part, L, face_def, now)
    if ok then
        box = box or { x = 0, y = 0, w = self.W, h = self.H }
        if face_def.dark then bb:paintRect(box.x, box.y, box.w, box.h, BLACK) end
        bb:blitFrom(part, area.x, area.y, 0, 0, area.w, area.h)
    end
    part:free()
    if not ok then error(err, 0) end
end

function ClockScreen:paintFace(bb, L, face_def, now)
    local W, H = L.W, L.H
    if L.layout == "module" then
        local c = self.controller
        local ctx = {
            D = D, logic = logic, W = W, H = H,
            now = now, t = os.date("*t", now),
            twelve = c:twelveHour(), show_date = c:showDate(),
            font = L.override, store = L.store, loc = c:location(),
            -- leave room for the battery; its charge (nil: unknown, draw nothing)
            show_battery = c:showBattery(), battery = c:showBattery() and c:battery() or nil,
            -- functions a face may call; nil results mean "unknown"
            reading = c.reading,   -- (now) -> { percent, streak }
            weather = c.weather,   -- (now) -> temperature, kind
        }
        local ok, err = pcall(face_def.paint, bb, ctx)
        if not ok then
            -- A face bug must not blank the clock: log it, show plain digits.
            logger.err("deskclock: face", face_def.id, "failed:", err)
            bb:paintRect(0, 0, W, H, WHITE)
            L.err_face = L.err_face or fit_text("cfont", { "00:00 PM" }, W * 0.8, H * 0.2)
            draw_text(bb, L.err_face, self:smallClock(now), W / 2, H / 2)
        end
        return
    end
    local twelve = self.controller:twelveHour()
    local ampm = twelve and L.f_ampm and logic.ampm(now)
    if L.layout == "single" then
        local hh, mm = logic.clock_parts(now, twelve)
        local text = hh .. ":" .. mm
        if ampm then
            -- "9:45 PM" centred as a group (the wider of AM/PM, so the
            -- digits don't shift at noon), AM/PM on the digits' baseline
            local tw = D.cells_width(L.m, text)
            local x0 = W / 2 - (tw + L.ampm_gap + L.ampm_w) / 2
            draw_row(bb, L.m, text, x0 + tw / 2, L.base1, L.colon_dy)
            D.text_baseline(bb, L.f_ampm, ampm, x0 + tw + L.ampm_gap, L.base1, "left")
        else
            draw_row(bb, L.m, text, W / 2, L.base1, L.colon_dy)
        end
    elseif L.layout == "stacked" then
        local hh, mm = logic.clock_parts(now, twelve)
        local m, a, M = L.m, L.align, L.M
        local w1, w2 = D.cells_width(m, hh), D.cells_width(m, mm)
        -- Hour row (changes at most once an hour): flush the ink, not the
        -- cell, so a narrow "1" leaves no gap; centred faces centre the ink.
        local x1
        if a == "left" or a == "stagger" or a == "corners" then x1 = M - inset(m, hh:sub(1, 1)) + w1 / 2
        elseif a == "right" then x1 = W - M + inset(m, hh:sub(-1)) - w1 / 2
        else x1 = W / 2 + (ink_w(m, hh:sub(1, 1)) - ink_w(m, hh:sub(-1))) / 4 end
        if ampm then
            -- AM/PM on the open side of the hour, its capitals' top on the
            -- digits' ink top. A centred two-digit hour moves left just
            -- enough to make room (layout made sure there is).
            local ab = floor(L.base1 - m.top + L.ampm_cap)
            local ink_l = x1 - w1 / 2 + inset(m, hh:sub(1, 1))
            local ink_r = x1 + w1 / 2 - inset(m, hh:sub(-1))
            if a == "right" then
                D.text_baseline(bb, L.f_ampm, ampm, ink_l - L.ampm_gap, ab, "right")
            else
                local over = (a == nil) and max(0, ink_r + L.ampm_gap + L.ampm_w - (W - M)) or 0
                x1, ink_r = x1 - over, ink_r - over
                D.text_baseline(bb, L.f_ampm, ampm, ink_r + L.ampm_gap, ab, "left")
            end
        end
        -- Minutes row: fixed position (see inset0).
        local x2 = W / 2
        if a == "left" then x2 = M - L.inset0 + w2 / 2
        elseif a then x2 = W - M + L.inset0 - w2 / 2 end
        draw_row(bb, m, hh, x1, L.base1, nil, L.jit)
        draw_row(bb, m, mm, x2, L.base2, nil, L.jit)
        local r = L.sep_rect
        if r then bb:paintRect(r[1], r[2], r[3], r[4], BLACK) end
    else
        local lines = logic.word_lines(now, not twelve)
        for i, line in ipairs(lines) do
            local face = (i == 1) and self:wordFace(L, line) or L.word_face
            draw_text(bb, face, line, W / 2, L.word_cy + (i - 1.75) * L.word_pitch)
        end
    end
    local b = L.battery and self.controller:battery()
    if b and L.battery_x then
        Battery.draw(bb, L.battery, b, L.battery_x, L.battery_base, "right")
        b = nil
    end
    if L.f_info then
        local s = L.show_date and logic.short_date_text(now) or nil
        if L.info_ampm then s = s and (s .. SEP .. logic.ampm(now)) or logic.ampm(now) end
        if b then                                          -- the date and the battery as one group
            if s and L.info_upper then s = s:upper() end
            local dw = s and D.text_size(L.f_info, s) + L.battery_gap or 0
            local w = dw + Battery.width(L.battery, b)
            local x = L.info_x - (L.info_align == "right" and w or L.info_align == "center" and w / 2 or 0)
            if s then D.text_baseline(bb, L.f_info, s, x, L.info_base, "left") end
            Battery.draw(bb, L.battery, b, x + dw, L.info_base, "left")
            return
        end
        if not s then return end                           -- the battery's line, and no reading
        if L.info_upper then s = s:upper() end
        local oh = edge_overhang(L.f_info, s, L.info_align)
        local x = L.info_x + ((L.info_align == "right") and -oh or oh)
        D.text_baseline(bb, L.f_info, s, x, L.info_base, L.info_align)
    end
end

-- My day's line under the face: "Run 6:10" (the time in grey), a reminder's
-- text, or nothing. It shrinks to fit. area: where it goes (see Day.areas);
-- dark: the face is white on black.
function ClockScreen:paintLine(bb, area, label, time, dark)
    if not (area and label) then return end
    if area.side then return self:paintBeside(bb, area, label, time, dark) end
    local W = area.w
    -- no taller than its area allows: in a low box (a quarter of a TRMNL grid) that is less
    local px, maxw = min(0.085 * min(self.W, self.H), 0.85 * area.h), W * 0.90
    local face, gap, lw, tw
    for _ = 1, 4 do
        face = D.face("Inter-Medium.ttf", "NotoSans-Regular.ttf", px)
        gap = time and px * 0.33 or 0
        lw, tw = D.text_size(face, label), time and D.text_size(face, time) or 0
        local w = lw + gap + tw
        if w <= maxw then break end
        px = px * maxw / w * 0.98
    end
    -- a little nearer to the face than to the edge
    local x, y = area.x + W / 2 - (lw + gap + tw) / 2, area.y + area.h * (area.y > 0 and 0.4625 or 0.5375)
    D.text(bb, face, label, x, y, "left", dark and WHITE or BLACK)
    if time then D.text(bb, face, time, x + lw + gap, y, "left", D.grey(dark and 0.27 or 0.62)) end
end

-- The same in the half beside the face: large, over a few lines, the time (in
-- grey) on its own line under them.
function ClockScreen:paintBeside(bb, area, label, time, dark)
    local px, maxw, maxh = 0.15 * area.w, area.w * 0.84, area.h * 0.80
    local face, lines, lh
    for _ = 1, 12 do
        face = D.face("Inter-Medium.ttf", "NotoSans-Regular.ttf", px)
        lines = logic.wrap(label, maxw, function(s) return (D.text_size(face, s)) end)
        lh = px * 1.12
        if lines and (#lines + (time and 1 or 0)) * lh <= maxh then break end
        px = px * 0.87
    end
    lines = lines or { label }
    local n = #lines + (time and 1 or 0)
    local x, y = area.x + area.w / 2, area.y + area.h / 2 - (n - 1) / 2 * lh
    for i, s in ipairs(lines) do D.text(bb, face, s, x, y + (i - 1) * lh, "center", dark and WHITE or BLACK) end
    if time then D.text(bb, face, time, x, y + (n - 1) * lh, "center", D.grey(dark and 0.27 or 0.62)) end
end

-- Face for the hour line of the Words face: the shared word size, or smaller
-- if this hour's word is wider than the frame. Cached per word.
function ClockScreen:wordFace(L, word)
    local f = L.word_faces[word]
    if f then return f end
    local pf = get_face(L.word_name, PROBE, L.word_fb)
    local w = D.text_size(pf, word)
    local size = min(L.word_size, max(12, floor(PROBE * L.word_fw / max(1, w) * 0.98)))
    f = (size == L.word_size) and L.word_face or get_face(L.word_name, size, L.word_fb)
    L.word_faces[word] = f
    return f
end

function ClockScreen:smallClock(now)
    local twelve = self.controller:twelveHour()
    local hh, mm = logic.clock_parts(now, twelve)
    return hh .. ":" .. mm .. (twelve and (" " .. logic.ampm(now)) or "")
end

--[[
Countdown: a ring of ticks, one per minute of the timer (or focus phase),
starting at 12 o'clock and running clockwise. Used-up minutes shrink to small
grey dots, so the ring keeps its shape; each minute one tick changes. The
minutes left sit inside in the face's font (grey while paused). Under the
ring: the phase word in focus mode ("FOCUS · PAUSED" while paused), the wall
clock for a plain timer. Both are sized from min(W, H), like the faces. Breaks
are drawn inverted (see paintUnsafe), so they read as a break at a glance.
]]
-- Size the countdown ring is drawn for: the width in portrait; in landscape
-- the height limits it, so the ring and the word under it stay on screen.
function ClockScreen:ringSize()
    return min(self.W, self.H * 0.825)
end

function ClockScreen:paintTimer(bb, L, now)
    local W, H, c = self.W, self.H, self.controller
    local t = c.timer
    local mins = logic.timer_minutes_left(t, now)
    -- One tick per minute; short timers (a 5 min break) get finer ticks so
    -- the ring never looks sparse: at least 20, each a whole part of a minute.
    local tmin = max(1, floor((t.total or 0) / 60 + 0.5))
    local per_min = math.ceil(20 / tmin)
    local total = tmin * per_min
    local left = math.ceil(logic.timer_remaining(t, now) / (60 / per_min) - 1e-9)
    local used = total - max(0, min(total, left))
    local phase = logic.focus_label(t)
    local paused = logic.focus_paused(t)
    local cx, cy, R = W / 2, H * 0.40, self:ringSize() * 0.40
    local tick_len = R * 0.11
    local tick_w = max(6, min(18, floor(2 * math.pi * R / total * 0.35)))
    local dot_r = max(5, floor(tick_w * 0.4))
    local grey = D.grey(0.45)
    for i = 0, total - 1 do
        local a = 2 * math.pi * (i + 0.5) / total
        if i < used then
            local x, y = D.polar(cx, cy, R - tick_len / 2, a)
            D.disc(bb, x, y, dot_r, grey)
        else
            local x0, y0 = D.polar(cx, cy, R - tick_len, a)
            local x1, y1 = D.polar(cx, cy, R, a)
            D.line(bb, x0, y0, x1, y1, tick_w, BLACK)
        end
    end
    draw_cells(bb, L.tm, tostring(mins), cx, baseline_for(L.tm, cy), paused and D.grey(0.45) or BLACK)
    local below = cy + R + min(W, H) * 0.10
    if phase then
        if paused then draw_text(bb, L.f_paused, phase .. SEP .. "PAUSED", W / 2, below)
        else draw_text(bb, L.f_phase, phase, W / 2, below) end
    else
        draw_text(bb, self.f_clock_small, self:smallClock(now), W / 2, below)
    end
end

function ClockScreen:paintDone(bb, L, now)
    local W, H = self.W, self.H
    draw_text(bb, L.f_done, "Done", W / 2, H * 0.34)
    draw_text(bb, self.f_label, "tap to dismiss", W / 2, H * 0.50)
    draw_text(bb, self.f_clock_small, self:smallClock(now), W / 2, H * 0.60)
end

-- A font for a text that must fit in maxw: the given one, or a smaller one, so a
-- long face name ("Handwritten Staggered") stays in its place. Cached.
function ClockScreen:fitFace(name, f, text, maxw)
    self.btn_faces = self.btn_faces or {}
    local key = name .. "|" .. text .. "|" .. maxw
    if self.btn_faces[key] then return self.btn_faces[key] end
    -- Font:getFace scales the size it is given (orig_size is the unscaled one),
    -- so shrink from orig_size, then re-measure: a few steps at most.
    local base = f.orig_size or f.size
    local tw = D.text_size(f, text)
    local tries = 0
    while tw > maxw and base and base > 8 and tries < 6 do
        tries = tries + 1
        base = max(8, floor(base * min(0.92, maxw / tw)))
        local ok, small = pcall(get_face, name, base)
        if not (ok and small) then break end
        f = small
        tw = D.text_size(f, text)
    end
    self.btn_faces[key] = f
    return f
end

-- A bar with round ends that fills x, y, w, h.
local function capsule(bb, x, y, w, h, color)
    local rad = h / 2
    D.line(bb, x + rad, y + rad, x + w - rad, y + rad, h, color)
end

-- Bottom control strip (what goes where: deskclock_controls). Records where to
-- tap in self.buttons for onTap.
function ClockScreen:paintControls(bb, face_def)
    local W, H, c = self.W, self.H, self.controller
    local y0 = self.strip_y
    bb:paintRect(0, y0, W, H - y0, WHITE)
    bb:paintRect(0, y0, W, 3, BLACK)
    local batt, online = c:batteryText(), c:onlineText(c:now())
    local t = c.timer
    local check, checking = c:checkButton()
    local status = batt and online and batt .. SEP .. online or batt or online
    local buttons = {}
    for _, it in ipairs(Controls.layout(W, H, y0, {
        face = face_def.name, presets = logic.TIMER_PRESETS, status = status, check = check, checking = checking,
        timer = logic.timer_running(t), focus = t.focus, paused = t.focus and logic.focus_paused(t),
    })) do
        local x, y, w, h, kind = it.x, it.y, it.w, it.h, it.kind
        local filled = kind == "pill" or kind == "solid" or kind == "soft" or kind == "busy"
        if filled then
            capsule(bb, x, y, w, h, kind == "soft" and D.grey(0.13) or BLACK)
            if kind == "pill" or kind == "busy" then capsule(bb, x + 4, y + 4, w - 8, h - 8, WHITE) end
        end
        local grey = kind == "label" or kind == "status"
        local faint = grey or kind == "busy"   -- drawn in grey
        local font = grey and self:fitFace("cfont", self.f_note, it.text, w)
            or kind == "arrow" and self.f_arrow
            or self:fitFace("tfont", self.f_button, it.text, filled and w - floor(h * 0.5) or w)
        local tw = D.text_size(font, it.text)
        local cx = it.align == "left" and x + tw / 2 or it.align == "right" and x + w - tw / 2 or x + w / 2
        draw_text(bb, font, it.text, cx, y + h / 2, nil, kind == "solid" and WHITE or faint and D.grey(0.6) or BLACK)
        if it.id then buttons[#buttons + 1] = { x = it.tap.x, y = it.tap.y, w = it.tap.w, h = it.tap.h, id = it.id, arg = it.arg } end
    end
    self.buttons = buttons
end

-- Repaints can come from UIManager itself (a popup closing, resume), outside
-- the controller's guard: a paint error must not crash KOReader with the
-- clock's changes applied. Paint white and stop the clock instead. With My day
-- on, first try again without the TRMNL picture, without the book's cover,
-- without the plan's look, then without My day: that may be what broke.
function ClockScreen:paintTo(bb, x, y)
    local c = self.controller
    local ok, err = pcall(self.paintUnsafe, self, bb, x, y)
    if not ok and c and c:gridFailed(err) then
        ok, err = pcall(self.paintUnsafe, self, bb, x, y)
    end
    if not ok and c and c:coverFailed(err) then
        ok, err = pcall(self.paintUnsafe, self, bb, x, y)
    end
    if not ok and c and c:lookFailed(err) then
        ok, err = pcall(self.paintUnsafe, self, bb, x, y)
    end
    if not ok and c and c:dayFailed(err) then
        ok, err = pcall(self.paintUnsafe, self, bb, x, y)
    end
    if not ok then
        logger.err("deskclock: paint failed, stopping:", err)
        bb:paintRect(x, y, self.W, self.H, WHITE)
        UIManager:nextTick(function() if c then pcall(c.stop, c) end end)
    end
end

-- A TRMNL picture or the page with the book's cover. One without a box for the
-- clock (pic.why) shows by itself, until the buttons show, with the clock. KOReader's night mode
-- inverts the whole screen: a cover is inverted first, as KOReader does itself.
function ClockScreen:paintPicture(bb, pic)
    bb:blitFrom(pic.bb, 0, 0, 0, 0, self.W, self.H)
    local i = Screen.night_mode and pic.image
    if i then bb:invertRect(i.x, i.y, i.w, i.h) end
end

function ClockScreen:paintUnsafe(bb, x, y)
    local c = self.controller
    local now = c:now()
    local face_def = FACE_BY_ID[c:faceId()] or FACES[1]
    -- With My day on, the face keeps its area even when there is no line, so
    -- it never jumps and slow faces are measured only once.
    local view = c:dayView(now)
    local rem = view and view.reminder
    local done = logic.timer_done(c.timer, now)
    local pic = view and view.picture
    local at = view and Day.areas(view.look, self.W, self.H, rem, pic and pic.box) or {}
    local controls = c:controlsVisible() and not done and not rem   -- asked once: it can end any second
    local grid
    local light = not face_def.dark and not face_def.heavy   -- black on white: can be cleaned softly
    local L = self:layout(face_def, c:showDate(), c:fontOverride(), at.face)
    bb:paintRect(x, y, self.W, self.H, WHITE)
    if rem then
        self:paintClock(bb, L, face_def, now, at.face)
        self:paintLine(bb, at.text, rem.text, nil, face_def.dark)
        bb:invertRect(x, y, self.W, self.H)   -- stands out on any face
        light = false
    elseif done then
        self:paintDone(bb, L, now)
        light = true
    elseif logic.timer_running(c.timer) then
        self:paintTimer(bb, L, now)
        -- breaks read as a break at a glance: white on black
        light = not c.timer.focus or c.timer.focus.phase == "work"
        if not light then bb:invertRect(x, y, self.W, self.H) end
    elseif pic and not pic.box and not controls then
        self:paintPicture(bb, pic)
        grid, light = pic, true
    else
        if pic and pic.box then
            self:paintPicture(bb, pic)
            grid = pic
        end
        self:paintClock(bb, L, face_def, now, at.face, pic and pic.box)
        if view then
            local l = view.line or {}
            self:paintLine(bb, at.text, l.label, l.time and Day.clock_hm(l.time, c:twelveHour()), face_def.dark)
        end
    end
    if controls then
        self:paintControls(bb, face_def)
    else
        self.buttons = {}
    end
    if self.inverted then bb:invertRect(x, y, self.W, self.H) end
    self.light = light and not self.inverted
    self.grid = not controls and not self.inverted and grid or nil   -- a picture with nothing on top
end

-- Queue a refresh of the whole screen. mode: "ui" (no flash), "full" (flash) or
-- "clean": away with the traces of old digits, as softly as this screen can.
-- Soft is REAGL, which is KOReader's "partial" refresh where the screen has it.
-- It is made for white, so dark screens get the flash; so do other devices.
-- ("[partial]", because KOReader turns every 6th plain "partial" into a flash.)
-- An e-ink partial update only changes pixels that differ, so one whole-screen
-- region is cheap when just a digit changed. Around the clock's box in a TRMNL
-- picture nothing changes, so its greys are left alone until the next full one;
-- nor does anything in a picture without a box. (A tiny region then: for none at
-- all, KOReader would refresh the whole screen.)
function ClockScreen:refresh(mode)
    UIManager:setDirty(self, function()   -- called after painting
        -- The same picture is on the glass already: only the clock's box can
        -- have changed. (KOReader also paints us without asking for this, when
        -- a message closes: then it's not on the glass yet.)
        local g = mode ~= "full" and self.grid and self.grid == self.on_glass and self.grid
        local b = g and (g.box or g.why and { x = 0, y = 0, w = 8, h = 8 })
        self.on_glass = self.grid
        if mode == "clean" then
            local soft = self.light and Screen.waveform_reagl and Screen.waveform_partial == Screen.waveform_reagl
                and not G_reader_settings:isTrue("night_mode")
            mode = soft and "[partial]" or "full"
        end
        return mode or "ui", b and Geom:new{ x = b.x, y = b.y, w = b.w, h = b.h } or self.dimen
    end)
end

-- Forget measured layouts (face/options changed or fonts installed).
function ClockScreen:clearCache()
    for _, L in pairs(self.cache or {}) do
        free_glyphs(L.m)
        free_glyphs(L.tm)
        -- glyph sets a module face kept in its store (D.fit_digits results)
        for _, v in pairs(L.store or {}) do
            if type(v) == "table" and v.owned then free_glyphs(v) end
        end
    end
    self.cache = {}
end

-- The screen was rotated while the clock is open: lay everything out again.
function ClockScreen:onSetDimensions(dimen)
    local W = dimen and dimen.w or Screen:getWidth()
    local H = dimen and dimen.h or Screen:getHeight()
    if W == self.W and H == self.H then return end
    self:clearCache()
    self:setSize(W, H)
    self:refresh("full")
end

-- Closed (exit / KOReader quit): give the big glyph bitmaps back.
function ClockScreen:onCloseWidget()
    self:clearCache()
    -- Closed by something other than our own Exit (e.g. KOReader closing all
    -- widgets): still undo everything the clock changed.
    local c = self.controller
    if c and c.active and c.screen == self then
        c.screen = nil          -- already closing: stop() must not close it again
        pcall(c.stop, c)
    end
end

-- ---------------------------------------------------------------- input

function ClockScreen:onTap(arg, ges)
    local c = self.controller
    if c then c:guard(function() self:tapUnsafe(ges) end) end
    return true
end

function ClockScreen:tapUnsafe(ges)
    local p = ges and ges.pos
    local c = self.controller
    if not p then return true end
    local view = c:dayView(c:now())
    if view and view.reminder then
        c:dismissReminder()
        return true
    end
    if logic.timer_done(c.timer, c:now()) then
        c:dismissDone()
        return true
    end
    if not c:controlsVisible() then
        c:showControls()
        return true
    end
    for _, b in ipairs(self.buttons) do
        if p.x >= b.x and p.x < b.x + b.w and p.y >= b.y and p.y < b.y + b.h then
            c:action(b.id, b.arg)
            return true
        end
    end
    if p.y < self.strip_y then c:hideControls() else c:showControls() end
    return true
end

-- KOReader's own suspend (power button while awake, via powerd).
function ClockScreen:onSuspend()
    local c = self.controller
    c:guard(function() c:onHostSuspend() end)
end

function ClockScreen:onResume()
    local c = self.controller
    c:guard(function() c:onHostResume() end)
end

-- Broadcast on poweroff / reboot / USB / Alt+F4: restore everything.
function ClockScreen:onClose()
    self.controller:stop()
    return true
end

return ClockScreen
