--[[
My day: finds the clock's box in a finished TRMNL picture. The server draws it
as a black frame, a white ring and a black middle; the clock is painted there.
Pure Lua: no KOReader modules.

    Box.find(px, W, H, stride) -> { x, y, w, h } | nil, reason
        px: bytes from 0, row by row, 0 = black, 255 = white

The answer is the outer edge of the frame. In doubt it says no: the black box
must never be seen, and without a picture the clock has its calm view.
]]

local floor, min, max = math.floor, math.min, math.max

local Box = {}

-- The clock's share of the width and of the height, at least, either way up: a
-- half, or a quarter of a 2x2 grid (about 47 %, with the gaps), never a third.
Box.MIN = 0.40
-- The long side against the short one, at most. Most faces are drawn for a screen
-- of 3 by 4 and stretch to the box: a half across the long side (about 2.8) makes
-- a tiny or thin clock. Halves the other way are about 1.5, quarters 1.4, and a
-- square screen's halves 2.1.
Box.MAX_SHAPE = 2.3
local ROWS = 40        -- every so many rows (and columns) are searched; no card is this small
local THIN = 6         -- frame and ring are at least this thick
local ALIKE = 1.35     -- the thickest of them against the thinnest: the edges are soft
local LONG = 12        -- the middle, in frames: a quarter's box allows frames of up to 1/16 of it
local DARK, LIGHT = 48, 208   -- for the closer look; only the edges are greys

-- Looks along a row or column (n pixels from i, step apart) for thin black, thin
-- white, long black, thin white, thin black. hit(from, to, frame, ring, ring, frame).
local function search(px, i, step, n, hit)
    local a, b, c, d, len = 0, 0, 0, 0, 0   -- lengths: the four runs before, and this one
    local black = px[i] < 128
    for k = 0, n do
        local now = k < n and px[i + k * step] < 128
        if k == n or now ~= black then
            if black and a > 0 then
                local lo, hi = min(a, b, d, len), max(a, b, d, len)
                if lo >= THIN and hi <= ALIKE * lo and c >= LONG * hi then
                    hit(k - (a + b + c + d + len), k, a, b, d, len)
                end
            end
            a, b, c, d, len, black = b, c, d, len, 0, now
        end
        len = len + 1
    end
end

local function all_dark(px, i, step, n)
    for k = 0, n - 1 do if px[i + k * step] > DARK then return false end end
    return true
end
local function all_light(px, i, step, n)
    for k = 0, n - 1 do if px[i + k * step] < LIGHT then return false end end
    return true
end

-- A side of the box: two lines along the frame and two along the ring. i: the
-- outermost pixel where the lines start, inwards: the step to the next line.
local function side_ok(px, i, inwards, along, n, frame, ring)
    for q = 0.25, 0.75, 0.5 do
        if not all_dark(px, i + floor(frame * q) * inwards, along, n)
            or not all_light(px, i + (frame + floor(ring * q)) * inwards, along, n) then return false end
    end
    return true
end

-- The closer look: something over the frame, a title bar, text in the middle?
-- The corners are left out, cards have round ones.
local function sound(px, stride, b)
    local thick = max(b.left, b.top, b.right, b.bottom)
    if thick > ALIKE * min(b.left, b.top, b.right, b.bottom) then return false end
    local skip = 3 * thick
    local first, last = b.y0 * stride + b.x0, (b.y1 - 1) * stride + b.x1 - 1
    local w, h = b.x1 - b.x0 - 2 * skip, b.y1 - b.y0 - 2 * skip
    if not (side_ok(px, first + skip * stride, 1, stride, h, b.left, b.left_ring)
        and side_ok(px, last - skip * stride, -1, -stride, h, b.right, b.right_ring)
        and side_ok(px, first + skip, stride, 1, w, b.top, b.top_ring)
        and side_ok(px, last - skip, -stride, -1, w, b.bottom, b.bottom_ring)) then return false end
    local x, x1 = b.x0 + b.left + b.left_ring + 2, b.x1 - b.right - b.right_ring - 2
    for y = b.y0 + b.top + b.top_ring + 2, b.y1 - b.bottom - b.bottom_ring - 3, 8 do
        if not all_dark(px, y * stride + x, 2, floor((x1 - x) / 2)) then return false end
    end
    return true
end

function Box.find(px, W, H, stride)
    local box        -- the one match, overlapping ones merged
    local hurt = {}  -- rows that look like a box in a place where the columns don't
    for y = ROWS / 2, H - 1, ROWS do
        if W > 0 then
            search(px, y * stride, 1, W, function(x0, x1, left, left_ring, right_ring, right)
                if box and x0 == box.x0 and x1 == box.x1 and y >= box.y0 and y < box.y1 then return end
                local found
                search(px, floor((x0 + x1) / 2), stride, H, function(y0, y1, top, top_ring, bottom_ring, bottom)
                    if y < y0 or y >= y1 then return end
                    found = true
                    if not box then
                        box = { x0 = x0, y0 = y0, x1 = x1, y1 = y1, left = left, left_ring = left_ring, right_ring = right_ring, right = right,
                            top = top, top_ring = top_ring, bottom_ring = bottom_ring, bottom = bottom }
                    elseif x0 < box.x1 and x1 > box.x0 and y0 < box.y1 and y1 > box.y0 then
                        box.x0, box.y0, box.x1, box.y1 = min(x0, box.x0), min(y0, box.y0), max(x1, box.x1), max(y1, box.y1)
                    end
                end)
                if not found then hurt[#hurt + 1] = { x0 = x0, x1 = x1, y = y } end
            end)
        end
    end
    if not box then return nil, #hurt > 0 and "the clock box is damaged" or "no clock box in the picture" end
    -- A second box counts even if it is damaged: it would stay on the screen.
    local many = false
    for _, r in ipairs(hurt) do
        if r.x1 <= box.x0 or r.x0 >= box.x1 or r.y < box.y0 or r.y >= box.y1 then many = true end
    end
    for x = ROWS / 2, W - 1, ROWS do   -- one that lost a side shows in the columns only
        search(px, x, stride, H, function(y0, y1)
            if x < box.x0 or x >= box.x1 or y1 <= box.y0 or y0 >= box.y1 then many = true end
        end)
    end
    if many then return nil, "more than one clock box" end
    if not sound(px, stride, box) then return nil, "the clock box is damaged" end
    local w, h = box.x1 - box.x0, box.y1 - box.y0
    if w < Box.MIN * W or h < Box.MIN * H then return nil, "the clock box is too small" end
    if max(w, h) > Box.MAX_SHAPE * min(w, h) then return nil, "the clock box is the wrong shape" end
    return { x = box.x0, y = box.y0, w = w, h = h }
end

return Box
