-- The cover of the book being read: which book, when it is opened, where it
-- goes. Stand-ins for KOReader; the real thing is looked at by eye.
-- Run: cd tests && TZ=UTC luajit test_cover.lua
package.path = "./?.lua;../?.lua;" .. package.path
local pass, fail = 0, 0
local function eq(a, b, msg)
    if a == b then pass = pass + 1 else
        fail = fail + 1
        print(("FAIL %s: got %s, want %s"):format(msg, tostring(a), tostring(b)))
    end
end

local K          -- the pretend KOReader of one test
local live = 0   -- bitmaps not given back
local function new_bb(w, h, name)
    live = live + 1
    local bb = { w = w, h = h, name = name, log = {} }
    function bb:getWidth() return self.w end
    function bb:getHeight() return self.h end
    function bb:fill() end
    function bb:paintRect(...) self.log[#self.log + 1] = "rect " .. table.concat({ ... }, " ") end
    function bb:blitFrom(src, ...) assert(not src.freed, "used after free"); self.log[#self.log + 1] = src.name .. " " .. table.concat({ ... }, " ") end
    function bb:ditherblitFrom(src) assert(not src.freed, "used after free"); self.name = "dithered " .. src.name end
    function bb:writePNG(path) if K.full then error("disk full") end K.files[path] = { time = 1, png = self } end
    function bb:free() assert(not self.freed, "freed twice"); self.freed = true; live = live - 1 end
    return bb
end
local function settings(t) return { readSetting = function(_, k) return t[k] end, isTrue = function(_, k) return t[k] == true end } end
for name, v in pairs({
    ["ffi/blitbuffer"] = { TYPE_BB8 = 8, COLOR_WHITE = "white", COLOR_BLACK = "black", gray = function(g) return "grey" .. g end, new = function(w, h) return new_bb(w, h, "page") end },
    ["libs/libkoreader-lfs"] = { attributes = function(path, what)
        local f = K.files[path]
        if what == "mode" then return f and "file" end
        return f and f.time
    end },
    ["apps/reader/readerui"] = setmetatable({}, { __index = function(_, k) return k == "instance" and K.reader or nil end }),
    docsettings = {
        open = function(_, path) K.asked = path; return settings(K.book) end, hasSidecarFile = function() return K.book ~= nil end,
        findCustomCoverFile = function() return K.custom end,
    },
    ["apps/filemanager/filemanagerbookinfo"] = { getCoverImage = function(_, doc, path)
        K.opened = K.opened + 1; K.with = doc
        K.mark = K.memory.state .. " " .. K.saves
        if K.breaks then error("boom") end
        return K.cover and new_bb(K.cover[1], K.cover[2], "cover")
    end },
    ["ui/renderimage"] = {
        scaleBlitBuffer = function(_, bb, w, h) if bb.w == w and bb.h == h then return bb end bb:free(); return new_bb(w, h, "scaled " .. bb.name) end,
        renderImageFile = function(_, path) local f = K.files[path]; return f and f.png and new_bb(f.png.w, f.png.h, "saved " .. f.png.name) or nil end,
    },
}) do package.loaded[name] = v end
local rename, remove = os.rename, os.remove
os.rename = function(a, b) K.files[a], K.files[b] = nil, K.files[a]; return true end
os.remove = function(a) K.files[a] = nil end
local Cover = require("deskclock_cover")

local function koreader(o)
    K = { files = { ["/b/one.epub"] = { time = 100 } }, book = { percent_finished = 0.4 }, cover = { 1000, 1500 }, opened = 0, memory = {}, saves = 0 }
    for k, v in pairs(o or {}) do K[k] = v end
    _G.G_reader_settings = settings({ lastfile = K.last == nil and "/b/one.epub" or K.last or nil })
end
local clock_time = 1000000
local function load(side, W, H)
    return Cover.load{ W = W or 1648, H = H or 1236, side = side or "left", file = "/s/cover.png", memory = K.memory, now = clock_time,
        save = function() K.saves = K.saves + 1 end }
end
local function done(p) Cover.free(p); Cover.free(p); Cover.free(nil); eq(live, 0, "all memory given back") end

-- where it goes
koreader()
local p, why = load("left")
eq(why, nil, "a cover"); eq(p.bb.w .. "x" .. p.bb.h, "1648x1236", "a picture of the screen's size")
eq(("%d %d %d %d"):format(p.box.x, p.box.y, p.box.w, p.box.h), "0 0 824 1236", "the clock has the left half")
eq(table.concat(p.bb.log, "\n"), "rect 884 74 704 1054 black\ndithered scaled cover 886 76 0 0 700 1050\nrect 886 1150 700 10 grey0.25\nrect 886 1150 280 10 black", "cover with a thin edge, bar under it")
eq(("%d %d %d %d"):format(p.image.x, p.image.y, p.image.w, p.image.h), "886 76 700 1050", "where the cover is, for night mode"); done(p)
p = load("right"); eq(p.box.x, 824, "or the right half"); eq(p.bb.log[2], "saved dithered scaled cover 62 76 0 0 700 1050", "then the cover is on the left"); done(p)
koreader{ cover = { 1000, 1000 } }; p = load(); eq(p.bb.log[2], "dithered scaled cover 886 251 0 0 700 700", "a square one is not stretched"); done(p)
koreader{ cover = { 300, 900 } }; p = load(); eq(p.bb.log[2], "dithered scaled cover 1061 76 0 0 350 1050", "nor a narrow one"); done(p)
koreader{ cover = { 700, 1050 } }; p = load(); eq(p.bb.log[2], "dithered cover 886 76 0 0 700 1050", "one that fits as it is"); done(p)
koreader(); p = load("left", 1448, 1072); eq(p.bb.log[2]:match("cover (.*)"), "782 67 0 0 607 910", "a smaller screen"); done(p)

-- how far
koreader{ book = {} }; p = load(); eq(#p.bb.log, 2, "not known how far: no bar"); done(p)
koreader{ book = { percent_finished = 0 } }; p = load(); eq(p.bb.log[4], nil, "at the start: an empty bar"); eq(#p.bb.log, 3, "but a bar"); done(p)
koreader{ book = { percent_finished = 1.2 } }; p = load(); eq(p.bb.log[4], "rect 886 1150 700 10 black", "never longer than the bar"); done(p)

-- which book, and when none
local function none(o, want) koreader(o); local p, why = load(); eq(p, nil, want); eq(why, want, "why: " .. want); eq(live, 0, want .. ": no memory kept") end
none({ last = false }, "no book was read yet")
none({ files = {} }, "the book is gone")
none({ book = { exclude_screensaver = true } }, "the book is kept off the sleep screen")
none({ book = { summary = { status = "complete" } } }, "the book is finished")
eq(K.opened, 0, "a finished book is not opened")
none({ cover = false }, "the book has no cover"); eq(K.opened, 1, "looked once")
eq(select(2, load()), "the book has no cover", "and remembered"); eq(K.opened, 1, "without opening it again")
K.files["/b/one.epub"].time = 200; K.cover = { 1000, 1500 }; p = load(); eq(p ~= nil, true, "a new file: looked again"); done(p)
koreader{ book = { summary = { status = "reading" }, percent_finished = 0.5 } }; p = load(); eq(p ~= nil, true, "being read"); done(p)

-- opened once per book
koreader(); done(load()); done(load()); eq(K.opened, 1, "the book is opened once")
K.custom = "/b/one.sdr/cover.jpg"; K.files[K.custom] = { time = 5 }; done(load()); eq(K.opened, 2, "another cover picked by hand: again")
K.files["/s/cover.png"] = nil; done(load()); eq(K.opened, 3, "the saved picture is gone: again")
done(load("left", 1448, 1072)); eq(K.opened, 4, "another screen size: again")
koreader{ full = true }; p = load(); eq(p ~= nil, true, "no room to save it: still shown"); done(p); done(load()); eq(K.opened, 2, "and opened again the next time")

-- the open book: KOReader's copy is used, with where it is now
koreader{ reader = { document = { file = "/b/one.epub" }, doc_settings = settings({ percent_finished = 0.1 }), rolling = { getLastPercent = function() return 0.5 end } } }
p = load(); eq(K.with, K.reader.document, "not opened a second time"); eq(p.bb.log[4], "rect 886 1150 350 10 black", "the page it is on now"); eq(K.asked, nil, "its settings too"); done(p)
koreader{ reader = { document = { file = "/b/two.epub" }, doc_settings = settings({}) } }; done(load()); eq(K.with, nil, "another book is open: not that one")

-- a book that takes KOReader down with it is not opened again
koreader(); done(load()); eq(K.mark, "trying 1", "marked, and the mark saved, before it is opened"); eq(K.memory.state, "ok", "then cleared")
koreader(); done(load()); K.memory.state = "trying"; p, why = load(); eq(p, nil, "it crashed the last time"); eq(why, "opening the book crashed", "why"); eq(K.opened, 1, "not opened again")
clock_time = clock_time + 6 * 86400; done(load()); eq(K.opened, 1, "nor after six days"); clock_time = clock_time + 86400; done(load()); eq(K.opened, 2, "after a week: one more try, it may have been an empty battery"); eq(K.memory.state, "ok", "and good again")
koreader{ cover = false }; load(); K.cover = { 1000, 1500 }; clock_time = clock_time + 86400; p = load(); eq(p ~= nil, true, "no cover: looked again the next day"); done(p)
koreader{ cover = false }; load(); clock_time = clock_time - 3600; load(); eq(K.opened, 2, "a clock that was set back: looked again")
koreader{ breaks = true }; p, why = load(); eq(p, nil, "a plain error"); eq(why:match("boom"), "boom", "is told"); eq(live, 0, "error: no memory kept"); eq(K.memory.key, nil, "and tried again the next time")

os.rename, os.remove = rename, remove
print(("%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
