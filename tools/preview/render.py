"""PC preview of desk clock faces (no KOReader needed).

    python tools/preview/render.py OUTDIR [FACE_IDS|all] [TIMES] [date] [12h] [land]
        [batt=72|batt=72+|batt=none] [font=fonts/X.ttf] [size=WxH]

1. writes OUTDIR/metrics.lua (glyph metrics of the plugin's fonts, plus
   stand-ins for KOReader's built-in fonts),
2. runs tools/preview/run.lua with LuaJIT in WSL, which executes the real face
   code and records every drawing operation to OUTDIR/<face>_<HHMM>.ops,
3. draws each .ops file with Pillow into a 1236x1648 16-grey PNG, and a
   contact sheet OUTDIR/sheet.png.

Needs: Windows Python with Pillow, WSL "Ubuntu" with luajit.
"""
import os
import struct
import subprocess
import sys

from PIL import Image, ImageDraw, ImageFont, ImageOps

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
FONTS = os.path.join(ROOT, "fonts")
WINFONTS = os.path.join(os.environ.get("WINDIR", r"C:\Windows"), "Fonts")
W, H = 1236, 1648

# KOReader's own fonts (fallbacks) -> similar Windows fonts for the preview.
ALIASES = {
    "cfont": "segoeui.ttf", "ffont": "segoeui.ttf", "infofont": "segoeui.ttf",
    "tfont": "segoeuib.ttf", "smalltfont": "segoeuib.ttf",
    "NotoSans-Regular.ttf": "segoeui.ttf", "NotoSans-Bold.ttf": "segoeuib.ttf",
    "NotoSans-Italic.ttf": "segoeuii.ttf", "NotoSans-BoldItalic.ttf": "segoeuiz.ttf",
    "NotoSerif-Regular.ttf": "georgia.ttf", "NotoSerif-Bold.ttf": "georgiab.ttf",
    "NotoSerif-Italic.ttf": "georgiai.ttf", "NotoSerif-BoldItalic.ttf": "georgiaz.ttf",
    "DroidSansMono.ttf": "consola.ttf", "infont": "consola.ttf",
}
EXTRA = "·•‹›—–’‘“”…°×÷●○■□▪◆◇★☆☀☾✦→←↑↓"


def font_files():
    out = {}
    for f in os.listdir(FONTS):
        if f.lower().endswith((".ttf", ".otf")):
            out[f] = os.path.join(FONTS, f)
    for win in set(ALIASES.values()):
        p = os.path.join(WINFONTS, win)
        if os.path.exists(p):
            out[win] = p
    return out


def cmap_codes(path):
    """Code points the font maps (cmap format 4 / 12), without fontTools."""
    data = open(path, "rb").read()
    num = struct.unpack(">H", data[4:6])[0]
    cmap = None
    for i in range(num):
        tag, _, off, _ = struct.unpack(">4sIII", data[12 + 16 * i: 28 + 16 * i])
        if tag == b"cmap":
            cmap = off
    codes = set()
    if cmap is None:
        return codes
    n = struct.unpack(">H", data[cmap + 2: cmap + 4])[0]
    for i in range(n):
        pid, eid, off = struct.unpack(">HHI", data[cmap + 4 + 8 * i: cmap + 12 + 8 * i])
        t = cmap + off
        fmt = struct.unpack(">H", data[t: t + 2])[0]
        if fmt == 4:
            segx2 = struct.unpack(">H", data[t + 6: t + 8])[0]
            ends = struct.unpack(">%dH" % (segx2 // 2), data[t + 14: t + 14 + segx2])
            starts = struct.unpack(">%dH" % (segx2 // 2), data[t + 16 + segx2: t + 16 + 2 * segx2])
            for s, e in zip(starts, ends):
                if s != 0xFFFF:
                    codes.update(range(s, e + 1))
        elif fmt == 12:
            ngroups = struct.unpack(">I", data[t + 12: t + 16])[0]
            for g in range(ngroups):
                s, e, _ = struct.unpack(">III", data[t + 16 + 12 * g: t + 28 + 12 * g])
                codes.update(range(s, min(e, 0x2FFFF) + 1))
    return codes


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


_ink = {}


def ink_box(f, ch):
    """Box of the glyph's ink around its origin, as FreeType reports it on the
    device. (Pillow's getbbox() stretches it to the advance width.)"""
    k = (f.path, f.size, ch)
    if k not in _ink:
        x0, y0, x1, y1 = f.getbbox(ch, anchor="ls")
        m = Image.new("L", (int(x1 - x0) + 80, int(y1 - y0) + 80), 0)
        ImageDraw.Draw(m).text((40 - x0, 40 - y0), ch, font=f, fill=255, anchor="ls")
        b = m.getbbox()
        _ink[k] = (b[0] + x0 - 40, b[1] + y0 - 40, b[2] + x0 - 40, b[3] + y0 - 40) if b else (0, 0, 0, 0)
    return _ink[k]


def write_metrics(path, files):
    lines = ["return { fonts = {"]
    for key, fp in sorted(files.items()):
        f = ImageFont.truetype(fp, 1000, layout_engine=ImageFont.Layout.BASIC)
        asc, desc = f.getmetrics()
        have = cmap_codes(fp)
        chars = []
        for code in list(range(32, 127)) + list(range(160, 256)) + [ord(c) for c in EXTRA]:
            if code not in have:
                continue
            ch = chr(code)
            ax = f.getlength(ch)
            x0, y0, x1, y1 = ink_box(f, ch)
            chars.append("[%d]={ax=%.1f,l=%d,t=%d,w=%d,h=%d}" % (code, ax, x0, -y0, max(0, x1 - x0), max(0, y1 - y0)))
        lines.append("[%s]={key=%s,asc=%d,desc=%d,chars={%s}}," % (lua_str(key), lua_str(key), asc, desc, ",".join(chars)))
    lines.append("}, alias = {")
    for a, k in ALIASES.items():
        lines.append("[%s]=%s," % (lua_str(a), lua_str(k)))
    lines.append("} }")
    with open(path, "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines))


def wsl_path(p):
    p = os.path.abspath(p).replace("\\", "/")
    return "/mnt/" + p[0].lower() + p[2:]


_fonts = {}


def get_font(files, key, size):
    k = (key, size)
    if k not in _fonts:
        _fonts[k] = ImageFont.truetype(files[key], int(size), layout_engine=ImageFont.Layout.BASIC)
    return _fonts[k]


def draw_needed(outdir, files):
    """Glyph bitmaps the face code wants to read (mock.lua's need list)."""
    path = os.path.join(outdir, "need.txt")
    lines = open(path, encoding="utf-8").read().splitlines() if os.path.exists(path) else []
    for line in lines:
        key, size, code, w, h = line.split("\t")
        f = get_font(files, key, int(size))
        x0, y0, _, _ = ink_box(f, chr(int(code)))
        m = Image.new("L", (int(w), int(h)), 0)
        ImageDraw.Draw(m).text((-x0, -y0), chr(int(code)), font=f, fill=255, anchor="ls")
        with open(os.path.join(outdir, "glyphs", "%s@%s@%s@%sx%s.raw" % (key, size, code, w, h)), "wb") as fh:
            fh.write(m.tobytes())
    return len(lines)


def unesc(s):
    return s.replace("\\t", "\t").replace("\\n", "\n").replace("\\\\", "\\")


def render_ops(ops_path, png_path, files):
    img = Image.new("L", (W, H), 255)
    d = ImageDraw.Draw(img)
    for line in open(ops_path, encoding="utf-8"):
        p = line.rstrip("\n").split("\t")
        if not p or not p[0]:
            continue
        op = p[0]
        if op == "rect":
            x, y, w, h, v = (int(float(a)) for a in p[1:6])
            if w > 0 and h > 0:
                d.rectangle([x, y, x + w - 1, y + h - 1], fill=v)
        elif op == "glyph":
            key, size, code, x, y, v = unesc(p[1]), int(p[2]), int(p[3]), int(float(p[4])), int(float(p[5])), int(p[6])
            f = get_font(files, key, size)
            x0, y0, _, _ = ink_box(f, chr(code))
            d.text((x - x0, y - y0), chr(code), font=f, fill=v, anchor="ls")
        elif op == "sglyph":   # a glyph stretched to w x h (D.stretch_bb)
            key, size, code = unesc(p[1]), int(p[2]), int(p[3])
            x, y, w, h, v = (int(float(a)) for a in p[4:9])
            f = get_font(files, key, size)
            x0, y0, x1, y1 = ink_box(f, chr(code))
            mask = Image.new("L", (max(1, x1 - x0), max(1, y1 - y0)), 0)
            ImageDraw.Draw(mask).text((-x0, -y0), chr(code), font=f, fill=255, anchor="ls")
            mask = mask.resize((max(1, w), max(1, h)), Image.NEAREST)
            img.paste(v, (x, y, x + mask.width, y + mask.height), mask)
            d = ImageDraw.Draw(img)
        elif op == "mask":     # a bitmap the face drew itself (deskclock_chalk.lua)
            x, y, w, h, v = (int(float(a)) for a in p[2:7])
            with open(os.path.join(os.path.dirname(ops_path), p[1]), "rb") as fh:
                mask = Image.frombytes("L", (w, h), fh.read())
            img.paste(v, (x, y, x + w, y + h), mask)
            d = ImageDraw.Draw(img)
        elif op == "text":
            key, size, x, yb, v, text = unesc(p[1]), int(p[2]), int(p[3]), int(p[4]), int(p[5]), unesc("\t".join(p[6:]))
            d.text((x, yb), text, font=get_font(files, key, size), fill=v, anchor="ls")
        elif op == "invert":
            x, y, w, h = (int(float(a)) for a in p[1:5])
            box = (x, y, x + w, y + h)
            img.paste(ImageOps.invert(img.crop(box)), box)
    img = img.point(lambda v: int(round(v / 17.0)) * 17)   # the panel's 16 greys
    img.save(png_path)
    return img


def main():
    outdir = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else "preview-out")
    ids = sys.argv[2] if len(sys.argv) > 2 else "all"
    times = sys.argv[3] if len(sys.argv) > 3 else "10:08,21:45"
    opts = sys.argv[4:]
    global W, H
    if "land" in opts:          # landscape screen (the Kindle rotated)
        W, H = H, W
    for o in opts:              # the clock's box in a TRMNL picture
        if o.startswith("size="):
            W, H = (int(n) for n in o[5:].split("x"))
    os.makedirs(outdir, exist_ok=True)
    for f in os.listdir(outdir):
        if f.endswith((".ops", ".raw")):
            os.remove(os.path.join(outdir, f))
    files = font_files()
    metrics = os.path.join(outdir, "metrics.lua")
    write_metrics(metrics, files)
    # DC_FACE: the face under the countdown_* and myday_* screens.
    face = os.environ.get("DC_FACE", "")
    face = "DC_FACE=%s " % face if face.replace("_", "").isalnum() else ""
    cmd = "cd %s && %sTZ=UTC DC_METRICS=%s luajit tools/preview/run.lua %s %s %s %s" % (
        wsl_path(ROOT), face, wsl_path(metrics), wsl_path(outdir), ids, times, " ".join(opts))
    os.makedirs(os.path.join(outdir, "glyphs"), exist_ok=True)
    for _ in range(3):          # again when the face asked for glyph bitmaps
        r = subprocess.run(["wsl", "-d", "Ubuntu", "bash", "-c", cmd], capture_output=True, text=True)
        if not draw_needed(outdir, files):
            break
    sys.stdout.write(r.stdout)
    sys.stderr.write(r.stderr)
    rows = {}
    for f in sorted(os.listdir(outdir)):
        if f.endswith(".ops"):
            img = render_ops(os.path.join(outdir, f), os.path.join(outdir, f[:-4] + ".png"), files)
            face = f[:-4].rsplit("_", 1)[0]
            rows.setdefault(face, []).append((f[:-4].rsplit("_", 1)[1], img))
    if rows:
        tw, th, pad = W // 4, H // 4, 24
        ncol = max(len(v) for v in rows.values())
        perrow = max(1, 6 // ncol) * ncol
        faces = list(rows.items())
        cells = [(name, t, img) for name, lst in faces for t, img in lst]
        nrow = (len(cells) + perrow - 1) // perrow
        sheet = Image.new("L", (pad + perrow * (tw + pad), pad + nrow * (th + 40 + pad)), 200)
        sd = ImageDraw.Draw(sheet)
        label = ImageFont.truetype(os.path.join(WINFONTS, "segoeui.ttf"), 18)
        for i, (name, t, img) in enumerate(cells):
            x = pad + (i % perrow) * (tw + pad)
            y = pad + (i // perrow) * (th + 40 + pad)
            sheet.paste(img.resize((tw, th), Image.LANCZOS), (x, y + 30))
            sd.rectangle([x - 1, y + 29, x + tw, y + 30 + th], outline=0)
            sd.text((x, y + 4), "%s  %s:%s" % (name, t[:2], t[2:]), font=label, fill=0)
        sheet.save(os.path.join(outdir, "sheet.png"))
    sys.exit(r.returncode)


if __name__ == "__main__":
    main()
