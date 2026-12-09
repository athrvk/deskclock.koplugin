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
local Screen = Device.screen

local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local floor, max, min = math.floor, math.max, math.min

-- ---------------------------------------------------------------- faces

-- file: optional font in <plugin>/fonts/ (open licence, downloaded separately).
-- fallback: a font KOReader ships, used until the file is installed.
local FACES = {
    { id = "classic", name = "Classic", file = "Inter-Medium.ttf", fallback = "NotoSans-Regular.ttf", layout = "single", sep = "none" },
    { id = "serif", name = "Serif", file = "Fraunces-SemiBold.ttf", fallback = "NotoSerif-Regular.ttf", layout = "stacked", sep = "bar" },
    { id = "bold", name = "Bold", file = "Inter-Black.ttf", fallback = "NotoSans-Bold.ttf", layout = "stacked", sep = "rule" },
    { id = "hand", name = "Handwritten", file = "Caveat-Medium.ttf", fallback = "NotoSans-Regular.ttf", layout = "stacked", sep = "none" },
    { id = "callig", name = "Calligraphy", file = "KaushanScript-Regular.ttf", fallback = "NotoSerif-BoldItalic.ttf", layout = "stacked", sep = "dots" },
    { id = "words", name = "Words", file = "DancingScript-SemiBold.ttf", fallback = "NotoSerif-Italic.ttf", layout = "words" },
}
local FACE_BY_ID = {}
for i, f in ipairs(FACES) do f.index = i; FACE_BY_ID[f.id] = f end

-- This plugin's folder, from this file's path (e.g. "plugins/deskclock.koplugin").
local PLUGIN_DIR = (debug.getinfo(1, "S").source or ""):match("^@(.*)/[^/]*$") or "plugins/deskclock.koplugin"

local function file_exists(p)
    local f = io.open(p, "rb")
    if f then f:close(); return true end
    return false
end

-- Font:getFace() opens "./fonts/<name>" first, so turn a file path into a name
-- relative to that folder (absolute paths: enough "../" to reach "/").
local function path_to_font_name(path)
    local inside = path:match("^%./fonts/(.+)$") or path:match("^fonts/(.+)$")
    if inside then return inside end
    if path:sub(1, 1) == "/" then return string.rep("../", 16) .. path:sub(2) end
    return "../" .. path:gsub("^%./", "")
end

-- override: a font file path chosen from KOReader's font list (or nil).
local function font_name(face_def, override)
    if override and file_exists(override) then return path_to_font_name(override) end
    local path = PLUGIN_DIR .. "/fonts/" .. face_def.file
    if not file_exists(path) then return face_def.fallback end
    return path_to_font_name(path)
end

-- pcall: a broken font file (or odd characters in its path) must not stop the
-- clock. Falls back to `fallback`, then KOReader's UI font.
local function get_face(name, size, fallback)
    local ok, f = pcall(Font.getFace, Font, name, size)
    if ok and f then return f end
    if fallback then
        ok, f = pcall(Font.getFace, Font, fallback, size)
        if ok and f then return f end
    end
    return Font:getFace("cfont", size)
end

-- ---------------------------------------------------------------- measuring

local PROBE = 100

-- Big digit glyphs are rendered here and kept in the layout (not in KOReader's
-- GlyphCache, which has no byte limit and which we can't purge): freed in
-- free_glyphs() when the layout is dropped or the clock closes.
local function own_glyph(m, ch)
    local g = m.glyphs[ch]
    if g ~= nil then return g or nil end
    local code = ch:byte()
    local ok, r = pcall(function()
        if m.face.ftsize:hasGlyph(code) then return m.face.ftsize:renderGlyph(code, false) end
    end)
    g = ok and r or nil
    if g then m.owned[#m.owned + 1] = g.bb else g = RenderText:getGlyph(m.face, code) end
    m.glyphs[ch] = g or false
    return g
end

local function free_glyphs(m)
    if not m or not m.owned then return end
    for _, bb in ipairs(m.owned) do pcall(bb.free, bb) end
    m.owned, m.glyphs = {}, {}
end

-- Ink box of a set of characters: max height above / below the baseline, and
-- the widest glyph. getg(ch) returns a glyph.
local function ink(getg, chars)
    local top, bottom, w = 0, 0, 0
    for i = 1, #chars do
        local g = getg(chars:sub(i, i))
        if g then
            top = max(top, g.t)
            bottom = max(bottom, g.bb:getHeight() - g.t)
            w = max(w, g.bb:getWidth())
        end
    end
    return top, bottom, w
end

local DIGITS = "0123456789"

-- Digit face sized so `cells` digit cells (+ colon if any) fit in w x h.
-- Returns { face, top, bottom, cell, gap, colon_cell, glyphs, owned }.
local function fit_digits(name, fallback, cells, with_colon, w, h)
    local pf = get_face(name, PROBE, fallback)
    local small = function(ch) return RenderText:getGlyph(pf, ch:byte()) end
    local top, bottom, cw = ink(small, DIGITS)
    local _, _, colw = ink(small, ":")
    cw = max(1, cw)
    local gap = cw * 0.06
    local need_w = cells * cw + (cells - 1) * gap
    if with_colon then need_w = need_w + max(colw * 1.8, cw * 0.45) + gap end
    local s = min(w / max(1, need_w), h / max(1, top + bottom), 20)
    local size = max(8, floor(PROBE * s * 0.98))
    local m = { face = get_face(name, size, fallback), glyphs = {}, owned = {} }
    local big = function(ch) return own_glyph(m, ch) end
    top, bottom, cw = ink(big, DIGITS)
    _, _, colw = ink(big, ":")
    m.top, m.bottom, m.cell = top, bottom, max(1, cw)
    m.gap = floor(m.cell * 0.06)
    m.colon_cell = floor(max(colw * 1.8, m.cell * 0.45))
    return m
end

-- Width of a string of digits (and ':') laid out in cells.
local function cells_width(m, text)
    local w = 0
    for i = 1, #text do
        w = w + ((text:sub(i, i) == ":") and m.colon_cell or m.cell)
        if i > 1 then w = w + m.gap end
    end
    return w
end

-- Draw digits (and ':') each centred in its cell; centred on cx; baseline y.
local function draw_cells(bb, m, text, cx, baseline)
    local x = cx - cells_width(m, text) / 2
    for i = 1, #text do
        local ch = text:sub(i, i)
        local cell = (ch == ":") and m.colon_cell or m.cell
        local g = own_glyph(m, ch)
        if g then
            local gw, gh = g.bb:getWidth(), g.bb:getHeight()
            bb:colorblitFrom(g.bb, floor(x + (cell - gw) / 2), floor(baseline - g.t), 0, 0, gw, gh, BLACK)
        end
        x = x + cell + m.gap
    end
end

-- Baseline that vertically centres the digit ink on cy.
local function baseline_for(m, cy)
    return floor(cy + (m.top - m.bottom) / 2)
end

-- Text face sized so the widest of `samples` fits w and the line fits h.
local function fit_text(name, samples, w, h, fallback)
    local pf = get_face(name, PROBE, fallback)
    local widest, lh = 1, 1
    for _, s in ipairs(samples) do
        local tw = TextWidget:new{ text = s, face = pf }
        local sz = tw:getSize()
        widest, lh = max(widest, sz.w), max(lh, sz.h)
        tw:free()
    end
    return get_face(name, max(8, floor(PROBE * min(w / widest, h / lh) * 0.98)), fallback)
end

local function draw_text(bb, face, text, cx, cy, bold)
    local tw = TextWidget:new{ text = text, face = face, bold = bold }
    local sz = tw:getSize()
    tw:paintTo(bb, floor(cx - sz.w / 2), floor(cy - sz.h / 2))
    tw:free()
end

local function outline(bb, x, y, w, h, t)
    bb:paintRect(x, y, w, t, BLACK)
    bb:paintRect(x, y + h - t, w, t, BLACK)
    bb:paintRect(x, y, t, h, BLACK)
    bb:paintRect(x + w - t, y, t, h, BLACK)
end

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
function ClockScreen:layout(face_def, show_date, stacked, override)
    local key = face_def.id .. (show_date and "d" or "") .. (stacked and "s" or "") .. "|" .. (override or "")
    local L = self.cache[key]
    if L then return L end
    -- Only one layout at a time: free the big glyphs of the previous one.
    self:clearCache()
    local W, H = self.W, self.H
    local name = font_name(face_def, override)
    local fb = face_def.fallback
    L = { name = name }
    local top, bottom = H * 0.05, H * (show_date and 0.86 or 0.95)
    local layout = face_def.layout
    if layout == "single" and stacked then layout = "stacked" end
    L.layout = layout

    if layout == "single" then
        L.m = fit_digits(name, fb, 4, true, W * 0.92, H * 0.30)
        L.cy = show_date and H * 0.44 or H * 0.48
    elseif layout == "stacked" then
        local gap = H * 0.06
        local row_h = (bottom - top - gap) / 2
        L.m = fit_digits(name, fb, 2, false, W * 0.88, row_h)
        L.cy1 = top + row_h / 2
        L.cy2 = top + row_h + gap + row_h / 2
        L.sep_y = top + row_h + gap / 2
    else -- words
        -- 2-3 lines ("eleven / forty / seven"), sized each minute to fill the
        -- screen (see word_face). Lines overlap their tall script line boxes a
        -- little: pitch = 0.82 x line height.
        L.word_name, L.word_fb = name, fb
        L.word_area = bottom - top
        L.word_cy = (top + bottom) / 2
    end
    if show_date then
        L.f_date = fit_text(name, { "Wed 30 Sep" }, W * 0.5, H * 0.045, fb)
        L.date_cy = H * 0.92
    end
    -- Timer screen: two big digit cells, "Done" in the face font.
    L.tm = fit_digits(name, fb, 2, false, W * 0.80, H * 0.30)
    L.f_done = fit_text(name, { "Done" }, W * 0.70, H * 0.22, fb)
    self.cache[key] = L
    return L
end

function ClockScreen:paintClock(bb, L, face_def, now)
    local W = self.W
    if L.layout == "single" then
        local hh, mm = logic.clock_parts(now, self.controller:twelveHour())
        draw_cells(bb, L.m, hh .. ":" .. mm, W / 2, baseline_for(L.m, L.cy))
    elseif L.layout == "stacked" then
        local hh, mm = logic.clock_parts(now, self.controller:twelveHour())
        draw_cells(bb, L.m, hh, W / 2, baseline_for(L.m, L.cy1))
        draw_cells(bb, L.m, mm, W / 2, baseline_for(L.m, L.cy2))
        local sy = floor(L.sep_y)
        if face_def.sep == "bar" then
            bb:paintRect(floor(W / 2 - 40), sy - 4, 80, 8, BLACK)
        elseif face_def.sep == "rule" then
            bb:paintRect(floor(W * 0.06), sy - 6, floor(W * 0.88), 12, BLACK)
        elseif face_def.sep == "dots" then
            -- the font's own full stop, twice: brush dots like the sketch
            local g = own_glyph(L.m, ".")
            if g then
                local gw, gh = g.bb:getWidth(), g.bb:getHeight()
                for _, dx in ipairs({ -0.16, 0.16 }) do
                    bb:colorblitFrom(g.bb, floor(W / 2 + dx * L.m.cell - gw / 2), floor(sy - gh / 2), 0, 0, gw, gh, BLACK)
                end
            end
        end
    else
        local lines = logic.word_lines(now)
        local face = self:wordFace(L, lines)
        local pitch = face.ftsize:getHeightAndAscender() * 0.82
        local y = L.word_cy - (#lines - 1) * pitch / 2
        for _, line in ipairs(lines) do
            draw_text(bb, face, line, W / 2, y)
            y = y + pitch
        end
    end
    if L.f_date then draw_text(bb, L.f_date, logic.short_date_text(now), W / 2, L.date_cy) end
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
    local hh, mm = logic.clock_parts(now, self.controller:twelveHour())
    return hh .. ":" .. mm
end

function ClockScreen:paintTimer(bb, L, now)
    local W, H, c = self.W, self.H, self.controller
    local t = c.timer
    local mins = logic.timer_minutes_left(t, now)
    draw_cells(bb, L.tm, tostring(mins), W / 2, baseline_for(L.tm, H * 0.27))
    draw_text(bb, self.f_label, mins == 1 and "minute left" or "minutes left", W / 2, H * 0.47)
    local bw, bh, bx, by = floor(W * 0.6), 26, floor(W * 0.2), floor(H * 0.53)
    outline(bb, bx, by, bw, bh, 4)
    local fill = floor((bw - 8) * logic.timer_progress(t, now))
    if fill > 0 then bb:paintRect(bx + 4, by + 4, fill, bh - 8, BLACK) end
    draw_text(bb, self.f_clock_small, self:smallClock(now), W / 2, H * 0.63)
end

function ClockScreen:paintDone(bb, L, now)
    local W, H = self.W, self.H
    draw_text(bb, L.f_done, "Done", W / 2, H * 0.34)
    draw_text(bb, self.f_label, "tap to dismiss", W / 2, H * 0.50)
    draw_text(bb, self.f_clock_small, self:smallClock(now), W / 2, H * 0.60)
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
            draw_text(bb, self.f_button, it[1], x + w / 2, y + bh / 2)
            buttons[#buttons + 1] = { x = x, y = y, w = w, h = bh, id = it[2], arg = it[3] }
            x = x + w + gap
        end
    end
    -- status line: battery
    local batt = c:batteryText()
    if batt then draw_text(bb, self.f_small, batt, W / 2, y0 + H * 0.025) end
    local y1 = floor(y0 + H * 0.05)
    if logic.timer_running(c.timer) then
        row(y1, { { "+5 min", "timer_add", 5 }, { "Cancel", "timer_cancel" } })
    else
        local items = {}
        for _, m in ipairs(logic.TIMER_PRESETS) do items[#items + 1] = { m .. " min", "timer_start", m } end
        row(y1, items)
    end
    row(floor(y1 + bh + H * 0.02), {
        { "‹", "face", -1, 0.6 }, { face_def.name, "face", 1, 2 }, { "›", "face", 1, 0.6 }, { "Exit", "exit", nil, 1.2 },
    })
    self.buttons = buttons
end

function ClockScreen:paintTo(bb, x, y)
    local c = self.controller
    local now = c:now()
    local face_def = FACE_BY_ID[c:faceId()] or FACES[1]
    local L = self:layout(face_def, c:showDate(), c:classicStacked(), c:fontOverride())
    bb:paintRect(x, y, self.W, self.H, WHITE)
    if logic.timer_done(c.timer, now) then
        self:paintDone(bb, L, now)
    elseif logic.timer_running(c.timer) then
        self:paintTimer(bb, L, now)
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
    end
    self.cache = {}
end

-- Closed (exit / KOReader quit): give the big glyph bitmaps back.
function ClockScreen:onCloseWidget()
    self:clearCache()
end

-- ---------------------------------------------------------------- input

function ClockScreen:onTap(_, ges)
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
    self.controller:onHostSuspend()
end

function ClockScreen:onResume()
    self.controller:onHostResume()
end

-- Broadcast on poweroff / reboot / USB / Alt+F4: restore everything.
function ClockScreen:onClose()
    self.controller:stop()
    return true
end

return ClockScreen
