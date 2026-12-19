# Original procedural artwork for snippet's new-chat backdrop: a dithered
# pixel landscape (sky, clouds, far ridges, meadow hills, a lone tree).
import numpy as np
from PIL import Image
rng = np.random.default_rng(7)
W, H = 640, 400

def fbm(w, h, octaves=6, seed=0, scale=1.0):
    r = np.random.default_rng(seed)
    out = np.zeros((h, w))
    amp, tot = 1.0, 0.0
    for o in range(octaves):
        gw, gh = int(4 * 2**o * scale) + 2, int(3 * 2**o * scale) + 2
        g = r.random((gh, gw))
        img = Image.fromarray((g * 255).astype(np.uint8)).resize((w, h), Image.BICUBIC)
        out += amp * (np.asarray(img) / 255.0)
        tot += amp
        amp *= 0.5
    return out / tot

y = np.linspace(0, 1, H)[:, None]
x = np.linspace(0, 1, W)[None, :]
def mix(a, b, t):
    a = np.array(a, float); b = np.array(b, float)
    return a + (b - a) * t[..., None]

# Sky: deep blue at the top to a soft haze at the horizon.
t = np.clip(y / 0.62, 0, 1) ** 1.3
sky = mix((34, 52, 104), (150, 172, 196), np.broadcast_to(t, (H, W)))

# Clouds: thresholded noise, brighter tops, shaded bases.
n = fbm(W, H, 6, seed=3, scale=1.2)
band = np.exp(-((y - 0.30) / 0.20) ** 2)
c = np.clip((n * band - 0.32) / 0.10, 0, 1)
shade = fbm(W, H, 4, seed=11) * 0.5 + (1 - y) * 0.6
cloud = mix((150, 156, 172), (238, 236, 228), np.clip(shade, 0, 1))
img = sky * (1 - c[..., None]) + cloud * c[..., None]

def ridge(base, amp, seed, freq):
    r = np.random.default_rng(seed)
    xs = np.linspace(0, 1, W)
    p = np.zeros(W)
    for k in range(1, 6):
        p += r.random() * np.sin(2 * np.pi * (freq * k * xs + r.random())) / k
    return base + amp * p / 2

# Far ridges, hazy blue-grey.
for base, amp, seed, col in [(0.60, 0.035, 5, (96, 116, 140)), (0.645, 0.03, 9, (78, 102, 112))]:
    top = ridge(base, amp, seed, 1.3)
    m = y >= top[None, :]
    img[m] = np.array(col)[None, :] * 0.6 + img[m] * 0.4

# Meadow hills: two layers of green with grass texture.
grass = fbm(W, H, 5, seed=21, scale=2.5)
for base, amp, seed, c0, c1 in [(0.70, 0.05, 13, (86, 118, 66), (52, 82, 44)),
                                 (0.80, 0.06, 17, (104, 136, 70), (46, 74, 38))]:
    top = ridge(base, amp, seed, 0.8)
    m = y >= top[None, :]
    depth = np.clip((y - top[None, :]) / 0.25, 0, 1)
    g = mix(c0, c1, np.clip(depth * 0.8 + (grass - 0.5) * 0.6, 0, 1))
    img[m] = g[m]

fleck = (rng.random((H, W)) < 0.05) & (y >= 0.72)
img[fleck] = img[fleck] * 0.72
# A lone tree on the near hill, left of centre.
tx, ty = int(W * 0.66), None
hill = ridge(0.80, 0.06, 17, 0.8)
ty = int(hill[tx] * H)

img[ty - 32:ty + 1, tx - 1:tx + 2] = (58, 44, 36)
yy, xx = np.mgrid[0:H, 0:W]
blob = fbm(W, H, 4, seed=31)
crown = np.zeros((H, W), bool)
for dx, dy, rx, ry in [(0, -44, 20, 15), (-13, -36, 13, 11), (13, -35, 14, 11), (-5, -54, 12, 10), (7, -52, 12, 10)]:
    crown |= ((xx - tx - dx) / rx) ** 2 + ((yy - ty - dy) / ry) ** 2 < 1 + (blob - 0.5) * 0.7
cl = mix((78, 112, 60), (28, 54, 34), np.clip((yy - (ty - 64)) / 34.0 + (blob - 0.5) * 0.8, 0, 1))
img[crown] = cl[crown]

# Ordered dither to a small palette: the halftone, pixel-print look.
bayer = np.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]) / 16.0 - 0.5
th = np.tile(bayer, (H // 4 + 1, W // 4 + 1))[:H, :W]
levels = 5
q = np.clip(np.round(img / 255 * (levels - 1) + th[..., None] * 0.9), 0, levels - 1) / (levels - 1) * 255
out = Image.fromarray(q.astype(np.uint8)).resize((W * 3, H * 3), Image.NEAREST)
out = out.convert('P', palette=Image.ADAPTIVE, colors=64)
out.save('/home/claude/art/meadow.png', optimize=True)
print(out.size)
