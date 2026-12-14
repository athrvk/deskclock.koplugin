--[[
My day: the cover of the book being read, as a picture of the whole screen with
an empty half for the clock. From there on it works like a TRMNL picture.

    Cover.load(o) -> { bb = , box = , image = } | nil, reason
        box, image  { x, y, w, h } of the clock's half and of the cover itself
        o.W, o.H    the screen, sideways
        o.side      the clock's half: "left" or "right"
        o.file      where the finished cover is kept, so that a book is opened
                    only once
        o.memory    a table the caller keeps: { key, state, at } of the last book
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
    local W, H, s = o.W, o.H, o.H / 1236
    local half = math.floor(W / 2)
    local w, h = math.min(ROOM_W * s, half - 2 * MARGIN * s), ROOM_H * s

    -- The same book, the same cover: then what is known about it still holds.
    local m, custom = o.memory, require("docsettings"):findCustomCoverFile(b.path)
    local function stamp(path) return path .. "|" .. tostring(lfs.attributes(path, "modification")) end
    local key = ("%s|%s|%dx%d"):format(stamp(b.path), custom and stamp(custom) or "", W, H)
    local known = m.key == key and m.state
    -- Not for ever: it may have been an empty battery, or too little memory.
    local age = known and o.now - (m.at or 0) or 0
    if known == "trying" and age >= 0 and age < WEEK then return nil, "opening the book crashed" end
    if known == "none" and age >= 0 and age < DAY then return nil, "the book has no cover" end

    local img = known == "ok" and lfs.attributes(o.file, "mode") == "file"
        and require("ui/renderimage"):renderImageFile(o.file) or nil
    if img then keep[#keep + 1] = img else
        -- A damaged book can take KOReader down with it: leave a mark first.
        m.key, m.state, m.at = key, "trying", o.now
        o.save()
        local ok, res = pcall(fitted, b, w, h, keep)
        img = ok and res or nil
        if ok then m.state = img and "ok" or "none" else m.key, m.state, m.at = nil, nil, nil end
        if img then
            local new = o.file .. ".new"
            if not (pcall(img.writePNG, img, new) and os.rename(new, o.file)) then os.remove(new); os.remove(o.file) end
        end
        o.save()
        if not ok then return nil, tostring(res) end
        if not img then return nil, "the book has no cover" end
    end

    -- The page: the cover and its bar in the middle of the half beside the clock.
    local iw, ih = img:getWidth(), img:getHeight()
    local gap, bar = math.floor(GAP * s), math.floor(BAR * s)
    local x = (o.side == "right" and 0 or W - half) + math.floor((half - iw) / 2)
    local y = math.floor((H - ih - gap - bar) / 2)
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
    return { bb = bb, image = { x = x, y = y, w = iw, h = ih }, box = { x = o.side == "right" and W - half or 0, y = 0, w = half, h = H } }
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
