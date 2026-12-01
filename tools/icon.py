import math, os, sys, json
out = sys.argv[1]
os.makedirs(f"{out}/Assets", exist_ok=True)

def bez(p0, p1, p2, p3, t):
    u = 1 - t
    return tuple(u**3*a + 3*u*u*t*b + 3*u*t*t*c + t**3*d for a, b, c, d in zip(p0, p1, p2, p3))

def curve(segs, n=90):
    pts = []
    for s in segs:
        pts += [bez(*s, i / n) for i in range(n)]
    pts.append(segs[-1][3])
    return pts

def curl(pts, r0, turns, side, shrink=0.72, n=140):
    (x1, y1), (x2, y2) = pts[-2], pts[-1]
    L = math.hypot(x2 - x1, y2 - y1); tx, ty = (x2 - x1) / L, (y2 - y1) / L
    nx, ny = -ty * side, tx * side
    cx, cy = x2 + nx * r0, y2 + ny * r0
    phi0 = math.atan2(y2 - cy, x2 - cx)
    sgn = 1 if (-math.sin(phi0) * tx + math.cos(phi0) * ty) > 0 else -1
    out = []
    for i in range(1, n + 1):
        t = i / n
        r = r0 * (1 - shrink * t)
        p = phi0 + sgn * 2 * math.pi * turns * t
        out.append((cx + r * math.cos(p), cy + r * math.sin(p)))
    return pts + out

def ribbon(pts, width):
    n = len(pts); a, b = [], []
    for i, p in enumerate(pts):
        q0 = pts[max(i - 1, 0)]; q1 = pts[min(i + 1, n - 1)]
        dx, dy = q1[0] - q0[0], q1[1] - q0[1]; L = math.hypot(dx, dy) or 1
        nx, ny = -dy / L, dx / L
        w = width(i / (n - 1)) / 2
        a.append((p[0] + nx * w, p[1] + ny * w)); b.append((p[0] - nx * w, p[1] - ny * w))
    return a, b

def f(p): return f"{p[0]:.1f} {p[1]:.1f}"
def poly(pts, fill, extra=""):
    return f'<path d="M{f(pts[0])} ' + " ".join("L" + f(p) for p in pts[1:]) + f' Z" fill="{fill}"{extra}/>'
def svg(body):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">\n{body}\n</svg>\n'

def lyrate(segs, r0, turns, side):
    pts = curl(curve(segs), r0, turns, side)
    n = len(pts)
    wid = lambda t: 18 + 40 * math.sin(math.pi * min(t / 0.55, 1) * 0.5 + (0 if t < 0.55 else (t - 0.55) / 0.45 * math.pi * 0.5)) * (1 - 0.75 * max(0, (t - 0.55) / 0.45))
    a, b = ribbon(pts, wid)
    parts = [poly(a + b[::-1], "#E3922B")]
    a2, b2 = ribbon(pts, lambda t: wid(t) * 0.72)
    parts.append(poly(a2 + b2[::-1], "#FFC94D"))
    for k in range(13):
        t = 0.1 + 0.62 * k / 12
        i = int(t * (n - 1))
        p = pts[i]; q = pts[min(i + 1, n - 1)]
        ang = math.degrees(math.atan2(q[1] - p[1], q[0] - p[0]))
        w = wid(t)
        parts.append(f'<ellipse cx="{p[0]:.1f}" cy="{p[1]:.1f}" rx="{w*0.2:.1f}" ry="{w*0.13:.1f}" transform="rotate({ang:.1f} {p[0]:.1f} {p[1]:.1f})" fill="#FFF4D6"/>')
    e = pts[-1]
    parts.append(f'<circle cx="{e[0]:.1f}" cy="{e[1]:.1f}" r="7" fill="#FFC94D"/>')
    return "\n".join(parts)

left = [((566, 660), (520, 560), (418, 440), (470, 292))]
right = [((590, 668), (720, 620), (900, 540), (852, 330))]
open(f"{out}/Assets/Lyrates.svg", "w").write(svg(lyrate(left, 46, 1.15, 1) + "\n" + lyrate(right, 46, 1.15, -1)))

colors = ["#FF6B6B", "#FF9F45", "#FFD93D", "#6BCB77", "#4DD4C6", "#4D96FF", "#9B7BFF", "#FF7AC6"]
strands = []
count = 8
for k in range(count):
    t = k / (count - 1)
    tip = (548 + t * 236, 262 - 78 * math.sin(math.pi * t))
    start = (578, 660)
    c1 = (578 + (t - 0.5) * 70, 500)
    c2 = (tip[0] - (t - 0.5) * 50, tip[1] + 170)
    side = -1 if t < 0.5 else 1
    pts = curl(curve([(start, c1, c2, tip)]), 18, 0.55, side, shrink=0.35, n=50)
    a, b = ribbon(pts, lambda u: 3.5 + 4.5 * math.sin(math.pi * min(u, 0.999)) ** 0.6)
    strands.append(poly(a + b[::-1], "#FBF8FF"))
    e = pts[-1]
    strands.append(f'<circle cx="{e[0]:.1f}" cy="{e[1]:.1f}" r="15" fill="{colors[k]}"/>')
open(f"{out}/Assets/Strings.svg", "w").write(svg("\n".join(strands)))

bird = """
<path d="M262 500 C270 455 330 440 360 470 C385 495 385 540 400 570 C430 610 520 600 575 640 C610 665 600 720 575 745 C540 800 460 830 400 815 C330 800 290 740 300 680 C305 620 290 570 258 530 Z" fill="#D9934E"/>
<path d="M300 690 C300 760 360 805 432 812 C398 770 360 718 336 652 C318 656 304 670 300 690 Z" fill="#F7DDB2"/>
<path d="M440 650 C505 632 560 660 582 702 C540 728 478 716 440 650 Z" fill="#B46C33"/>
<path d="M470 668 C510 664 545 680 560 700" stroke="#9A5A2A" stroke-width="5" stroke-linecap="round" fill="none"/>
<circle cx="318" cy="486" r="74" fill="#D9934E"/>
<path d="M252 474 Q222 458 206 460 Q226 478 254 490 Z" fill="#6B4423"/>
<path d="M252 500 Q228 508 214 514 Q232 520 256 514 Z" fill="#6B4423"/>
<path d="M292 468 Q309 450 326 468" stroke="#3A2414" stroke-width="8" stroke-linecap="round" fill="none"/>
<circle cx="326" cy="502" r="17" fill="#FF8FA3" fill-opacity="0.6"/>
<path d="M436 812 L428 904 M428 904 L398 914 M428 904 L440 922 M428 904 L460 912" stroke="#4A3326" stroke-width="11" stroke-linecap="round" stroke-linejoin="round" fill="none"/>
<path d="M488 812 L530 862 L500 890 M500 890 L476 884 M500 890 L494 912" stroke="#4A3326" stroke-width="11" stroke-linecap="round" stroke-linejoin="round" fill="none"/>
"""
open(f"{out}/Assets/Bird.svg", "w").write(svg(bird))

glow = '''<defs><radialGradient id="g" cx="640" cy="380" r="460" gradientUnits="userSpaceOnUse">
<stop offset="0" stop-color="#FFFFFF" stop-opacity="0.22"/><stop offset="1" stop-color="#FFFFFF" stop-opacity="0"/></radialGradient></defs>
<rect width="1024" height="1024" fill="url(#g)"/>'''
open(f"{out}/Assets/Glow.svg", "w").write(svg(glow))

icon = {
  "fill": {"linear-gradient": ["srgb:0.25098,0.33333,0.85098,1.00000", "srgb:0.09804,0.10980,0.40000,1.00000"]},
  "groups": [
    {"layers": [{"glass": True, "image-name": "Bird.svg", "name": "Bird"}], "shadow": {"kind": "neutral", "opacity": 0.45}, "translucency": {"enabled": False, "value": 0}},
    {"layers": [{"glass": True, "image-name": "Strings.svg", "name": "Strings"}], "shadow": {"kind": "layer-color", "opacity": 0.5}, "translucency": {"enabled": True, "value": 0.15}},
    {"layers": [{"glass": True, "image-name": "Lyrates.svg", "name": "Lyrates"}], "shadow": {"kind": "layer-color", "opacity": 0.6}, "translucency": {"enabled": False, "value": 0}},
    {"layers": [{"glass": False, "image-name": "Glow.svg", "name": "Glow"}], "shadow": {"kind": "none", "opacity": 0}, "translucency": {"enabled": False, "value": 0}}
  ],
  "supported-platforms": {"squares": "shared"}
}
json.dump(icon, open(f"{out}/icon.json", "w"), indent=2)
