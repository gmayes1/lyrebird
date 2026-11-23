import math, os, sys
out = sys.argv[1]
os.makedirs(f"{out}/Assets", exist_ok=True)

def bez(p0, p1, p2, p3, t):
    u = 1 - t
    return tuple(u**3*a + 3*u*u*t*b + 3*u*t*t*c + t**3*d for a, b, c, d in zip(p0, p1, p2, p3))

def curve(segs, n=120):
    pts = []
    for s in segs:
        for i in range(n):
            pts.append(bez(*s, i / n))
    pts.append(segs[-1][3])
    return pts

def svg(body):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">\n{body}\n</svg>\n'

def fmt(p): return f"{p[0]:.1f} {p[1]:.1f}"

def ribbon(pts, width, side):
    n = len(pts)
    left, right = [], []
    for i, p in enumerate(pts):
        a = pts[max(i - 1, 0)]; b = pts[min(i + 1, n - 1)]
        dx, dy = b[0] - a[0], b[1] - a[1]
        L = math.hypot(dx, dy) or 1
        nx, ny = -dy / L * side, dx / L * side
        t = i / (n - 1)
        w = width(t)
        left.append((p[0] + nx * w * 0.5, p[1] + ny * w * 0.5))
        right.append((p[0] - nx * w * 0.5, p[1] - ny * w * 0.5))
    return left, right

def poly(pts, fill, extra=""):
    return f'<path d="M{fmt(pts[0])} ' + " ".join("L" + fmt(p) for p in pts[1:]) + f' Z" fill="{fill}"{extra}/>'

def lyrate(segs, side):
    pts = curve(segs)
    width = lambda t: 16 + 40 * math.sin(math.pi * min(t / 0.92, 1)) ** 0.8 + (6 if t > 0.92 else 0)
    outer, inner = ribbon(pts, width, side)
    parts = [poly(outer + inner[::-1], "#2E140A")]
    mid = [((o[0] * 0.38 + i[0] * 0.62), (o[1] * 0.38 + i[1] * 0.62)) for o, i in zip(outer, inner)]
    parts.append(poly(mid + inner[::-1], "#7B3B1F"))
    n = len(pts); bands = 19
    for k in range(bands):
        a = int((0.08 + 0.86 * k / bands) * (n - 1)); b = int((0.08 + 0.86 * (k + 0.44) / bands) * (n - 1))
        seg = list(range(a, b + 1))
        win = [mid[i] for i in seg] + [inner[i] for i in seg][::-1]
        parts.append(poly(win, "#EBC48E", ' fill-opacity="0.8"'))
    parts.append('<path d="M' + fmt(pts[0]) + " " + " ".join("L" + fmt(p) for p in pts[1:]) + '" fill="none" stroke="#2A120A" stroke-width="3" stroke-linecap="round"/>')
    return "\n".join(parts)

base = (590, 770)
left = [(base, (360, 712), (196, 452), (318, 214)), ((318, 214), (352, 150), (318, 104), (262, 126))]
right = [tuple((1188 - p[0], p[1]) for p in s) for s in left]
right[0] = ((606, 770),) + right[0][1:]
open(f"{out}/Assets/Lyrates.svg", "w").write(svg(lyrate(left, 1) + "\n" + lyrate(right, -1)))

strings = []
count = 13
for k in range(count):
    f = k / (count - 1)
    top = (372 + f * 444, 250 - 70 * math.sin(math.pi * f))
    start = (598 + (f - 0.5) * 24, 772)
    c1 = (start[0] + (f - 0.5) * 120, 600)
    c2 = (top[0] + (f - 0.5) * 140, top[1] + 170)
    pts = []
    for i in range(161):
        t = i / 160
        p = bez(start, c1, c2, top, t)
        wob = 4.5 * math.sin(t * math.pi * 3) * (1 if k % 2 else -1) * t
        pts.append((p[0] + wob, p[1]))
    d = "M" + fmt(pts[0]) + " " + " ".join("L" + fmt(p) for p in pts[1:])
    w = 7.5 if k in (5, 7) else 4.5
    strings.append(f'<path d="{d}" fill="none" stroke="#EEF2FF" stroke-width="{w}" stroke-linecap="round" stroke-opacity="0.95"/>')
open(f"{out}/Assets/Strings.svg", "w").write(svg("\n".join(strings)))

bird = """
<path d="M618 772 C596 730 540 704 476 700 C430 697 396 682 372 656 C352 634 350 604 330 586 C306 566 270 568 258 590 L212 600 L260 612 C266 632 286 640 306 644 C330 650 344 672 346 704 C350 772 384 836 452 856 C526 876 594 836 618 772 Z" fill="#46332A"/>
<path d="M306 644 C330 650 344 672 346 704 C348 728 354 750 364 768 C340 748 318 712 300 672 C294 660 296 650 306 644 Z" fill="#9A5532"/>
<path d="M364 768 C384 830 430 856 486 862 C540 866 590 836 612 790 C560 820 470 830 410 800 C390 790 374 780 364 768 Z" fill="#6F6158"/>
<path d="M604 778 C560 756 494 752 440 770 C492 786 556 794 604 778 Z" fill="#5E4537"/>
<path d="M596 794 C552 786 494 790 452 808 C506 816 560 814 596 794 Z" fill="#553C2E"/>
<circle cx="292" cy="594" r="10" fill="#E9DCC6"/>
<circle cx="292" cy="594" r="5.5" fill="#120A06"/>
<path d="M448 852 L436 934 M436 934 L398 944 M436 934 L450 952 M436 934 L468 942" stroke="#5E5650" stroke-width="13" stroke-linecap="round" fill="none"/>
<path d="M512 858 L520 934 M520 934 L484 948 M520 934 L532 954 M520 934 L552 942" stroke="#5E5650" stroke-width="13" stroke-linecap="round" fill="none"/>
"""
open(f"{out}/Assets/Bird.svg", "w").write(svg(bird))

glow = '''<defs><radialGradient id="g" cx="580" cy="430" r="430" gradientUnits="userSpaceOnUse">
<stop offset="0" stop-color="#E0894A" stop-opacity="0.42"/><stop offset="0.55" stop-color="#9A3B5E" stop-opacity="0.16"/><stop offset="1" stop-color="#2A1238" stop-opacity="0"/></radialGradient></defs>
<rect width="1024" height="1024" fill="url(#g)"/>'''
open(f"{out}/Assets/Glow.svg", "w").write(svg(glow))
