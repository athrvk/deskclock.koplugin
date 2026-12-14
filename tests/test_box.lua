-- My day: finding the clock's box in a picture (deskclock_box.lua).
-- Run: cd tests && luajit test_box.lua
-- fixtures/grid-*.txt are real pictures from a TRMNL server, text blanked:
-- "W H", then "<equal rows> <runs>", a run is a hex digit (grey / 17) and a length.
package.path = "./?.lua;../?.lua;" .. package.path
local ffi = require("ffi")
local Box = require("deskclock_box")

local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else
        fail = fail + 1
        print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b)))
    end
end
local W, H, PAD = 1648, 1236, 16   -- PAD: spare bytes after each row, as bitmaps may have

-- A picture with its own drawing functions. All drawing is clipped.
local Pic = {}
Pic.__index = Pic
local function pic(w, h, grey)
    local p = setmetatable({ w = w or W, h = h or H }, Pic)
    p.stride = p.w + PAD
    p.px = ffi.new("uint8_t[?]", p.stride * p.h, 0)   -- the spare bytes are black
    return p:rect(0, 0, p.w, p.h, grey or 255)
end
function Pic:rect(x, y, w, h, grey)
    for j = math.max(0, y), math.min(self.h, y + h) - 1 do
        for i = math.max(0, x), math.min(self.w, x + w) - 1 do self.px[j * self.stride + i] = grey end
    end
    return self
end
-- t: frame, r: ring (default: the same)
function Pic:marker(x, y, w, h, t, r)
    t = t or 14; r = r or t
    return self:rect(x, y, w, h, 0):rect(x + t, y + t, w - 2 * t, h - 2 * t, 255)
        :rect(x + t + r, y + t + r, w - 2 * (t + r), h - 2 * (t + r), 0)
end
-- Rows of short strokes: stands in for text.
function Pic:text(x, y, w, h, grey, size)
    size = size or 30
    for j = y, y + h - size, size * 2 do
        for i = x, x + w - size, size do
            self:rect(i, j, math.max(2, math.floor(size / 8)), size, grey):rect(i, j + math.floor(size / 2), math.floor(size * 0.6), 3, grey)
        end
    end
    return self
end
function Pic:noise(n)
    math.randomseed(7)
    for j = 0, self.h - 1 do for i = 0, self.w - 1 do
        local k = j * self.stride + i
        self.px[k] = math.max(0, math.min(255, self.px[k] + math.random(-n, n)))
    end end
    return self
end
function Pic:find() return Box.find(self.px, self.w, self.h, self.stride) end

local function show(b) return b and ("%d,%d %dx%d"):format(b.x, b.y, b.w, b.h) or "none" end
local function finds(p, want, msg) local b, why = p:find(); eq(show(b), want, msg .. (why and " (" .. why .. ")" or "")) end
local function refuses(p, want, msg)
    local b, why = p:find()
    eq(show(b), "none", msg); eq(why, want, msg .. ": reason")
end
local NONE, MANY, HURT, SMALL = "no clock box in the picture", "more than one clock box", "the clock box is damaged", "the clock box is too small"

-- real pictures
local function fixture(name)
    local f = assert(io.open("fixtures/grid-" .. name .. ".txt", "rb"))
    local p = pic(f:read("*n", "*n")); f:read("*l")
    local y = 0
    for line in f:lines() do
        local rows, runs = line:match("^(%d+) (.+)$")
        local x = 0
        for grey, n in runs:gmatch("(%x)(%d+)") do n = tonumber(n); p:rect(x, y, n, tonumber(rows), tonumber(grey, 16) * 17); x = x + n end
        assert(x == p.w, "broken fixture"); y = y + tonumber(rows)
    end
    f:close(); assert(y == p.h, "broken fixture")
    return p
end
finds(fixture("1-left"), "33,33 775x1170", "real: left")
finds(fixture("2-right"), "842,33 773x1170", "real: right")
finds(fixture("6-full"), "31,31 1586x1174", "real: full")
refuses(fixture("3-top"), SMALL, "real: top half")
refuses(fixture("4-quarter"), SMALL, "real: a quarter")
refuses(fixture("7-no-clock"), NONE, "real: no clock")

-- drawn: where and how big
finds(pic():marker(33, 33, 775, 1170), "33,33 775x1170", "left")
finds(pic():marker(842, 33, 773, 1170), "842,33 773x1170", "right")
finds(pic():marker(0, 0, W, H), "0,0 1648x1236", "the whole screen, up to the edges")
for d = 0, 3 do
    finds(pic():marker(33 + d, 33 + d, 775, 1170), ("%d,%d 775x1170"):format(33 + d, 33 + d), "moved by " .. d)
    finds(pic():marker(33, 33, 775 + d, 1170 - d), ("33,33 %dx%d"):format(775 + d, 1170 - d), "size changed by " .. d)
end
finds(pic():marker(33, 33, 742, 1113), "33,33 742x1113", "just big enough")
refuses(pic():marker(33, 33, 741, 1170), SMALL, "just too narrow"); refuses(pic():marker(33, 33, 775, 1112), SMALL, "just too low")
finds(pic(1236, 1648):marker(33, 33, 1170, 1580), "33,33 1170x1580", "upright screen")

-- drawn: how it is made
for _, t in ipairs{ 7, 8, 10, 20, 36 } do finds(pic():marker(33, 33, 775, 1170, t), "33,33 775x1170", "frame of " .. t) end
finds(pic():marker(33, 33, 775, 1170, 14, 16), "33,33 775x1170", "frame and ring a little different")
refuses(pic():marker(33, 33, 775, 1170, 3), NONE, "hairlines"); refuses(pic():marker(33, 33, 775, 1170, 8, 16), NONE, "ring twice the frame")
refuses(pic():marker(33, 33, 775, 1170, 90), NONE, "frame far too thick")
finds(pic():marker(33, 33, 775, 1170):noise(10), "33,33 775x1170", "noise of 10 greys")
finds(pic(nil, nil, 221):marker(33, 33, 775, 1170), "33,33 775x1170", "on light grey")

-- not a box
refuses(pic():rect(33, 33, 775, 1170, 0):rect(41, 49, 759, 1138, 255):rect(49, 65, 743, 1106, 0), HURT, "top and bottom twice as thick as the sides")
refuses(pic(), NONE, "all white"); refuses(pic(nil, nil, 0), NONE, "all black"); refuses(pic(nil, nil, 128):noise(120), NONE, "pure noise")
refuses(pic():rect(33, 33, 775, 1170, 0), NONE, "just a black card")
refuses(pic():rect(33, 33, 775, 1170, 0):rect(47, 47, 747, 1142, 255):rect(61, 61, 719, 1114, 60), HURT, "dark grey middle")
do  -- tables: lines in every size, and a black head
    local p = pic():text(60, 60, 1500, 1100, 0)
    for i = 0, 8 do p:rect(40 + i * 190, 40, 8, 1150, 0):rect(40, 40 + i * 140, 1528, 8, 0) end
    refuses(p, NONE, "a table")
    refuses(pic():rect(33, 33, 775, 1170, 0):rect(47, 47, 747, 1142, 255):rect(61, 61, 719, 100, 0):text(80, 200, 680, 900, 0), HURT, "framed table with a black head")
end
refuses(pic():marker(33, 33, 775, 1170):rect(33, 33, 14, 1170, 255), NONE, "frame: a whole side is missing")
refuses(pic():marker(33, 33, 775, 1170):rect(33, 1189, 775, 14, 255), HURT, "frame: the bottom is missing")
refuses(pic():marker(-8, 33, 775, 1170), NONE, "cut at the left edge"); refuses(pic():marker(33, 90, 775, 1170), HURT, "cut at the bottom edge")
refuses(pic():marker(33, -20, 775, 1170), HURT, "cut at the top edge")
refuses(pic():marker(33, 33, 775, 1170):rect(300, 33, 60, 14, 255), HURT, "a gap in the frame"); refuses(pic():marker(33, 33, 775, 1170):rect(33, 700, 14, 30, 255), HURT, "a short gap at the side")
refuses(pic():marker(33, 33, 775, 1170):rect(600, 47, 60, 14, 0), HURT, "a bridge over the ring")
refuses(pic():marker(33, 33, 775, 1170):rect(40, 1110, 761, 86, 221), HURT, "a title bar over it")
refuses(pic():marker(33, 33, 775, 1170):rect(61, 1089, 719, 86, 221), HURT, "a title bar inside it")
refuses(pic():marker(33, 33, 775, 1170):text(200, 500, 400, 200, 255), HURT, "text in the middle")
refuses(pic():marker(33, 33, 775, 1170):text(100, 1000, 200, 24, 255, 24), HURT, "one small line of text")

-- two boxes: one of them would stay on the screen
refuses(pic():marker(33, 33, 775, 1170):marker(842, 33, 773, 1170), MANY, "two boxes")
refuses(pic():marker(33, 33, 775, 1170):marker(842, 33, 773, 569), MANY, "a second, small one")
refuses(pic():marker(842, 33, 773, 1170):marker(33, 635, 775, 568), MANY, "a small one on the left")
refuses(pic():marker(33, 33, 775, 1170):marker(842, 33, 773, 1170):rect(842, 1100, 773, 136, 221), MANY, "the second one is damaged")
refuses(pic():marker(33, 33, 775, 1170):marker(842, 33, 773, 1170):text(1000, 500, 400, 200, 255), MANY, "the second one has text in it")
refuses(pic():marker(33, 33, 775, 1170):marker(842, 33, 830, 1170), MANY, "the second one is cut at the right edge")
refuses(pic():marker(33, 33, 775, 568):marker(33, 635, 775, 620), MANY, "two above each other, the lower one cut")
refuses(pic():marker(33, 33, 775, 1170):marker(200, 300, 400, 400), HURT, "a box in the box")

-- Reads nothing outside the picture, no spare bytes, and only a small part of it.
do
    local p = pic():marker(842, 33, 773, 1170)
    local reads, bad = 0, 0
    local spy = setmetatable({}, { __index = function(_, i)
        reads = reads + 1
        if i % 1 ~= 0 or i < 0 or i >= p.stride * p.h or i % p.stride >= p.w then bad = bad + 1 return 0 end
        return p.px[i]
    end })
    eq(show(Box.find(spy, p.w, p.h, p.stride)), "842,33 773x1170", "spy: same answer"); eq(bad, 0, "spy: nothing outside")
    eq(reads < W * H / 8, true, "spy: reads " .. reads .. " of " .. W * H)
    for _, s in ipairs{ { 1, 1 }, { 0, 0 }, { 30, 30 }, { W, 1 }, { 1, H } } do
        eq(show(Box.find(spy, s[1], s[2], p.stride)), "none", "tiny picture " .. s[1] .. "x" .. s[2])
    end
    eq(bad, 0, "tiny: nothing outside")
end

print(("%d passed, %d failed"):format(pass, fail)); os.exit(fail == 0 and 0 or 1)
