import math, os, sys, json, random
out = sys.argv[1]
os.makedirs(f"{out}/Assets", exist_ok=True)
random.seed(7)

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

base = (372, 612)

veil = []
count = 17
for k in range(count):
    t = k / (count - 1)
    apex = (420 + 230 * t, 150 + 40 * (t - 0.55) ** 2 * 4 + 25 * math.sin(k * 1.7))
    end = (520 + 300 * t ** 0.9, 470 + 210 * t + 30 * math.sin(k * 2.3))
    c1 = (base[0] - 30 + 60 * t, apex[1] + 120)
    c2 = (apex[0] + 120 + 60 * t, apex[1] - 40)
    pts = curve(base, c1, c2, end, 130)
    shade = random.choice(["#F6F3EC", "#ECE7DC", "#FFFFFF", "#E2DCCF"])
    veil.append(line(pts, shade, 2.4, ' stroke-opacity="0.95"'))
    for i in range(12, len(pts) - 1, 3):
        nx, ny, tx, ty = normal(pts, i)
        u = i / len(pts)
        blen = 22 + 30 * math.sin(math.pi * min(u * 1.2, 1))
        for side in (1, -1):
            dx = tx * 0.45 + nx * side * 0.7
            dy = ty * 0.45 + ny * side * 0.7 + 0.9
            L = math.hypot(dx, dy)
            p = pts[i]
            q = (p[0] + dx / L * blen, p[1] + dy / L * blen)
            m = ((p[0] + q[0]) / 2 + nx * side * 2, (p[1] + q[1]) / 2 - 3)
            veil.append(f'<path d="M{f(p)} Q{f(m)} {f(q)}" fill="none" stroke="{shade}" stroke-width="1.1" stroke-opacity="0.5" stroke-linecap="round"/>')
open(f"{out}/Assets/Veil.svg", "w").write(svg("\n".join(veil)))

def lyrate(p0, p1, p2, p3, maxw, curl_side):
    pts = curve(p0, p1, p2, p3, 220)
    (x1, y1), (x2, y2) = pts[-2], pts[-1]
    L = math.hypot(x2 - x1, y2 - y1); tx, ty = (x2 - x1) / L, (y2 - y1) / L
    nx, ny = -ty * curl_side, tx * curl_side
    r0 = 26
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
        if u < 0.12: return maxw * (0.25 + 0.75 * u / 0.12)
        if u < 0.72: return maxw
        return maxw * max(0.12, 1 - (u - 0.72) / 0.28 * 0.88)
    a, b = [], []
    for i, p in enumerate(allp):
        nx2, ny2, _, _ = normal(allp, i)
        w = width(i) / 2
        a.append((p[0] + nx2 * w, p[1] + ny2 * w)); b.append((p[0] - nx2 * w, p[1] - ny2 * w))
    parts = [poly(a + b[::-1], "#EFE8DC")]
    i = 14
    while i < int(n * 0.84):
        u = i / n
        span = int(2 + 4 * u)
        gap = int(6 + 3 * u)
        j = min(i + span, n - 1)
        q = [a[i], a[j], b[min(j + 4, n - 1)], b[min(i + 2, n - 1)]]
        parts.append(poly(q, "#A4512B", f' fill-opacity="{0.55 + 0.4 * u:.2f}"'))
        i += span + gap
    parts.append(line(a[:int(n * 0.86)], "#3E2A20", 3))
    parts.append(line(allp[:int(n * 0.9)], "#5A3A2A", 2, ' stroke-opacity="0.5"'))
    tip = allp[int(n * 0.86):]
    parts.append(line(tip, "#2A1C16", 5))
    return "\n".join(parts)

lyr = lyrate(base, (330, 440), (150, 380), (138, 236), 38, -1)
lyr += "\n" + lyrate(base, (470, 300), (760, 150), (884, 262), 38, 1)
open(f"{out}/Assets/Lyrates.svg", "w").write(svg(lyr))

bird = """
<path d="M336 652 C348 606 420 590 500 600 C560 608 602 630 622 662 C634 692 618 726 582 740 C522 762 432 760 386 738 C350 720 330 692 336 652 Z" fill="#45423E"/>
<path d="M356 706 C370 738 398 754 438 760 C414 734 396 714 382 692 Z" fill="#7F3A22"/>
<path d="M430 626 C500 618 568 640 604 676 C560 684 488 668 430 626 Z" fill="#524F4A"/>
<path d="M588 668 C606 646 636 634 666 634 C692 634 708 650 708 668 C708 686 692 698 670 700 C640 702 610 696 592 686 Z" fill="#45423E"/>
<path d="M636 692 C656 702 682 702 698 692 C688 708 660 712 638 702 Z" fill="#8A4A2C"/>
<path d="M704 655 L776 664 L706 669 Z" fill="#3A3633"/>
<path d="M704 674 L762 698 L702 683 Z" fill="#3A3633"/>
<circle cx="680" cy="656" r="6.5" fill="#111"/>
<circle cx="680" cy="656" r="9" fill="none" stroke="#6E716E" stroke-width="2"/>
<path d="M470 756 L462 866 M462 866 L424 880 M462 866 L468 888 M462 866 L500 878" stroke="#6E6964" stroke-width="11" stroke-linecap="round" stroke-linejoin="round" fill="none"/>
<path d="M540 754 L566 862 M566 862 L530 878 M566 862 L576 884 M566 862 L604 872" stroke="#6E6964" stroke-width="11" stroke-linecap="round" stroke-linejoin="round" fill="none"/>
"""
open(f"{out}/Assets/Bird.svg", "w").write(svg(bird))

mound = '<path d="M20 1140 C60 960 240 880 512 876 C790 880 960 960 1000 1140 Z" fill="#3B2B1F"/><path d="M190 930 C300 896 420 886 512 886 C620 886 730 896 840 930" stroke="#4E3a29" stroke-width="10" fill="none" stroke-linecap="round" stroke-opacity="0.7"/>'
open(f"{out}/Assets/Mound.svg", "w").write(svg(mound))

icon = {
  "fill": {"linear-gradient": ["srgb:0.17647,0.23922,0.18431,1.00000", "srgb:0.06275,0.08627,0.06667,1.00000"]},
  "groups": [
    {"layers": [{"glass": False, "image-name": "Veil.svg", "name": "Veil"}], "shadow": {"kind": "neutral", "opacity": 0.35}, "translucency": {"enabled": True, "value": 0.2}},
    {"layers": [{"glass": True, "image-name": "Lyrates.svg", "name": "Lyrates"}], "shadow": {"kind": "neutral", "opacity": 0.5}, "translucency": {"enabled": False, "value": 0}},
    {"layers": [{"glass": True, "image-name": "Bird.svg", "name": "Bird"}], "shadow": {"kind": "neutral", "opacity": 0.5}, "translucency": {"enabled": False, "value": 0}},
    {"layers": [{"glass": False, "image-name": "Mound.svg", "name": "Mound"}], "shadow": {"kind": "none", "opacity": 0}, "translucency": {"enabled": False, "value": 0}}
  ],
  "supported-platforms": {"squares": "shared"}
}
json.dump(icon, open(f"{out}/icon.json", "w"), indent=2)

