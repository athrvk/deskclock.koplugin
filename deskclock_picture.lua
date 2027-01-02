--[[
My day: loads the TRMNL picture from the Kindle's storage, turns it upright and
empties the clock's box. A picture without one good box is not taken, or the
clock would be hidden by a server's welcome page or anything else; only if the
user asked for such screens, it comes whole. Every file that isn't taken gives a
reason and leaves nothing behind.

    Picture.load(path, W, H, turn, whole) -> { bb = , box = { x, y, w, h } } | nil, reason, no_box
        turn: degrees counter-clockwise (90 or 270) for a picture lying the other way
            than the screen. One of another size is scaled to fit, on white.
        whole: take a picture without a good box, too: { bb = , why = reason }, with no box
        no_box: true when the file is fine and only the clock's place is missing;
            "size" when it is fine but lies the other way and may not be turned
    Picture.free(p)   safe to call twice, and with nil
]]

local Blitbuffer = require("ffi/blitbuffer")
local ffi = require("ffi")
local Box = require("deskclock_box")

local Picture = {}

local MAX_BYTES = 2 * 1024 * 1024
local EDGE = 2   -- white beyond the box: the frame's soft edge and the card's thin border

-- KOReader's PNG library, asked directly: its own wrapper (ffi/png) loses the
-- bitmap of a file with a broken row, and has no limit for a small file that
-- unpacks to gigabytes. Returns the pixels (free them!) or nil.
local function unpack_png(data, w, h, colortype)
    require("ffi/lodepng_h")
    local lodepng = ffi.loadlib("lodepng")
    local state, out = ffi.new("LodePNGState[1]"), ffi.new("unsigned char*[1]")
    local pw, ph = ffi.new("unsigned[1]"), ffi.new("unsigned[1]")
    lodepng.lodepng_state_init(state)
    state[0].info_raw.colortype, state[0].info_raw.bitdepth = colortype, 8
    -- The most a picture of this size can need: 8 bytes per pixel, and a few per row.
    state[0].decoder.zlibsettings.max_output_size = w * h * 8 + h * 16
    local err = lodepng.lodepng_decode(out, pw, ph, state, ffi.cast("const unsigned char*", data), #data)
    lodepng.lodepng_state_cleanup(state)
    if err == 0 and out[0] ~= nil and pw[0] == w and ph[0] == h then return out[0] end
    if out[0] ~= nil then ffi.C.free(out[0]) end
end

-- As big as it fits on a white page of W x H.
local function fit(bb, W, H, keep)
    local w, h = bb:getWidth(), bb:getHeight()
    local s = math.min(W / w, H / h)
    w, h = math.max(1, math.floor(w * s + 0.5)), math.max(1, math.floor(h * s + 0.5))
    local scaled = require("ui/renderimage"):scaleBlitBuffer(bb, w, h)   -- frees bb, if it made another one
    if scaled ~= bb then keep[#keep + 1] = scaled end
    local page = Blitbuffer.new(W, H, Blitbuffer.TYPE_BB8)
    keep[#keep + 1] = page
    page:fill(Blitbuffer.COLOR_WHITE)
    page:blitFrom(scaled, math.floor((W - w) / 2), math.floor((H - h) / 2), 0, 0, w, h)
    scaled:free()
    return page
end

local function load(path, W, H, turn, whole, keep)
    local f = io.open(path, "rb")
    if not f then return nil, "no picture" end
    local size = f:seek("end") or 0
    local data = size <= MAX_BYTES and f:seek("set") and f:read(size) or ""
    f:close()
    if size > MAX_BYTES then return nil, "the picture is bigger than 2 MB" end
    if #data < 33 or data:sub(1, 8) ~= "\137PNG\r\n\26\n" or data:sub(13, 16) ~= "IHDR" then return nil, "the picture is not a PNG" end
    local function u32(i) local a, b, c, d = data:byte(i, i + 3); return ((a * 256 + b) * 256 + c) * 256 + d end
    local w, h = u32(17), u32(21)
    if w == 0 or h == 0 or w * h > 2 * W * H then return nil, "the picture has too many pixels" end
    local turned = w ~= h and (w > h) ~= (W > H)
    if turned and turn ~= 90 and turn ~= 270 then return nil, "the picture has the wrong size", "size" end

    -- Greys stay greys. Everything else comes with transparency, on white.
    local grey = data:byte(26) == 0
    local px = unpack_png(data, w, h, grey and "LCT_GREY" or "LCT_RGBA")
    if not px then return nil, "the picture is damaged" end
    local bb = Blitbuffer.new(w, h, grey and Blitbuffer.TYPE_BB8 or Blitbuffer.TYPE_BBRGB32, px)
    bb:setAllocated(1)
    keep[#keep + 1] = bb
    if not grey then
        local flat = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
        keep[#keep + 1] = flat
        flat:fill(Blitbuffer.COLOR_WHITE)
        flat:alphablitFrom(bb, 0, 0, 0, 0, w, h)
        bb:free()
        bb = flat
    end
    if turned then
        local upright = bb:rotatedCopy(turn)
        keep[#keep + 1] = upright
        bb:free()
        bb = upright
    end
    if bb:getWidth() ~= W or bb:getHeight() ~= H then bb = fit(bb, W, H, keep) end

    local box, why = Box.find(ffi.cast("const uint8_t*", bb.data), W, H, tonumber(bb.stride))
    if not box then
        if whole then return { bb = bb, why = why } end
        return nil, why, true
    end
    bb:paintRect(box.x - EDGE, box.y - EDGE, box.w + 2 * EDGE, box.h + 2 * EDGE, Blitbuffer.COLOR_WHITE)
    return { bb = bb, box = box }
end

function Picture.load(path, W, H, turn, whole)
    local keep = {}   -- every bitmap made on the way
    local ok, p, why, no_box = pcall(load, path, W, H, turn, whole, keep)
    if not ok then p, why, no_box = nil, "the picture can't be read", nil end
    for _, bb in ipairs(keep) do
        if not (p and p.bb == bb) then bb:free() end   -- a second free does nothing
    end
    return p, why, no_box
end

function Picture.free(p)
    if p and p.bb then p.bb:free(); p.bb = nil end
end

return Picture
