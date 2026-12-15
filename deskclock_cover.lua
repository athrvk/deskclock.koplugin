--[[
My day: the cover of the book being read, as a picture of the whole screen with
an empty half for the clock. From there on it works like a TRMNL picture.

    Cover.load(o) -> { bb = , box = , image = } | nil, reason
        box, image  { x, y, w, h } of the clock's half and of the cover itself
        o.W, o.H    the screen, either way
        o.side      the clock's half: "left" or "right"; upright the top or the bottom one
        o.file      where the finished cover is kept, so that a book is opened
                    only once
        o.memory    a table the caller keeps: { key, state, at } of the last book,
                    and pages: which page each o.file holds
        o.now       the time
        o.save()    write it to the disk now
    Cover.free(p)   safe to call twice, and with nil

The book is the one KOReader itself would open again. There is no cover for a
finished book, nor for one that is kept off KOReader's sleep screen.
]]

local Blitbuffer = require("ffi/blitbuffer")
local lfs = require("libs/libkoreader-lfs")

local Cover = {}

local WEEK, DAY = 7 * 24 * 3600, 24 * 3600
-- On a screen 1236 high; scaled for others.
local ROOM_W, ROOM_H, GAP, BAR, EDGE, MARGIN = 700, 1050, 24, 10, 2, 40

-- The book: { path, doc = the open document or nil, percent = 0..1 or nil }.
local function book()
    local path = G_reader_settings:readSetting("lastfile")
    if not path then return nil, "no book was read yet" end
    if lfs.attributes(path, "mode") ~= "file" then return nil, "the book is gone" end
    local DocSettings = require("docsettings")
    local ui = require("apps/reader/readerui").instance
    local doc = ui and ui.document and ui.document.file == path and ui.document or nil
    local s = doc and ui.doc_settings or DocSettings:hasSidecarFile(path) and DocSettings:open(path)
    if not s then return { path = path } end
    if s:isTrue("exclude_screensaver") then return nil, "the book is kept off the sleep screen" end
    if (s:readSetting("summary") or {}).status == "complete" then return nil, "the book is finished" end
    local pages = doc and (ui.rolling or ui.paging)
    return { path = path, doc = doc, percent = pages and pages:getLastPercent() or s:readSetting("percent_finished") }
end

-- The cover fitted into w x h and in the screen's 16 greys. Opens the book.
local function fitted(b, w, h, keep)
    local function hold(bb) keep[#keep + 1] = bb; return bb end
    local bb = require("apps/filemanager/filemanagerbookinfo"):getCoverImage(b.doc, b.path)
    if not bb then return nil end
    hold(bb)
    local by = math.min(w / bb:getWidth(), h / bb:getHeight())
    w, h = math.max(1, math.floor(bb:getWidth() * by)), math.max(1, math.floor(bb:getHeight() * by))
    bb = require("ui/renderimage"):scaleBlitBuffer(bb, w, h)
    if bb ~= keep[#keep] then keep[#keep] = bb end   -- it gave the first one back
    local grey = hold(Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8))
    grey:fill(Blitbuffer.COLOR_WHITE)
    grey:ditherblitFrom(bb, 0, 0, 0, 0, w, h)
    return grey
end

local function load(o, keep)
    local b, why = book()
    if not b then return nil, why end
    -- Upright the halves are the top and the bottom one.
    local W, H = o.W, o.H
    local up, s = W < H, math.min(W, H) / 1236
    local half = math.floor((up and H or W) / 2)
    local hw, hh = up and W or half, up and half or H   -- the cover's half
    local gap, bar = math.floor(GAP * s), math.floor(BAR * s)
    local w, h = math.min(ROOM_W * s, hw - 2 * MARGIN * s), math.min(ROOM_H * s, hh - 2 * MARGIN * s - gap - bar)

    -- The same book, the same cover: then what is known about it still holds.
    local m, custom = o.memory, require("docsettings"):findCustomCoverFile(b.path)
    local function stamp(path) return path .. "|" .. tostring(lfs.attributes(path, "modification")) end
    local the_book = ("%s|%s|"):format(stamp(b.path), custom and stamp(custom) or "")
    local key = ("%s%dx%d"):format(the_book, W, H)
    -- A crash or no cover is the book's, whichever way the Kindle stands; a saved page only fits its size.
    local known = type(m.key) == "string" and m.key:sub(1, #the_book) == the_book and m.state
    -- The page's file time too: an older clock may have written another book's page there.
    local page = key .. "|" .. tostring(lfs.attributes(o.file, "modification"))
    local saved = m.key == key or type(m.pages) == "table" and m.pages[o.file] == page
    if known == "ok" and not saved then known = nil end
    -- Not for ever: it may have been an empty battery, or too little memory.
    local age = known and o.now - (m.at or 0) or 0
    if known == "trying" and age >= 0 and age < WEEK then return nil, "opening the book crashed" end
    if known == "none" and age >= 0 and age < DAY then return nil, "the book has no cover" end

    local img = known == "ok" and lfs.attributes(o.file, "mode") == "file"
        and require("ui/renderimage"):renderImageFile(o.file) or nil
    if img then keep[#keep + 1] = img else
        -- A damaged book can take KOReader down with it: leave a mark first.
        m.key, m.state, m.at = key, "trying", o.now
        m.pages = type(m.pages) == "table" and m.pages or {}
        m.pages[o.file] = nil   -- until the new page is in place
        o.save()
        local ok, res = pcall(fitted, b, w, h, keep)
        img = ok and res or nil
        if ok then m.state = img and "ok" or "none" else m.key, m.state, m.at = nil, nil, nil end
        if img then
            local new = o.file .. ".new"
            if pcall(img.writePNG, img, new) and os.rename(new, o.file) then
                m.pages[o.file] = key .. "|" .. tostring(lfs.attributes(o.file, "modification"))   -- which page each file holds: one for each way
            else os.remove(new); os.remove(o.file) end
        end
        o.save()
        if not ok then return nil, tostring(res) end
        if not img then return nil, "the book has no cover" end
    end

    -- The page: the cover and its bar in the middle of the half beside the clock.
    local iw, ih = img:getWidth(), img:getHeight()
    local far = o.side == "right" and 0 or (up and H or W) - half   -- where the cover's half starts
    local x = (up and 0 or far) + math.floor((hw - iw) / 2)
    local y = (up and far or 0) + math.floor((hh - ih - gap - bar) / 2)
    local bb = Blitbuffer.new(W, H, Blitbuffer.TYPE_BB8)
    keep[#keep + 1] = bb
    bb:fill(Blitbuffer.COLOR_WHITE)
    bb:paintRect(x - EDGE, y - EDGE, iw + 2 * EDGE, ih + 2 * EDGE, Blitbuffer.COLOR_BLACK)
    bb:blitFrom(img, x, y, 0, 0, iw, ih)
    if type(b.percent) == "number" then
        bb:paintRect(x, y + ih + gap, iw, bar, Blitbuffer.gray(0.25))
        local read = math.floor(iw * math.max(0, math.min(1, b.percent)))
        if read > 0 then bb:paintRect(x, y + ih + gap, read, bar, Blitbuffer.COLOR_BLACK) end
    end
    local near = o.side == "right" and (up and H or W) - half or 0   -- where the clock's half starts
    return { bb = bb, image = { x = x, y = y, w = iw, h = ih },
        box = up and { x = 0, y = near, w = W, h = half } or { x = near, y = 0, w = half, h = H } }
end

function Cover.load(o)
    local keep = {}   -- every bitmap made on the way
    local ok, p, why = pcall(load, o, keep)
    if not ok then p, why = nil, tostring(p) end
    for _, bb in ipairs(keep) do
        if not (p and p.bb == bb) then bb:free() end
    end
    return p, why
end

function Cover.free(p)
    if p and p.bb then p.bb:free(); p.bb = nil end
end

return Cover
