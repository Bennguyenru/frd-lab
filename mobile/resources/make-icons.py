# Draws every icon and launch image of the two apps from the lab mark. Needs Pillow. Run: python3 resources/make-icons.py
from PIL import Image, ImageDraw
from pathlib import Path
M = Path(__file__).resolve().parent.parent
RES, AS = M / 'android/app/src/main/res', M / 'ios/App/App/Assets.xcassets'
NAVY, WHITE, TURQ = (0, 3, 61), (255, 255, 255), (58, 221, 194)

def mark(size, share, fg=WHITE, dot=TURQ, bg=(0, 0, 0, 0), pad_box=None):
    """The mark (54 units tall, centred on 33,33 of a 64 grid) at `share` of the height of a square image."""
    k = 4; n = size * k; im = Image.new('RGBA', (n, n), bg if len(bg) == 4 else bg + (255,)); d = ImageDraw.Draw(im)
    u = n * share / 47.5; X = lambda x: n / 2 + (x - 33.5) * u; Y = lambda y: n / 2 + (y - 32.6) * u; w = 8.5 * u
    pts = [(20, 52), (20, 31)]
    for i in range(1, 41):                       # cubic C 20 19, 27 13, 39 13
        t = i / 40; a, b, c, e = (1 - t) ** 3, 3 * t * (1 - t) ** 2, 3 * t * t * (1 - t), t ** 3
        pts.append((20 * a + 20 * b + 27 * c + 39 * e, 31 * a + 19 * b + 13 * c + 13 * e))
    pts.append((48, 13))
    def line(ps):
        q = [(X(x), Y(y)) for x, y in ps]; d.line(q, fill=fg, width=round(w), joint='curve')
        for x, y in q: d.ellipse([x - w / 2, y - w / 2, x + w / 2, y + w / 2], fill=fg)
    line(pts); line([(20, 35), (33, 35)])
    r = 5.6 * u; d.ellipse([X(45.5) - r, Y(35) - r, X(45.5) + r, Y(35) + r], fill=dot)
    return im.resize((size, size), Image.LANCZOS)

Image.open(M / 'resources/icon.png').convert('RGB').save(AS / 'AppIcon.appiconset/AppIcon-512@2x.png')
# Over 25 MB unpacked (2732 px) iOS skips the launch image and shows black, so 2000 px at most.
sp = Image.new('RGB', (2000, 2000), NAVY); m = mark(420, .9); sp.paste(m, (790, 790), m)
for f in (AS / 'Splash.imageset').glob('*.png'): sp.save(f, optimize=True)
for name, s in dict(mdpi=48, hdpi=72, xhdpi=96, xxhdpi=144, xxxhdpi=192).items():
    d = RES / f'mipmap-{name}'
    mark(s * 108 // 48, .40).save(d / 'ic_launcher_foreground.png')
    sq = mark(s, .62, bg=NAVY); big = s * 4
    for fn, rad in (('ic_launcher', big // 6), ('ic_launcher_round', big // 2)):
        a = Image.new('L', (big, big), 0); ImageDraw.Draw(a).rounded_rectangle([0, 0, big - 1, big - 1], rad, fill=255)
        o = sq.copy(); o.putalpha(a.resize((s, s), Image.LANCZOS)); o.save(d / f'{fn}.png')
    (RES / f'drawable-{name}').mkdir(exist_ok=True)
    mark(s // 2, .92, dot=WHITE).save(RES / f'drawable-{name}/ic_stat_frd.png')     # white shape for the status bar
