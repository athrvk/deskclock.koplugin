--[[
PC preview of clock faces, without KOReader.

Loads the real deskclock_draw.lua / deskclock_logic.lua / face modules with
small stand-ins for KOReader's blitbuffer, fonts and TextWidget. Every pixel
operation is recorded (rects, glyphs, text runs) to an .ops file, which
render.py draws with Pillow using the same font files.

Text metrics come from metrics.lua (written by render.py), so layouts measure
the same widths the renderer draws.
]]

local M = {}

local METRICS = dofile(assert(os.getenv("DC_METRICS"), "DC_METRICS not set"))
local ops = {}

local function esc(s) return (tostring(s):gsub("[\t\n\\]", { ["\t"] = "\\t", ["\n"] = "\\n", ["\\"] = "\\\\" })) end
local function emit(...) local t = { ... }; for i = 1, #t do t[i] = esc(t[i]) end; ops[#ops + 1] = table.concat(t, "\t") end

-- ------------------------------------------------------------ colours
local function lum(c) if type(c) == "table" then return c.v end return 0 end
local function color(v) return { v = v } end
local Blitbuffer = {
    COLOR_BLACK = color(0), COLOR_WHITE = color(255),
    COLOR_DARK_GRAY = color(0x44), COLOR_GRAY = color(0x88), COLOR_LIGHT_GRAY = color(0xCC),
    COLOR_GRAY_5 = color(0x55), COLOR_GRAY_9 = color(0x99), COLOR_GRAY_B = color(0xBB), COLOR_GRAY_E = color(0xEE),
}
function Blitbuffer.gray(level) return color(255 - math.floor(255 * level + 0.5)) end

-- ------------------------------------------------------------ fonts
local function base(name) return (tostring(name):match("([^/]+)$")) end
local function metrics_for(name)
    local m = METRICS.fonts[base(name)] or METRICS.fonts[METRICS.alias[base(name)] or ""]
    return m, m and m.file_key or METRICS.alias[base(name)]
end

-- Real glyph pixels, for code that reads them (deskclock_chalk.lua): .data and
-- .stride load the bitmap render.py drew. One that isn't there yet is blank and
-- goes on the need list; render.py draws it and runs the preview again.
local ffi = require("ffi")
local PIX = os.getenv("DC_METRICS"):match("^(.*)/") .. "/glyphs"
local pix_cache, need = {}, {}
local function glyph_pixels(g)
    local id = ("%s@%d@%d@%dx%d"):format(g.face.key, g.face.size, g.code, g.w, g.h)
    local p = pix_cache[id]
    if not p then
        p = ffi.new("uint8_t[?]", g.w * g.h)
        local f = io.open(PIX .. "/" .. id .. ".raw", "rb")
        if f then
            local s = f:read("*a"); f:close()
            ffi.copy(p, s, math.min(#s, g.w * g.h))
        else
            need[#need + 1] = table.concat({ g.face.key, g.face.size, g.code, g.w, g.h }, "\t")
        end
        pix_cache[id] = p
    end
    return p
end
function M.flush_need(path)
    local f = assert(io.open(path, "w")); f:write(table.concat(need, "\n")); f:close()
end

local glyph_bb_mt = { __index = function(self, k)
    if k == "data" then return glyph_pixels(self) end
    if k == "stride" then return self.w end
    return rawget(getmetatable(self).methods, k)
end, methods = {
    getWidth = function(self) return self.w end,
    getHeight = function(self) return self.h end,
    getType = function() return 1 end,
    free = function() end,
} }

-- Blitbuffer.new: a buffer that only remembers which glyph was copied into
-- it (D.stretch_bb copies one glyph, row by row), drawn stretched to w x h.
local stretch_mt = { __index = {
    getWidth = function(self) return self.w end,
    getHeight = function(self) return self.h end,
    getType = function() return 1 end,
    free = function() end,
    blitFrom = function(self, src) self.src = src.src or src end,
} }
function Blitbuffer.new(w, h)
    return setmetatable({ w = w, h = h }, { __index = function(self, k)
        if k == "data" then       -- drawn pixel by pixel: make it a real buffer
            self.data = ffi.new("uint8_t[?]", w * h)
            return self.data
        end
        if k == "stride" then return w end
        return stretch_mt.__index[k]
    end })
end
Blitbuffer.TYPE_BB8 = 1

local function make_face(name, size)
    local m, key = metrics_for(name)
    if not m then error("mock: unknown font " .. tostring(name)) end
    local face = { name = name, key = m.key, size = size, m = m }
    local s = size / 1000
    local function ch(code) return m.chars[code] or m.chars[63] end
    face.ftsize = {
        getHeightAndAscender = function() return (m.asc + m.desc) * s, m.asc * s end,
        hasGlyph = function(_, code) return m.chars[code] ~= nil end,
        renderGlyph = function(_, code)
            local c = ch(code)
            local w, h = math.max(1, math.floor(c.w * s + 0.5)), math.max(1, math.floor(c.h * s + 0.5))
            return { bb = setmetatable({ w = w, h = h, code = code, face = face }, glyph_bb_mt),
                l = math.floor(c.l * s + 0.5), t = math.floor(c.t * s + 0.5), ax = c.ax * s }
        end,
    }
    face.advance = function(text)
        local w = 0
        for _, code in utf8_codes(text) do w = w + ch(code).ax * s end
        return w
    end
    return face
end

function utf8_codes(s)
    local i, n = 1, #s
    return function()
        if i > n then return nil end
        local c = s:byte(i)
        local len = c < 0x80 and 1 or c < 0xE0 and 2 or c < 0xF0 and 3 or 4
        local code = c
        if len > 1 then
            code = c % (2 ^ (7 - len))
            for k = 1, len - 1 do code = code * 64 + s:byte(i + k) % 64 end
        end
        local at = i
        i = i + len
        return at, math.floor(code)
    end
end

local face_cache = {}
local Font = {}
function Font:getFace(name, size)
    size = math.max(1, math.floor(size))
    local k = tostring(name) .. "@" .. size
    if not face_cache[k] then face_cache[k] = make_face(name, size) end
    return face_cache[k]
end

local RenderText = {}
function RenderText:getGlyph(face, code) return face.ftsize:renderGlyph(code) end

local TextWidget = {}
TextWidget.__index = TextWidget
function TextWidget:new(o)
    o = setmetatable(o or {}, TextWidget)
    local hgt, asc = o.face.ftsize:getHeightAndAscender()
    o._w, o._h, o._asc = math.ceil(o.face.advance(o.text or "")), math.ceil(hgt), asc
    return o
end
function TextWidget:getSize() return { w = self._w, h = self._h } end
function TextWidget:getBaseline() return math.floor(self._asc + 0.5) end
function TextWidget:paintTo(_, x, y)
    emit("text", self.face.key, self.face.size, math.floor(x), math.floor(y + self._asc + 0.5),
        lum(self.fgcolor or Blitbuffer.COLOR_BLACK), self.text or "")
end
function TextWidget:free() end

-- ------------------------------------------------------------ target bb
local masks = 0
function M.new_bb(W, H)
    local bb = { W = W, H = H }
    function bb:getWidth() return W end
    function bb:getHeight() return H end
    function bb:paintRect(x, y, w, h, c) emit("rect", x, y, w, h, lum(c)) end
    function bb:colorblitFrom(g, x, y, _, _, _, _, c)
        if rawget(g, "data") then
            masks = masks + 1
            local name = ("mask%d.raw"):format(masks)
            if M.mask_dir then
                local f = assert(io.open(M.mask_dir .. "/" .. name, "wb"))
                f:write(ffi.string(g.data, g.w * g.h)); f:close()
            end
            emit("mask", name, x, y, g.w, g.h, lum(c))
        elseif g.src then
            emit("sglyph", g.src.face.key, g.src.face.size, g.src.code, x, y, g.w, g.h, lum(c))
        else
            emit("glyph", g.face.key, g.face.size, g.code, x, y, lum(c))
        end
    end
    function bb:invertRect(x, y, w, h) emit("invert", x, y, w, h) end
    return bb
end

-- ------------------------------------------------------------ module loader
local stubs = {
    ["ffi/blitbuffer"] = Blitbuffer,
    ["ui/font"] = Font,
    ["ui/rendertext"] = RenderText,
    ["ui/widget/textwidget"] = TextWidget,
    ["logger"] = { info = function() end, warn = function(...) io.stderr:write("WARN ", table.concat({ ... }, " "), "\n") end,
        err = function(...) io.stderr:write("ERR ", table.concat({ ... }, " "), "\n") end, dbg = function() end },
}
for k, v in pairs(stubs) do package.loaded[k] = v end

function M.flush(path)
    local f = assert(io.open(path, "w"))
    f:write(table.concat(ops, "\n"), "\n")
    f:close()
    ops = {}
end

function M.discard() ops = {} end

M.Blitbuffer = Blitbuffer
return M
