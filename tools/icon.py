# /// script
# requires-python = ">=3.12"
# dependencies = ["numpy", "scipy", "pillow"]
# ///
import math, os, sys, json, random, subprocess, tempfile
import numpy as np
from PIL import Image
from scipy import ndimage
from scipy.spatial import cKDTree

out = sys.argv[1]
os.makedirs(f"{out}/Assets", exist_ok=True)
sketch = tempfile.mkdtemp()
random.seed(7)
rng = np.random.default_rng(11)

def bez(p0, p1, p2, p3, t):
    u = 1 - t
    return tuple(u**3*a + 3*u*u*t*b + 3*u*t*t*c + t**3*d for a, b, c, d in zip(p0, p1, p2, p3))
def curve(p0, p1, p2, p3, n=160):
    return [bez(p0, p1, p2, p3, i / n) for i in range(n + 1)]
def f(p): return f"{p[0]:.1f} {p[1]:.1f}"
def poly(pts, fill, extra=""):
    return f'<path d="M{f(pts[0])} ' + " ".join("L" + f(p) for p in pts[1:]) + f' Z" fill="{fill}"{extra}/>'
def line(pts, stroke, w, extra=""):
    return f'<path d="M{f(pts[0])} ' + " ".join("L" + f(p) for p in pts[1:]) + f'" fill="none" stroke="{stroke}" stroke-width="{w}" stroke-linecap="round" stroke-linejoin="round"{extra}/>'
def svg(body, defs="", fit=True):
    g = '<g transform="translate(68 40) scale(0.88)">' if fit else "<g>"
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">\n<defs>{defs}</defs>\n{g}{body}</g>\n</svg>\n'
def normal(pts, i):
    q0 = pts[max(i - 1, 0)]; q1 = pts[min(i + 1, len(pts) - 1)]
    dx, dy = q1[0] - q0[0], q1[1] - q0[1]; L = math.hypot(dx, dy) or 1
    return -dy / L, dx / L, dx / L, dy / L

CX = 512
base = (CX, 660)

veil = []
shafts = []
count = 9
for k in range(count):
    t = -1 + 2 * k / (count - 1)
    apex = (CX + 140 * t, 165 + 30 * t * t)
    end = (CX + 170 * t, 270 + 190 * t * t)
    pts = curve(base, (CX + 150 * t, 500), (apex[0] + 10 * t, apex[1] - 40), end, 140)
    veil.append(line(pts, "#F3EFE6", 14))
    shafts.append(pts)
open(f"{sketch}/Veil.svg", "w").write(svg("\n".join(veil)))

def lyrate(p0, p1, p2, p3, maxw, curl_side):
    pts = curve(p0, p1, p2, p3, 220)
    (x1, y1), (x2, y2) = pts[-2], pts[-1]
    L = math.hypot(x2 - x1, y2 - y1); tx, ty = (x2 - x1) / L, (y2 - y1) / L
    nx, ny = -ty * curl_side, tx * curl_side
    r0 = 28
    cx, cy = x2 + nx * r0, y2 + ny * r0
    phi0 = math.atan2(y2 - cy, x2 - cx)
    sgn = 1 if (-math.sin(phi0) * tx + math.cos(phi0) * ty) > 0 else -1
    tail = []
    for i in range(1, 61):
        u = i / 60
        r = r0 * (1 - 0.55 * u)
        a = phi0 + sgn * 2 * math.pi * 0.85 * u
        tail.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    allp = pts + tail
    n = len(allp)
    def width(i):
        u = i / (n - 1)
        if u < 0.12: return maxw * (0.3 + 0.7 * u / 0.12)
        if u < 0.72: return maxw
        return maxw * max(0.15, 1 - (u - 0.72) / 0.28 * 0.85)
    a, b = [], []
    for i, p in enumerate(allp):
        nx2, ny2, _, _ = normal(allp, i)
        w = width(i) / 2
        a.append((p[0] + nx2 * w, p[1] + ny2 * w)); b.append((p[0] - nx2 * w, p[1] - ny2 * w))
    parts = [poly(a + b[::-1], "#EFE8DC")]
    i = 14
    while i < int(n * 0.84):
        j = min(i + 6, n - 1)
        q = [a[i], a[j], b[min(j + 3, n - 1)], b[min(i + 3, n - 1)]]
        parts.append(poly(q, "#9A4524"))
        i += 13
    parts.append(line(allp[int(n * 0.86):], "#2A1C16", 6))
    return "\n".join(parts)

lyr = lyrate((CX, 700), (300, 700), (230, 400), (292, 150), 44, -1)
lyr += "\n" + lyrate((CX, 700), (724, 700), (794, 400), (732, 150), 44, 1)
open(f"{sketch}/Lyrates.svg", "w").write(svg(lyr))

bird = """
<ellipse cx="512" cy="704" rx="94" ry="122" fill="#45423E"/>
<path d="M420 640 C400 700 412 770 452 810 C432 760 430 700 440 650 Z" fill="#35332F"/>
<path d="M604 640 C624 700 612 770 572 810 C592 760 594 700 584 650 Z" fill="#35332F"/>
<ellipse cx="512" cy="716" rx="54" ry="90" fill="#57524B"/>
<path d="M470 596 C490 624 534 624 554 596 C548 640 476 640 470 596 Z" fill="#8A4A2C"/>
<circle cx="512" cy="548" r="58" fill="#45423E"/>
<circle cx="484" cy="540" r="9" fill="#111"/>
<circle cx="540" cy="540" r="9" fill="#111"/>
<circle cx="484" cy="540" r="13" fill="none" stroke="#6E716E" stroke-width="3"/>
<circle cx="540" cy="540" r="13" fill="none" stroke="#6E716E" stroke-width="3"/>
<path d="M498 566 L526 566 L512 598 Z" fill="#26231F"/>
<path d="M478 816 L470 880 M470 880 L440 892 M470 880 L468 900 M470 880 L498 894" stroke="#6E6964" stroke-width="13" stroke-linecap="round" stroke-linejoin="round" fill="none"/>
<path d="M546 816 L554 880 M554 880 L526 894 M554 880 L556 900 M554 880 L584 892" stroke="#6E6964" stroke-width="13" stroke-linecap="round" stroke-linejoin="round" fill="none"/>
"""
open(f"{sketch}/Bird.svg", "w").write(svg(bird))

mound = '<path d="M20 1140 C60 960 240 890 512 884 C790 890 960 960 1000 1140 Z" fill="#3B2B1F"/>'
open(f"{sketch}/Mound.svg", "w").write(svg(mound))

S = 2048
def raster(name):
    png = f"{sketch}/{name}.png"
    subprocess.run(["rsvg-convert", "-w", str(S), "-h", str(S), f"{sketch}/{name}.svg", "-o", png], check=True)
    return np.asarray(Image.open(png).convert("RGBA"), dtype=np.float32) / 255

layers = {name: raster(name) for name in ["Mound", "Lyrates", "Veil", "Bird"]}
earth = layers["Mound"][..., 3] > 0.5
yy = np.linspace(0, 1, S)[:, None, None]
top, bottom = np.array([0.13, 0.25, 0.20]), np.array([0.04, 0.09, 0.08])
color = np.broadcast_to(top + (bottom - top) * yy, (S, S, 3)).copy()
for name in ["Mound", "Lyrates", "Veil", "Bird"]:
    layer = layers[name]
    a = layer[..., 3:4]
    color = color * (1 - a) + layer[..., :3] * a

bird = layers["Bird"][..., 3] > 0.5
lyr = (layers["Lyrates"][..., 3] > 0.5) & ~bird
lace = (layers["Veil"][..., 3] > 0.35) & ~bird & ~lyr
solid = bird | lyr
figure = solid
outside = ndimage.distance_transform_edt(~figure)
near_lace = ndimage.distance_transform_edt(~lace)
open_ground = ~figure & (near_lace > 10)

def thin(points, spacing):
    keep, grid = [], {}
    for p in points:
        cell = (int(p[0] // spacing), int(p[1] // spacing))
        near = [q for dx in (-1, 0, 1) for dy in (-1, 0, 1) for q in grid.get((cell[0] + dx, cell[1] + dy), [])]
        if all((p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2 >= spacing * spacing for q in near):
            grid.setdefault(cell, []).append(p)
            keep.append(p)
    return keep

def rows(field, start, step, spacing, limit, mask):
    pts = []
    d = start
    while d < limit:
        ys, xs = np.nonzero((np.abs(field - d) < 0.75) & mask)
        if len(xs):
            order = rng.permutation(len(xs))
            pts += thin(np.stack([xs[order], ys[order]], 1).astype(np.float32), spacing)
        d += step
    return pts

seeds, kinds = [], []
def add(points, kind):
    seeds.extend(points); kinds.extend([kind] * len(points))

eyes = [(987.8, 1030.4), (1086.4, 1030.4)]
yy2, xx2 = np.mgrid[0:S, 0:S]
eye_zone = np.zeros((S, S), bool)
for ex, ey in eyes:
    eye_zone |= (xx2 - ex) ** 2 + (yy2 - ey) ** 2 < 26 ** 2
add([np.array(e, np.float32) for e in eyes], 4)
add(rows(ndimage.distance_transform_edt(bird), 7, 13, 13, 400, bird & ~eye_zone), 0)
add(rows(ndimage.distance_transform_edt(lyr), 5, 10, 10, 100, lyr), 0)
for shaft in shafts:
    pts = np.array([((68 + 0.88 * x) * 2, (40 + 0.88 * y) * 2) for x, y in shaft])
    steps = np.hypot(*np.diff(pts, axis=0).T)
    along = np.concatenate([[0], np.cumsum(steps)])
    for d in np.arange(6, along[-1], 14):
        p = np.array([np.interp(d, along, pts[:, 0]), np.interp(d, along, pts[:, 1])], np.float32)
        if lace[int(p[1]), int(p[0])]:
            add([p], 1)
add(rows(outside, 7, 99, 12, 8, ~figure & (near_lace > 7)), 2)
add(rows(near_lace, 13, 99, 14, 14, ~figure & (outside > 4)), 3)
add(rows(outside, 24, 24, 24, 3000, open_ground), 3)

seeds = np.array(seeds, dtype=np.float64)
kinds = np.array(kinds)
tree = cKDTree(seeds)
gy, gx = np.mgrid[0:S, 0:S]
coords = np.stack([gx.ravel() + 0.5, gy.ravel() + 0.5], 1)
dist, idx = tree.query(coords, k=2, workers=-1)
nearest = idx[:, 0]
a, b = seeds[idx[:, 0]], seeds[idx[:, 1]]
mid = (a + b) / 2
n = b - a
n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-9
edge = np.abs(((mid - coords) * n).sum(1))

flat = color.reshape(-1, 3)
counts = np.bincount(nearest, minlength=len(seeds)).astype(np.float64) + 1e-9
tile = np.stack([np.bincount(nearest, weights=flat[:, c], minlength=len(seeds)) for c in range(3)], 1) / counts[:, None]

luminance = tile @ np.array([0.2126, 0.7152, 0.0722])
tile = np.clip(luminance[:, None] + (tile - luminance[:, None]) * 1.25, 0, 1)
tile *= (1 + rng.normal(0, 0.06, len(seeds)))[:, None]
umber = np.array([0.10, 0.07, 0.05])
tile[kinds == 2] = umber * (1 + rng.normal(0, 0.1, (kinds == 2).sum()))[:, None]
cream = np.array([0.95, 0.92, 0.85])
tile[kinds == 1] = cream * (0.9 + 0.12 * rng.random((kinds == 1).sum()))[:, None]
background = kinds == 3
shade = rng.random(background.sum())
greens = np.array([[0.47, 0.60, 0.50], [0.55, 0.66, 0.53], [0.42, 0.56, 0.50], [0.52, 0.63, 0.60]])
pick = greens[rng.integers(0, len(greens), background.sum())]
tile[background] = pick * (0.88 + 0.2 * shade[:, None])
on_earth = earth.ravel()[np.clip(seeds[:, 1].astype(int), 0, S - 1) * S + np.clip(seeds[:, 0].astype(int), 0, S - 1)] & background
browns = np.array([[0.23, 0.16, 0.11], [0.29, 0.20, 0.13], [0.19, 0.13, 0.09]])
tile[on_earth] = browns[rng.integers(0, 3, on_earth.sum())] * (0.85 + 0.3 * rng.random((on_earth.sum(), 1)))
tile[kinds == 4] = [0.04, 0.035, 0.03]
tile = np.clip(tile, 0, 1)

tilt = rng.normal(0, 1, (len(seeds), 2))
tilt /= np.linalg.norm(tilt, axis=1, keepdims=True)
offset = (coords - seeds[nearest]) / 14
glint = 1 + 0.10 * (offset * tilt[nearest]).sum(1)
grout_width = 2.2
body = np.clip((edge - grout_width) / 1.5, 0, 1)
bevel = 0.8 + 0.2 * np.clip((edge - grout_width) / 5, 0, 1)
rgb = tile[nearest] * (glint * bevel)[:, None]
grout = np.array([0.05, 0.06, 0.05])
rgb = rgb * body[:, None] + grout * (1 - body[:, None])
rgb = np.clip(rgb, 0, 1).reshape(S, S, 3)

front = np.isin(kinds, [0, 1, 2, 4])[nearest].reshape(S, S)
front_alpha = ndimage.binary_dilation(front, iterations=2).astype(np.float32)

def save(name, image, alpha=None):
    data = image if alpha is None else np.concatenate([image, alpha[..., None]], 2)
    mode = "RGB" if alpha is None else "RGBA"
    Image.fromarray((data * 255).round().astype(np.uint8), mode).resize((1024, 1024), Image.LANCZOS).save(f"{out}/Assets/{name}.png")

save("Ground", rgb)
save("Figure", rgb, front_alpha)

icon = {
  "fill": {"automatic-gradient": "srgb:0.50000,0.62000,0.53000,1.00000"},
  "groups": [
    {"layers": [{"glass": False, "image-name": "Figure.png", "name": "Figure"}], "shadow": {"kind": "neutral", "opacity": 0.4}, "translucency": {"enabled": False, "value": 0}},
    {"layers": [{"glass": False, "image-name": "Ground.png", "name": "Ground"}], "shadow": {"kind": "none", "opacity": 0}, "translucency": {"enabled": False, "value": 0}}
  ],
  "supported-platforms": {"squares": "shared"}
}
json.dump(icon, open(f"{out}/icon.json", "w"), indent=2)
