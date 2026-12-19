# Original artwork for snippet's new-chat backdrop, built from snippet's own
# mochi characters and painted in a dithered pixel-print style.
#
#   python3 tool/make_snippet_art.py <out_dir>
#
# Writes three directions: mochi-hills.png, mochi-night.png, mochi-parade.png.
import json
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.join(os.path.dirname(__file__), '..')
AV = os.path.join(ROOT, 'assets', 'avatars')
ROSTER = json.load(open(os.path.join(AV, 'roster.json')))
CHARS = {c['id']: c for c in ROSTER['characters']}
EYES = ROSTER['eye_styles']
W, H = 640, 400
OUT = sys.argv[1] if len(sys.argv) > 1 else '.'

y = np.linspace(0, 1, H)[:, None]
x = np.linspace(0, 1, W)[None, :]


def mix(a, b, t):
    a = np.array(a, float)
    b = np.array(b, float)
    return a + (b - a) * np.asarray(t)[..., None]


def fbm(w, h, octaves=6, seed=0, scale=1.0):
    r = np.random.default_rng(seed)
    out = np.zeros((h, w))
    amp, tot = 1.0, 0.0
    for o in range(octaves):
        gw, gh = int(4 * 2**o * scale) + 2, int(3 * 2**o * scale) + 2
        g = r.random((gh, gw))
        im = Image.fromarray((g * 255).astype(np.uint8)).resize((w, h), Image.BICUBIC)
        out += amp * (np.asarray(im) / 255.0)
        tot += amp
        amp *= 0.5
    return out / tot


def mochi(cid, size, eye='open'):
    """One character as an RGBA image `size` px square, with its eyes."""
    c = CHARS[cid]
    p = c['plate']
    S = 512
    im = Image.open(os.path.join(AV, cid, 'body-512.webp')).convert('RGBA')
    st = EYES[p['eye_style']]
    e = Image.open(os.path.join(AV, st['files'][eye].replace('.png', '.webp'))).convert('RGBA')
    for a in p['eyes']:
        box = int(2.0 * a['ry'] / st['open_h_frac'] * S)
        ew = box
        if st.get('open_w_frac'):
            ew = max(4, int(box * (2.0 * a['rx'] * S / (box * st['open_w_frac']))))
        ee = e.resize((ew, box), Image.LANCZOS)
        cx, top = a['x'] * S, (a['y'] - a['ry'] / st['open_h_frac']) * S
        im.alpha_composite(ee, (int(cx - ew / 2), int(top)))
    if p.get('over'):
        ov = Image.open(os.path.join(AV, cid, p['over'].replace('.png', '.webp'))).convert('RGBA')
        im.alpha_composite(ov)
    return im.resize((size, size), Image.LANCZOS)


def place(img, m, cx, bottom):
    """Composite RGBA `m` onto float RGB array `img`, centred at cx, sitting on `bottom`."""
    a = np.asarray(m).astype(float) / 255.0
    h, w = a.shape[:2]
    x0, y0 = int(cx - w / 2), int(bottom - h)
    xs0, ys0 = max(0, -x0), max(0, -y0)
    xs1, ys1 = min(w, W - x0), min(h, H - y0)
    if xs1 <= xs0 or ys1 <= ys0:
        return
    sub = a[ys0:ys1, xs0:xs1]
    dst = img[y0 + ys0:y0 + ys1, x0 + xs0:x0 + xs1]
    al = sub[..., 3:4]
    img[y0 + ys0:y0 + ys1, x0 + xs0:x0 + xs1] = dst * (1 - al) + sub[..., :3] * 255 * al


def clouds(img, seed, band_y, band_h, lo, hi, cut=0.32):
    n = fbm(W, H, 6, seed=seed, scale=1.2)
    band = np.exp(-((y - band_y) / band_h) ** 2)
    c = np.clip((n * band - cut) / 0.10, 0, 1)
    shade = fbm(W, H, 4, seed=seed + 8) * 0.5 + (1 - y) * 0.6
    col = mix(lo, hi, np.clip(shade, 0, 1))
    return img * (1 - c[..., None]) + col * c[..., None]


def save(img, name, levels=5):
    bayer = np.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]) / 16.0 - 0.5
    th = np.tile(bayer, (H // 4 + 1, W // 4 + 1))[:H, :W]
    q = np.clip(np.round(np.clip(img, 0, 255) / 255 * (levels - 1) + th[..., None] * 0.9),
                0, levels - 1) / (levels - 1) * 255
    out = Image.fromarray(q.astype(np.uint8)).resize((W * 3, H * 3), Image.NEAREST)
    out = out.convert('P', palette=Image.ADAPTIVE, colors=64)
    out.save(os.path.join(OUT, name), optimize=True)
    print(name)


def ridge(base, amp, seed, freq):
    r = np.random.default_rng(seed)
    xs = np.linspace(0, 1, W)
    p = np.zeros(W)
    for k in range(1, 6):
        p += r.random() * np.sin(2 * np.pi * (freq * k * xs + r.random())) / k
    return base + amp * p / 2


# A. Mochi hills: the hills are giant sleeping characters under a day sky.
def hills():
    t = np.clip(y / 0.7, 0, 1) ** 1.2
    img = mix((40, 70, 170), (170, 196, 236), np.broadcast_to(t, (H, W)))
    img = clouds(img, 3, 0.26, 0.17, (150, 164, 200), (246, 244, 238))
    far = ridge(0.70, 0.03, 9, 1.1)
    m = y >= far[None, :]
    img[m] = img[m] * 0.45 + np.array((110, 140, 190)) * 0.55
    # Back row, then front row, all asleep.
    for cid, size, cx, bot in [('16', 200, 80, 405), ('09', 220, 570, 400),
                               ('07', 250, 240, 435), ('01', 290, 430, 440),
                               ('02', 210, 640, 450)]:
        place(img, mochi(cid, size, 'closed'), cx, bot)
    return img


# B. Mochi night: a cobalt character rises like a moon over dark hills,
# under a sky of tiny stars and faint code marks.
def night():
    t = np.clip(y / 0.85, 0, 1)
    img = mix((10, 14, 46), (44, 62, 150), np.broadcast_to(t, (H, W)))
    r = np.random.default_rng(4)
    stars = r.random((H, W)) < 0.0035
    img[stars & (y < 0.7)] = (230, 232, 255)
    # Faint code marks scattered in the sky.
    layer = Image.new('L', (W, H), 0)
    d = ImageDraw.Draw(layer)
    try:
        f = ImageFont.truetype(os.path.join(ROOT, 'assets', 'fonts', 'JetBrainsMono-Regular.ttf'), 11)
    except OSError:
        f = ImageFont.load_default()
    for i in range(26):
        s = ['{ }', '</>', '=>', ';', '()', '#', '[ ]', '//'][i % 8]
        d.text((r.integers(10, W - 30), r.integers(8, int(H * 0.55))), s, fill=int(r.integers(50, 110)), font=f)
    a = np.asarray(layer)[..., None] / 255.0
    img = img * (1 - a) + np.array((150, 176, 255)) * a
    # A soft glow behind the rising character.
    # Kept inside the frame a narrow window shows (about 8% off each side).
    cx, cy = 455, 262
    yy, xx = np.mgrid[0:H, 0:W]
    g = np.exp(-(((xx - cx) ** 2 + (yy - cy) ** 2) / (2 * 85.0 ** 2)))
    img = img + (np.array((90, 120, 255)) * g[..., None]) * 0.55
    place(img, mochi('01', 196, 'open'), cx, 334)
    for base, amp, seed, col in [(0.80, 0.05, 5, (24, 30, 74)), (0.88, 0.04, 11, (12, 16, 44))]:
        top = ridge(base, amp, seed, 0.9)
        m = y >= top[None, :]
        img[m] = col
    # Little friends watching from the near hill.
    for cid, cx in [('14', 120), ('26', 160), ('09', 196)]:
        top = ridge(0.88, 0.04, 11, 0.9)
        place(img, mochi(cid, 36, 'open'), cx, int(top[cx] * H) + 4)
    return img


# C. Mochi parade: the whole cast sits along a seaside ridge at sunrise.
def parade():
    t = np.clip(y / 0.66, 0, 1)
    img = mix((92, 106, 196), (252, 196, 160), np.broadcast_to(t, (H, W)))
    img = clouds(img, 21, 0.22, 0.12, (196, 150, 170), (255, 226, 214), cut=0.36)
    sea = y >= 0.62
    img[np.broadcast_to(sea, (H, W))] = mix((90, 110, 190), (40, 56, 120),
                                            np.clip((y - 0.62) / 0.38, 0, 1) * np.ones((1, W)))[np.broadcast_to(sea, (H, W))]
    # Sun on the horizon.
    yy, xx = np.mgrid[0:H, 0:W]
    sun = ((xx - 320) ** 2 + (yy - 248) ** 2) < 34 ** 2
    img[sun & (yy < 248)] = (255, 238, 196)
    top = ridge(0.80, 0.03, 15, 0.7)
    m = y >= top[None, :]
    img[m] = (34, 40, 80)
    ids = ['07', '03', '06', '02', '05', '23', '13', '01', '08', '16', '24', '09', '11', '19', '22', '14']
    # Keep the cast inside the middle of the frame, so a narrow window
    # that crops the sides still shows all of it.
    left, right = W * 0.13, W * 0.87
    step = (right - left) / (len(ids) - 1)
    for i, cid in enumerate(ids):
        cx = int(left + step * i)
        size = 31 + (6 if cid == '01' else 0)
        place(img, mochi(cid, size, 'happy' if i % 3 == 0 else 'open'), cx, int(top[cx] * H) + 5)
    return img


if __name__ == '__main__':
    os.makedirs(OUT, exist_ok=True)
    save(hills(), 'mochi-hills.png')
    save(night(), 'mochi-night.png')
    save(parade(), 'mochi-parade.png')
