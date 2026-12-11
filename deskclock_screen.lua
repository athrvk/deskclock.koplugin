--[[
Desk clock: the full-screen widget. It only draws and reports taps; timing and
state live in main.lua (the controller).

Screens:
  clock  - only the time, in one of six faces (+ optional date line)
  timer  - big minutes-left countdown, progress bar, small clock
  done   - "Done" after the timer ends (tap or 60 s to dismiss)
A tap shows a control strip along the bottom for a few seconds:
  [ 5 min ] [ 10 min ] [ 20 min ]      (timer running: [ +5 min ] [ Cancel ])
  [ ‹ ] [  face name  ] [ › ] [ Exit ]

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
local logic = require("deskclock_logic")
local logger = require("logger")
local Screen = Device.screen

local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local floor, max, min = math.floor, math.max, math.min

-- ---------------------------------------------------------------- faces

-- file: optional font in <plugin>/fonts/ (open licence, downloaded separately).
-- fallback: a font KOReader ships, used until the file is installed.
local FACES = {
    { id = "classic", name = "Classic", file = "Inter-Medium.ttf", fallback = "NotoSans-Regular.ttf", layout = "single", sep = "none" },
    { id = "classic_stack", name = "Classic Stacked", file = "Inter-Medium.ttf", fallback = "NotoSans-Regular.ttf", layout = "stacked", sep = "none" },
    { id = "serif", name = "Serif", file = "Fraunces-SemiBold.ttf", fallback = "NotoSerif-Regular.ttf", layout = "stacked", sep = "bar" },
    { id = "bold", name = "Bold", file = "Inter-Black.ttf", fallback = "NotoSans-Bold.ttf", layout = "stacked", sep = "rule" },
    { id = "hand", name = "Handwritten", file = "Caveat-Medium.ttf", fallback = "NotoSans-Regular.ttf", layout = "stacked", sep = "none" },
    { id = "callig", name = "Calligraphy", file = "KaushanScript-Regular.ttf", fallback = "NotoSerif-BoldItalic.ttf", layout = "stacked", sep = "dots" },
    -- Alignment variants of the stacked faces (align: left, right, stagger, corners).
    { id = "serif_left", name = "Serif Left", file = "Fraunces-SemiBold.ttf", fallback = "NotoSerif-Regular.ttf", layout = "stacked", sep = "bar", align = "left" },
    { id = "callig_right", name = "Calligraphy Right", file = "KaushanScript-Regular.ttf", fallback = "NotoSerif-BoldItalic.ttf", layout = "stacked", sep = "dots", align = "right" },
    { id = "hand_stagger", name = "Handwritten Staggered", file = "Caveat-Medium.ttf", fallback = "NotoSans-Regular.ttf", layout = "stacked", sep = "none", align = "stagger" },
    { id = "bold_corners", name = "Bold Corners", file = "Inter-Black.ttf", fallback = "NotoSans-Bold.ttf", layout = "stacked", sep = "none", align = "corners" },
    { id = "words", name = "Words", file = "DancingScript-SemiBold.ttf", fallback = "NotoSerif-Italic.ttf", layout = "words" },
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
local PROBE = D.PROBE
local path_to_font_name, get_face, own_glyph, free_glyphs = D.path_to_font_name, D.get_face, D.own_glyph, D.free_glyphs
local fit_digits, draw_cells, baseline_for, fit_text, draw_text, outline =
    D.fit_digits, D.draw_cells, D.baseline_for, D.fit_text, D.draw_text, D.outline
local function font_name(face_def, override) return D.font_name(face_def.file, face_def.fallback, override) end

-- ---------------------------------------------------------------- widget

local ClockScreen = InputContainer:extend{
    name = "DeskClockScreen",
    covers_fullscreen = true,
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
    local W, H = Screen:getWidth(), Screen:getHeight()
    self.W, self.H = W, H
    self.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }
    self.inverted = false
    self.cache = {}
    self.buttons = {}
    self.strip_y = floor(H * 0.76)
    local pf = get_face("cfont", PROBE)
    local lh = pf.ftsize:getHeightAndAscender()
    local function ui_face(font, px) return get_face(font, max(8, floor(PROBE * px / lh))) end
    self.f_label = ui_face("cfont", H * 0.034)
    self.f_button = ui_face("tfont", H * 0.034)
    self.f_small = ui_face("cfont", H * 0.026)
    self.f_clock_small = ui_face("cfont", H * 0.045)
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = Geom:new{ x = 0, y = 0, w = W, h = H } } },
    }
end

-- Layout for the current face + options, computed once and cached.
function ClockScreen:layout(face_def, show_date, override)
    local twelve = self.controller and self.controller:twelveHour() or false
    local key = face_def.id .. (show_date and "d" or "") .. (twelve and "t" or "") .. "|" .. (override or "")
    local L = self.cache[key]
    if L then return L end
    -- Only one layout at a time: free the big glyphs of the previous one.
    self:clearCache()
    local W, H = self.W, self.H
    local name = font_name(face_def, override)
    local fb = face_def.fallback
    L = { name = name }
    local layout = face_def.layout
    -- The bottom strip holds the date and/or AM/PM (12-hour clock).
    local strip = layout ~= "module" and (show_date or twelve)
    local top, bottom = H * 0.05, H * (strip and 0.86 or 0.95)
    L.layout = layout

    if layout == "single" then
        L.m = fit_digits(name, fb, 4, true, W * 0.92, H * 0.30)
        L.cy = strip and H * 0.44 or H * 0.48
    elseif layout == "stacked" then
        L.align = face_def.align
        if L.align == "corners" then
            -- hours top-left, minutes bottom-right, open space between
            local row_h = (bottom - top) * 0.36
            L.m = fit_digits(name, fb, 2, false, W * 0.62, row_h)
            L.cy1 = top + row_h / 2
            L.cy2 = bottom - row_h / 2
            L.sep_y = (top + bottom) / 2
        else
            local gap = H * 0.06
            local row_h = (bottom - top - gap) / 2
            -- aligned variants use smaller digits, so the alignment shows
            L.m = fit_digits(name, fb, 2, false, W * (L.align and 0.66 or 0.88), row_h)
            L.cy1 = top + row_h / 2
            L.cy2 = top + row_h + gap + row_h / 2
            L.sep_y = top + row_h + gap / 2
        end
    elseif layout == "module" then
        L.store = {}            -- the face's own cache (faces, sizes, glyphs)
        L.override = override
    else -- words
        -- 2-3 lines ("eleven / forty / seven"), sized each minute to fill the
        -- screen (see word_face). Lines overlap their tall script line boxes a
        -- little: pitch = 0.82 x line height.
        L.word_name, L.word_fb = name, fb
        L.word_area = bottom - top
        L.word_cy = (top + bottom) / 2
    end
    if strip then   -- module faces draw their own date and AM/PM
        L.show_date, L.twelve = show_date, twelve
        L.f_date = fit_text(name, { show_date and twelve and "Wed 30 Sep \194\183 PM"
            or show_date and "Wed 30 Sep" or "PM" }, W * (show_date and 0.5 or 0.12), H * 0.045, fb)
        L.date_cy = H * 0.92
    end
    -- Timer screen: two digit cells that fit inside the ring, "Done" in the face font.
    L.tm = fit_digits(name, fb, 2, false, W * 0.56, W * 0.34)
    L.f_done = fit_text(name, { "Done" }, W * 0.70, H * 0.22, fb)
    L.f_phase = fit_text(name, { "LONG BREAK" }, W * 0.70, H * 0.075, fb)
    self.cache[key] = L
    return L
end

function ClockScreen:paintClock(bb, L, face_def, now)
    local W = self.W
    if L.layout == "module" then
        local c = self.controller
        local ctx = {
            D = D, logic = logic, W = W, H = self.H,
            now = now, t = os.date("*t", now),
            twelve = c:twelveHour(), show_date = c:showDate(),
            font = L.override, store = L.store, loc = c:location(),
        }
        local ok, err = pcall(face_def.paint, bb, ctx)
        if not ok then
            -- A face bug must not blank the clock: log it, show plain digits.
            logger.err("deskclock: face", face_def.id, "failed:", err)
            bb:paintRect(0, 0, W, self.H, WHITE)
            L.err_face = L.err_face or fit_text("cfont", { "00:00 PM" }, W * 0.8, self.H * 0.2)
            draw_text(bb, L.err_face, self:smallClock(now), W / 2, self.H / 2)
        end
        return
    end
    if L.layout == "single" then
        local hh, mm = logic.clock_parts(now, self.controller:twelveHour())
        draw_cells(bb, L.m, hh .. ":" .. mm, W / 2, baseline_for(L.m, L.cy))
    elseif L.layout == "stacked" then
        local hh, mm = logic.clock_parts(now, self.controller:twelveHour())
        -- x centre of a line for this face's alignment (margin 7 % of width)
        local margin, a = W * 0.07, L.align
        local function line_cx(text, second)
            local w = D.cells_width(L.m, text)
            local side = a
            if a == "stagger" or a == "corners" then side = second and "right" or "left" end
            -- flush the ink, not the cell: a narrow "1" would leave a gap
            local function inset(ch)
                local g = own_glyph(L.m, ch)
                return g and (L.m.cell - g.bb:getWidth()) / 2 or 0
            end
            if side == "left" then return margin - inset(text:sub(1, 1)) + w / 2 end
            if side == "right" then return W - margin + inset(text:sub(-1)) - w / 2 end
            return W / 2
        end
        draw_cells(bb, L.m, hh, line_cx(hh, false), baseline_for(L.m, L.cy1))
        draw_cells(bb, L.m, mm, line_cx(mm, true), baseline_for(L.m, L.cy2))
        local sy = floor(L.sep_y)
        -- short separators sit at the aligned edge (centre otherwise)
        local ax = W / 2
        if a == "left" then ax = margin + 0.3 * L.m.cell
        elseif a == "right" then ax = W - margin - 0.3 * L.m.cell end
        if face_def.sep == "bar" then
            bb:paintRect(floor(ax - 40), sy - 4, 80, 8, BLACK)
        elseif face_def.sep == "rule" then
            bb:paintRect(floor(W * 0.06), sy - 6, floor(W * 0.88), 12, BLACK)
        elseif face_def.sep == "dots" then
            -- the font's own full stop, twice: brush dots like the sketch
            local g = own_glyph(L.m, ".")
            if g then
                local gw, gh = g.bb:getWidth(), g.bb:getHeight()
                for _, dx in ipairs({ -0.16, 0.16 }) do
                    bb:colorblitFrom(g.bb, floor(ax + dx * L.m.cell - gw / 2), floor(sy - gh / 2), 0, 0, gw, gh, BLACK)
                end
            end
        end
    else
        local lines = logic.word_lines(now, not self.controller:twelveHour())
        local face = self:wordFace(L, lines)
        local pitch = face.ftsize:getHeightAndAscender() * 0.82
        local y = L.word_cy - (#lines - 1) * pitch / 2
        for _, line in ipairs(lines) do
            draw_text(bb, face, line, W / 2, y)
            y = y + pitch
        end
    end
    if L.f_date then
        local s = L.show_date and logic.short_date_text(now) or nil
        if L.twelve then s = s and (s .. " \194\183 " .. logic.ampm(now)) or logic.ampm(now) end
        -- left/right faces align the date with the digits
        if L.align == "left" then D.text(bb, L.f_date, s, W * 0.07, L.date_cy, "left")
        elseif L.align == "right" then D.text(bb, L.f_date, s, W * 0.93, L.date_cy, "right")
        else draw_text(bb, L.f_date, s, W / 2, L.date_cy) end
    end
end

-- Biggest face for these word lines: widest line fits 90 % of the width, all
-- lines fit the height. Sizes are rounded down to steps of 12 so only a few
-- sizes (and glyph sets) ever get created.
function ClockScreen:wordFace(L, lines)
    local key = table.concat(lines, "|")
    L.word_faces = L.word_faces or {}
    if L.word_faces[key] then return L.word_faces[key] end
    local pf = get_face(L.word_name, PROBE, L.word_fb)
    local lh = pf.ftsize:getHeightAndAscender()
    local widest = 1
    for _, line in ipairs(lines) do
        local tw = TextWidget:new{ text = line, face = pf }
        widest = max(widest, tw:getSize().w)
        tw:free()
    end
    local n = #lines
    local s = min(self.W * 0.90 / widest, L.word_area / ((n - 1) * 0.82 + 1) / lh)
    local size = max(12, floor(PROBE * s * 0.98 / 12) * 12)
    local face = get_face(L.word_name, size, L.word_fb)
    L.word_faces[key] = face
    return face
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
ring: the phase word in focus mode, a small clock for a plain timer. Breaks
are drawn inverted (see paintUnsafe), so they read as a break at a glance.
]]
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
    local cx, cy, R = W / 2, H * 0.40, W * 0.40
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
    local below = cy + R + H * 0.075
    if phase then
        draw_text(bb, L.f_phase, phase, W / 2, below)
        if paused then draw_text(bb, self.f_label, "paused", W / 2, below + H * 0.065) end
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

-- Button font for a label: the normal size, or smaller so a long face name
-- ("Handwritten Staggered") fits inside its button. Cached per label/width.
function ClockScreen:buttonFace(label, maxw)
    self.btn_faces = self.btn_faces or {}
    local key = label .. "|" .. maxw
    local f = self.btn_faces[key]
    if f then return f end
    f = self.f_button
    -- Font:getFace scales the size it is given (orig_size is the unscaled one),
    -- so shrink from orig_size, then re-measure: a few steps at most.
    local base = f.orig_size or f.size
    local tw = D.text_size(f, label)
    local tries = 0
    while tw > maxw and base and base > 8 and tries < 6 do
        tries = tries + 1
        base = max(8, floor(base * min(0.92, maxw / tw)))
        local ok, small = pcall(get_face, "tfont", base)
        if not (ok and small) then break end
        f = small
        tw = D.text_size(f, label)
    end
    self.btn_faces[key] = f
    return f
end

-- Bottom control strip. Records button rects in self.buttons for onTap.
function ClockScreen:paintControls(bb, face_def)
    local W, H, c = self.W, self.H, self.controller
    local y0 = self.strip_y
    bb:paintRect(0, y0, W, H - y0, WHITE)
    bb:paintRect(0, y0, W, 6, BLACK)
    local pad, gap = floor(W * 0.05), floor(W * 0.03)
    local bh = floor(H * 0.075)
    local buttons = {}
    local function row(y, items)   -- items: { {label, id, arg, weight}, ... }
        local total_w, weights = W - 2 * pad - gap * (#items - 1), 0
        for _, it in ipairs(items) do weights = weights + (it[4] or 1) end
        local x = pad
        for _, it in ipairs(items) do
            local w = floor(total_w * (it[4] or 1) / weights)
            outline(bb, x, y, w, bh, 5)
            draw_text(bb, self:buttonFace(it[1], w - 24), it[1], x + w / 2, y + bh / 2)
            buttons[#buttons + 1] = { x = x, y = y, w = w, h = bh, id = it[2], arg = it[3] }
            x = x + w + gap
        end
    end
    -- status line: battery
    local batt = c:batteryText()
    if batt then draw_text(bb, self.f_small, batt, W / 2, y0 + H * 0.025) end
    local y1 = floor(y0 + H * 0.05)
    if c.timer.focus then
        row(y1, { { logic.focus_paused(c.timer) and "Resume" or "Pause", "focus_pause" }, { "Cancel", "timer_cancel" } })
    elseif logic.timer_running(c.timer) then
        row(y1, { { "+5 min", "timer_add", 5 }, { "Cancel", "timer_cancel" } })
    else
        local items = {}
        for _, m in ipairs(logic.TIMER_PRESETS) do items[#items + 1] = { m .. " min", "timer_start", m } end
        items[#items + 1] = { "Focus", "focus_start" }
        row(y1, items)
    end
    row(floor(y1 + bh + H * 0.02), {
        { "‹", "face", -1, 0.6 }, { face_def.name, "face", 1, 2 }, { "›", "face", 1, 0.6 }, { "Exit", "exit", nil, 1.2 },
    })
    self.buttons = buttons
end

-- Repaints can come from UIManager itself (a popup closing, resume), outside
-- the controller's guard: a paint error must not crash KOReader with the
-- clock's changes applied. Paint white and stop the clock instead.
function ClockScreen:paintTo(bb, x, y)
    local ok, err = pcall(self.paintUnsafe, self, bb, x, y)
    if not ok then
        logger.err("deskclock: paint failed, stopping:", err)
        bb:paintRect(x, y, self.W, self.H, WHITE)
        local c = self.controller
        UIManager:nextTick(function() if c then pcall(c.stop, c) end end)
    end
end

function ClockScreen:paintUnsafe(bb, x, y)
    local c = self.controller
    local now = c:now()
    local face_def = FACE_BY_ID[c:faceId()] or FACES[1]
    local L = self:layout(face_def, c:showDate(), c:fontOverride())
    bb:paintRect(x, y, self.W, self.H, WHITE)
    if logic.timer_done(c.timer, now) then
        self:paintDone(bb, L, now)
    elseif logic.timer_running(c.timer) then
        self:paintTimer(bb, L, now)
        -- breaks read as a break at a glance: white on black
        if c.timer.focus and c.timer.focus.phase ~= "work" then bb:invertRect(x, y, self.W, self.H) end
    else
        self:paintClock(bb, L, face_def, now)
    end
    if c:controlsVisible() and not logic.timer_done(c.timer, now) then
        self:paintControls(bb, face_def)
    else
        self.buttons = {}
    end
    if self.inverted then bb:invertRect(x, y, self.W, self.H) end
end

-- Queue a refresh of the whole screen. mode: "ui" (no flash) or "full" (flash).
-- An e-ink partial update only changes pixels that differ, so one whole-screen
-- region is cheap when just a digit changed.
function ClockScreen:refresh(mode)
    UIManager:setDirty(self, function() return mode or "ui", self.dimen end)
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
