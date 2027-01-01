--[[
Desk clock: chalk lettering for the Chalkboard face.

Turns font glyphs into chalk drawings, pixel by pixel, once per character:
  Chalk.block(glyph_bb, o)  a big hatched numeral with a drawn 3-D edge
  Chalk.text(face, text, o) a word rubbed in with the side of the chalk
  Chalk.stroke(w, h, dash)  a ruled line, optionally dashed
  Chalk.drawn(w, h, ...)    whatever a function draws with rectangles
Each returns an 8-bit Blitbuffer holding the chalk (0 none .. 255 solid), to be
painted with bb:colorblitFrom(..., WHITE) on black and freed with :free().

The grain is a fixed noise tile (no math.random), so the same character always
looks the same and a minute change only redraws the digits that changed.
]]

local Blitbuffer = require("ffi/blitbuffer")
local ffi = require("ffi")
local band = require("bit").band
local floor, max, min, sin, abs = math.floor, math.max, math.min, math.sin, math.abs

local Chalk = {}

-- ---------------------------------------------------------------- pixels

local function new_mask(w, h)
    local bb = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
    return bb, ffi.cast("uint8_t *", bb.data), tonumber(bb.stride)
end

local function pixels(bb)
    return ffi.cast("const uint8_t *", bb.data), tonumber(bb.stride)
end

-- ---------------------------------------------------------------- grain

local N, M = 256, 255                -- tile size (a power of two) and its mask
local grain, cloud                   -- fine speckle / soft patches, 0 .. 1

-- Averages an N x N wrapping tile over (2r+1) squares, then spreads the
-- values evenly over 0 .. 1 by rank, so a threshold t covers a share t.
local function soften(src, r)
    local tmp, out = ffi.new("float[?]", N * N), ffi.new("float[?]", N * N)
    for y = 0, N - 1 do
        local s = 0
        for d = -r, r do s = s + src[y * N + band(d, M)] end
        for x = 0, N - 1 do
            tmp[y * N + x] = s
            s = s + src[y * N + band(x + r + 1, M)] - src[y * N + band(x - r, M)]
        end
    end
    local div = (2 * r + 1) * (2 * r + 1)
    for x = 0, N - 1 do
        local s = 0
        for d = -r, r do s = s + tmp[band(d, M) * N + x] end
        for y = 0, N - 1 do
            out[y * N + x] = max(0, min(1, s / div))
            s = s + tmp[band(y + r + 1, M) * N + x] - tmp[band(y - r, M) * N + x]
        end
    end
    local count = ffi.new("int[?]", 1025)
    for i = 0, N * N - 1 do
        local b = floor(out[i] * 1024)
        count[b] = count[b] + 1
    end
    local sum = 0
    for b = 0, 1024 do sum = sum + count[b]; count[b] = sum end
    for i = 0, N * N - 1 do out[i] = count[floor(out[i] * 1024)] / (N * N) end
    return out
end

local function make_grain()
    if grain then return end
    local white = ffi.new("float[?]", N * N)
    local seed = 20261213
    for i = 0, N * N - 1 do
        seed = (seed * 1103515245 % 2147483648 + 12345) % 2147483648
        white[i] = floor(seed / 65536) % 1024 / 1024
    end
    grain, cloud = soften(white, 1), soften(white, 9)
end

-- Chalk left at tile position i by pressure p (0 .. 1): speckled, soft-edged.
local function deposit(i, p)
    local v = (p - grain[i]) * 4 + 0.5 + (cloud[i] - 0.5) * 0.9
    if v <= 0 then return 0 elseif v >= 1 then return 255 end
    return floor(v * 255)
end

-- ---------------------------------------------------------------- distance

-- For every pixel set in `on` (w x h bytes), its distance to the nearest
-- unset pixel, in thirds of a pixel (two-pass chamfer). The outermost rows
-- and columns are not looked at: they count as "far from anything unset".
local FAR = 30000
local function distances(on, w, h)
    local d = ffi.new("int16_t[?]", w * h)
    for x = 0, w - 1 do d[x], d[(h - 1) * w + x] = FAR, FAR end
    for y = 0, h - 1 do d[y * w], d[y * w + w - 1] = FAR, FAR end
    for y = 1, h - 2 do
        for i = y * w + 1, y * w + w - 2 do
            if on[i] ~= 0 then
                d[i] = min(min(d[i - 1], d[i - w]) + 3, min(d[i - w - 1], d[i - w + 1]) + 4)
            end
        end
    end
    for y = h - 2, 1, -1 do
        for i = y * w + w - 2, y * w + 1, -1 do
            if on[i] ~= 0 then
                d[i] = min(d[i], min(d[i + 1], d[i + w]) + 3, min(d[i + w + 1], d[i + w - 1]) + 4)
            end
        end
    end
    return d
end

-- ---------------------------------------------------------------- numerals

-- o: fat (px added all round), depth (3-D edge, towards the lower right),
--    line (outline width), gap (board left between front and edge),
--    tall (vertical stretch), pitch (hatch spacing), seed (shifts the grain, so digits differ).
-- Returns mask, ox, oy: where the glyph's own top-left corner lies in it.
function Chalk.block(src, o)
    make_grain()
    local sw, sh0 = src:getWidth(), src:getHeight()
    local tall = o.tall or 1
    local sh = floor(sh0 * tall + 0.5)
    local sp, sst = pixels(src)
    local fat, depth = floor(o.fat + 0.5), floor(o.depth + 0.5)
    local pad = fat + 3
    local w, h = sw + 2 * pad + depth, sh + 2 * pad + depth

    -- the front: the glyph, fattened (= not further than `fat` from it)
    local off = ffi.new("uint8_t[?]", w * h)
    for y = 1, h - 2 do for x = 1, w - 2 do off[y * w + x] = 1 end end
    for y = 0, sh - 1 do
        local row = min(sh0 - 1, floor(y / tall)) * sst
        for x = 0, sw - 1 do
            if sp[row + x] > 127 then off[(y + pad) * w + x + pad] = 0 end
        end
    end
    local away = distances(off, w, h)
    local front = ffi.new("uint8_t[?]", w * h)
    for y = 1, h - 2 do
        for x = 1, w - 2 do
            local i = y * w + x
            if away[i] <= fat * 3 then front[i] = 1 end
        end
    end

    -- the edge: the front swept `depth` px down-right; step = how far swept
    local step = ffi.new("int16_t[?]", w * h)
    local solid = ffi.new("uint8_t[?]", w * h)
    for y = 1, h - 2 do
        for x = 1, w - 2 do
            local i = y * w + x
            if front[i] ~= 0 then
                solid[i] = 1
            else
                local j = i - w - 1
                if solid[j] ~= 0 and step[j] < depth then
                    solid[i] = 1
                    step[i] = step[j] + 1
                end
            end
        end
    end

    local din, dall = distances(front, w, h), distances(solid, w, h)
    local out, op, ost = new_mask(w, h)
    local line, gap, pitch, seed = o.line * 3, o.gap * 3, o.pitch, o.seed or 0
    -- how far each pixel of the edge is from the front
    local side = ffi.new("uint8_t[?]", w * h)
    for i = 0, w * h - 1 do side[i] = 1 - front[i] end
    local dside = distances(side, w, h)

    -- pressure of each hatch stroke (they run at most this far)
    local press = {}
    for k = -8, floor((w + h) / pitch) + 8 do
        press[k] = 0.50 + 0.12 * sin(k * 2.4 + seed) + 0.08 * sin(k * 5.1)
    end

    for y = 1, h - 2 do
        local wob = sin(y * 0.021 + seed) * 5 + sin(y * 0.047 + seed * 2) * 2.5
        local ny = band(y + seed * 37, M) * N
        for x = 1, w - 2 do
            local i = y * w + x
            if solid[i] ~= 0 then
                local n = ny + band(x + seed * 91, M)
                local rough = (grain[n] - 0.5) * 5 + (cloud[n] - 0.5) * 5
                local p
                if front[i] ~= 0 then
                    if din[i] + rough <= line then
                        p = 0.93
                    else
                        -- hatching, leaning like "/", pressed unevenly
                        local s = (x * 0.80 + y * 0.60 + wob) / pitch
                        local k = floor(s)
                        local f = s - k
                        p = (press[k] or 0.5) + 0.95 * (0.5 - 2 * abs(f - 0.5))
                    end
                elseif dside[i] > gap + rough * 0.5 or step[i] > depth - o.line then
                    if dall[i] + rough <= line * 0.8 then
                        p = 0.80
                    else
                        local s = (y - x * 0.35 + wob) / (pitch * 0.8)
                        local f = s - floor(s)
                        p = 0.02 + 0.50 * (1 - 2 * abs(f - 0.5))
                    end
                end
                if p then op[y * ost + x] = deposit(n, p) end
            end
        end
    end
    return out, pad, pad
end

-- ---------------------------------------------------------------- words

-- o: rotate (true: reads bottom to top), track (extra px between letters),
--    pressure (0 .. 1), seed, plain (true: solid letters, no chalk).
-- ASCII only. Returns the mask, cropped to the ink, and the baseline's
-- distance from its top (from its left if rotated).
function Chalk.text(face, text, o)
    if not o.plain then make_grain() end
    local glyphs, pen, x0, x1, top, bottom = {}, 0, math.huge, 0, 0, 0
    for i = 1, #text do
        local ok, g = pcall(face.ftsize.renderGlyph, face.ftsize, text:byte(i), false)
        if ok and g then
            local gw, gh = g.bb:getWidth(), g.bb:getHeight()
            glyphs[#glyphs + 1] = { g, floor(pen + g.l + 0.5) }
            if gw > 0 then
                x0, x1 = min(x0, floor(pen + g.l + 0.5)), max(x1, floor(pen + g.l + 0.5) + gw)
                top, bottom = max(top, g.t), max(bottom, gh - g.t)
            end
            pen = pen + g.ax + (o.track or 0)
        end
    end
    if x1 <= x0 then x0, x1 = 0, 1 end
    local w, h = max(1, x1 - x0), max(1, top + bottom)
    local out, op, ost
    if o.rotate then out, op, ost = new_mask(h, w) else out, op, ost = new_mask(w, h) end
    local seed, p0 = o.seed or 0, o.pressure or 0.8
    for _, e in ipairs(glyphs) do
        local g, gx = e[1], e[2] - x0
        local gp, gst = pixels(g.bb)
        local gy = top - g.t
        for y = 0, g.bb:getHeight() - 1 do
            for x = 0, g.bb:getWidth() - 1 do
                local a = gp[y * gst + x]
                if a > 0 then
                    local px, py = gx + x, gy + y
                    if o.rotate then px, py = py, w - 1 - px end
                    local at = py * ost + px
                    if not o.plain then
                        local n = band(py + seed * 37, M) * N + band(px + seed * 91, M)
                        a = floor(deposit(n, p0) * a / 255)
                    end
                    op[at] = max(op[at], a)
                end
            end
        end
        g.bb:free()
    end
    return out, top
end

-- ---------------------------------------------------------------- drawings

-- draw(to) paints on a w x h board with the drawing toolkit (D.rect, D.line):
-- what it paints in the colour `ink` becomes chalk, anything else rubs it out.
function Chalk.drawn(w, h, ink, pressure, seed, draw)
    make_grain()
    local out, op, ost = new_mask(w, h)
    draw({
        getWidth = function() return w end,
        getHeight = function() return h end,
        paintRect = function(_, x, y, rw, rh, c)
            for py = y, y + rh - 1 do
                for px = x, x + rw - 1 do
                    local n = band(py + seed * 37, M) * N + band(px + seed * 91, M)
                    op[py * ost + px] = c == ink and deposit(n, pressure) or 0
                end
            end
        end,
    })
    return out
end

-- ---------------------------------------------------------------- lines

-- A ruled chalk line filling w x h along its longer side; dash = { on, off }.
function Chalk.stroke(w, h, dash, seed)
    make_grain()
    w, h, seed = max(1, floor(w)), max(1, floor(h)), seed or 0
    local out, op, ost = new_mask(w, h)
    local tall = h > w
    local thick = tall and w or h
    for y = 0, h - 1 do
        for x = 0, w - 1 do
            local along, across = x, y
            if tall then along, across = y, x end
            local n = band(y + seed * 37, M) * N + band(x + seed * 91, M)
            local edge = min(across + 1, thick - across) / (thick / 2)
            local on = true
            if dash then
                local f = along % (dash[1] + dash[2])
                on = f < dash[1] + (cloud[n] - 0.5) * thick
            end
            if on then op[y * ost + x] = deposit(n, 0.45 + 0.5 * min(1, edge)) end
        end
    end
    return out
end

return Chalk
