--[[
Desk clock: drawing toolkit shared by the screen and every face module.

The Kindle can only be drawn on with: filled rectangles (bb:paintRect), glyph
bitmaps (bb:colorblitFrom) and inversion. Everything else here (discs, rings,
thick round-capped lines, grey levels) is built from those, so it works on any
KOReader build.

Colours: D.BLACK, D.WHITE, D.grey(f) with f = 0 (white) .. 1 (black). The
panel shows 16 levels; D.grey snaps to them.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local RenderText = require("ui/rendertext")
local TextWidget = require("ui/widget/textwidget")

local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local floor, ceil, max, min, sqrt = math.floor, math.ceil, math.max, math.min, math.sqrt

local D = { BLACK = BLACK, WHITE = WHITE }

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
-- file: a font in <plugin>/fonts/, or a list of them (first one present wins);
-- fallback: a font KOReader ships, used when none of them is installed.
local function font_name(file, fallback, override)
    if override and file_exists(override) then return path_to_font_name(override) end
    local list = type(file) == "table" and file or { file }
    for _, f in ipairs(list) do
        local path = PLUGIN_DIR .. "/fonts/" .. f
        if file_exists(path) then return path_to_font_name(path) end
    end
    return fallback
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

-- A glyph bitmap stretched (nearest neighbour) to nw x nh: a new buffer of the
-- same type, to free with :free(). Built from one-pixel rows (and columns
-- when the width changes) with blitFrom, which KOReader does in C, so it is
-- far quicker than Blitbuffer:scale()'s per-pixel Lua loop.
local function stretch_bb(src, nw, nh)
    local sw, sh = src:getWidth(), src:getHeight()
    nw, nh = max(1, floor(nw + 0.5)), max(1, floor(nh + 0.5))
    local tall = Blitbuffer.new(sw, nh, src:getType())
    for y = 0, nh - 1 do
        tall:blitFrom(src, 0, y, 0, min(sh - 1, floor((y + 0.5) * sh / nh)), sw, 1)
    end
    if nw == sw then return tall end
    local out = Blitbuffer.new(nw, nh, src:getType())
    for x = 0, nw - 1 do
        out:blitFrom(tall, x, 0, min(sw - 1, floor((x + 0.5) * sw / nw)), 0, 1, nh)
    end
    tall:free()
    return out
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
local function draw_cells(bb, m, text, cx, baseline, color)
    local x = cx - cells_width(m, text) / 2
    for i = 1, #text do
        local ch = text:sub(i, i)
        local cell = (ch == ":") and m.colon_cell or m.cell
        local g = own_glyph(m, ch)
        if g then
            local gw, gh = g.bb:getWidth(), g.bb:getHeight()
            bb:colorblitFrom(g.bb, floor(x + (cell - gw) / 2), floor(baseline - g.t), 0, 0, gw, gh, color or BLACK)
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

local function draw_text(bb, face, text, cx, cy, bold, color)
    local tw = TextWidget:new{ text = text, face = face, bold = bold, fgcolor = color or BLACK }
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


-- ---------------------------------------------------------------- shapes

-- Grey by darkness f (0 white .. 1 black), snapped to the panel's 16 levels.
function D.grey(f)
    f = max(0, min(1, f))
    return Blitbuffer.gray(floor(f * 15 + 0.5) / 15)
end

-- Clipped filled rectangle (bb:paintRect may not clip negative origins).
function D.rect(bb, x, y, w, h, c)
    x, y, w, h = floor(x), floor(y), floor(w), floor(h)
    local bw, bh = bb:getWidth(), bb:getHeight()
    if x < 0 then w = w + x; x = 0 end
    if y < 0 then h = h + y; y = 0 end
    if x + w > bw then w = bw - x end
    if y + h > bh then h = bh - y end
    if w > 0 and h > 0 then bb:paintRect(x, y, w, h, c or BLACK) end
end

-- Outline of a rectangle, `t` px thick.
function D.frame(bb, x, y, w, h, t, c)
    D.rect(bb, x, y, w, t, c); D.rect(bb, x, y + h - t, w, t, c)
    D.rect(bb, x, y, t, h, c); D.rect(bb, x + w - t, y, t, h, c)
end

-- Filled disc, drawn as one rectangle per pixel row.
function D.disc(bb, cx, cy, r, c)
    if r <= 0 then return end
    local r2 = r * r
    for dy = -floor(r), floor(r) do
        local hw = sqrt(max(0, r2 - dy * dy))
        D.rect(bb, cx - hw, cy + dy, 2 * hw + 1, 1, c)
    end
end

-- Ring between radii r_in < r_out (outlined circle when r_out - r_in is small).
function D.ring(bb, cx, cy, r_out, r_in, c)
    if r_in <= 0 then return D.disc(bb, cx, cy, r_out, c) end
    local ro2, ri2 = r_out * r_out, r_in * r_in
    for dy = -floor(r_out), floor(r_out) do
        local yy = dy * dy
        local xo = sqrt(max(0, ro2 - yy))
        if yy >= ri2 then
            D.rect(bb, cx - xo, cy + dy, 2 * xo + 1, 1, c)
        else
            local xi = sqrt(ri2 - yy)
            D.rect(bb, cx - xo, cy + dy, xo - xi + 1, 1, c)
            D.rect(bb, cx + xi, cy + dy, xo - xi + 1, 1, c)
        end
    end
end

-- Thick straight line with round caps (a capsule), width w. One rect per
-- pixel row: the row's x-range is the union of the two end discs and the band
-- around the segment (no per-row tables or closures: called a lot).
function D.line(bb, x0, y0, x1, y1, w, c)
    local r = max(0.5, w / 2)
    local r2 = r * r
    local dx, dy = x1 - x0, y1 - y0
    local len2 = dx * dx + dy * dy
    local L = sqrt(len2)
    for y = floor(min(y0, y1) - r), ceil(max(y0, y1) + r) do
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
            local ey = y - y0
            local xa, xb
            if dy == 0 then
                if ey * ey <= r2 then xa, xb = min(x0, x1), max(x0, x1) end
            else
                -- |cross| <= r*L, cross(x) = (x - x0)*dy - ey*dx
                xa = (-r * L + ey * dx) / dy + x0
                xb = (r * L + ey * dx) / dy + x0
                if xa > xb then xa, xb = xb, xa end
                -- 0 <= dot <= len2, dot(x) = (x - x0)*dx + ey*dy
                if dx ~= 0 then
                    local ta = (-ey * dy) / dx + x0
                    local tb = (len2 - ey * dy) / dx + x0
                    if ta > tb then ta, tb = tb, ta end
                    if ta > xa then xa = ta end
                    if tb < xb then xb = tb end
                elseif ey * dy < 0 or ey * dy > len2 then
                    xa = nil
                end
            end
            if xa and xb >= xa then lo, hi = min(lo, xa), max(hi, xb) end
        end
        if hi >= lo then D.rect(bb, lo, y, hi - lo + 1, 1, c) end
    end
end

-- Point at `angle` (radians, 0 = 12 o'clock, clockwise) and radius r from (cx, cy).
function D.polar(cx, cy, r, angle)
    return cx + r * math.sin(angle), cy - r * math.cos(angle)
end

-- ---------------------------------------------------------------- text

-- Face of roughly `px` line height for a font file (or fallback name).
function D.face(file, fallback, px, override)
    local name = font_name(file, fallback, override)
    local pf = get_face(name, PROBE, fallback)
    local lh = pf.ftsize:getHeightAndAscender()
    return get_face(name, max(8, floor(PROBE * px / max(1, lh))), fallback)
end

-- Size of `text` in `face`.
function D.text_size(face, text)
    local tw = TextWidget:new{ text = text, face = face }
    local sz = tw:getSize()
    tw:free()
    return sz.w, sz.h
end

-- Draw text. align: "center" (x = centre), "left" (x = left), "right" (x = right).
-- y is the vertical centre of the line box. Returns width, height.
function D.text(bb, face, text, x, y, align, color)
    local tw = TextWidget:new{ text = text, face = face, fgcolor = color or BLACK }
    local sz = tw:getSize()
    local lx = x
    if align == "center" or align == nil then lx = x - sz.w / 2
    elseif align == "right" then lx = x - sz.w end
    tw:paintTo(bb, floor(lx), floor(y - sz.h / 2))
    tw:free()
    return sz.w, sz.h
end

-- Draw text with its baseline at y (useful to align different sizes).
function D.text_baseline(bb, face, text, x, baseline, align, color)
    local tw = TextWidget:new{ text = text, face = face, fgcolor = color or BLACK }
    local sz = tw:getSize()
    local lx = x
    if align == "center" or align == nil then lx = x - sz.w / 2
    elseif align == "right" then lx = x - sz.w end
    tw:paintTo(bb, floor(lx), floor(baseline - tw:getBaseline()))
    tw:free()
    return sz.w, sz.h
end

D.PLUGIN_DIR = PLUGIN_DIR
D.PROBE = PROBE
D.file_exists = file_exists
D.path_to_font_name = path_to_font_name
D.font_name = font_name
D.get_face = get_face
D.own_glyph = own_glyph
D.free_glyphs = free_glyphs
D.fit_digits = fit_digits
D.stretch_bb = stretch_bb
D.cells_width = cells_width
D.draw_cells = draw_cells
D.baseline_for = baseline_for
D.fit_text = fit_text
D.draw_text = draw_text
D.outline = outline

return D
