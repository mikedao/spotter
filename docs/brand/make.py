"""Spotter's brand images: the icon, the web app's icons and the Facebook group cover.

    python3 make.py     # needs rsvg-convert

Writes icon.svg + icon-1024.png and facebook-cover.svg/.png here, and the web app's
web/public/icon.png (512, square: manifest + apple-touch-icon) and icon.svg (rounded: the tab).

The mark is the one the share pictures use (web/app/models/share_svg.rb#mark),
in the app's Midnight colours.
"""
import subprocess

FONT = "Helvetica Neue, Arial, sans-serif"


def mark(rx=0, bg="bg", tile=True):
    """The mark, drawn in a 64 x 64 box; tile=False leaves out its square background."""
    back = f'<rect width="64" height="64" rx="{rx}" fill="url(#{bg})"/>' if tile else ""
    return f'''{back}
  <circle cx="32" cy="32" r="21" fill="none" stroke="#e7e5e4" stroke-width="3.5"/>
  <circle cx="32" cy="32" r="12" fill="none" stroke="#e7e5e4" stroke-width="3.5"/>
  <circle cx="37" cy="28" r="5.5" fill="url(#spot)"/>'''


DEFS = '''<linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#14305a"/><stop offset="1" stop-color="#070f1f"/></linearGradient>
  <radialGradient id="spot" cx="0.4" cy="0.35" r="0.7"><stop offset="0" stop-color="#f87171"/><stop offset="1" stop-color="#dc2626"/></radialGradient>'''


def icon(rx=0):
    """Square and full-bleed (app icons, maskable: the rings sit inside the safe zone),
    or with rounded corners (rx) for the browser tab."""
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 64 64">
  <defs>{DEFS}</defs>
  {mark(rx=rx)}
</svg>'''


def card(mm=2.6):
    """An air pistol card (ISSF sizes), a training group on it, the latest shot ringed."""
    size = 170 * mm
    radius = {n: (11.5 + (10 - n) * 16) / 2 * mm for n in range(1, 11)}
    black = 59.5 / 2 * mm
    out = [f'<rect x="{-size/2+10}" y="{-size/2+18}" width="{size}" height="{size}" rx="10" fill="#000" opacity="0.35"/>',
           f'<rect x="{-size/2}" y="{-size/2}" width="{size}" height="{size}" rx="10" fill="#f8f7f4"/>',
           f'<circle r="{black:.1f}" fill="#111"/>']
    for n, r in radius.items():
        out.append(f'<circle r="{r:.1f}" fill="none" stroke="{"#fff" if r < black - 0.5 else "#1f2937"}" stroke-width="1.6"/>')
    for n in range(1, 9):   # printed on all four sides, as on a real card
        mid = (radius[n] + radius[n + 1]) / 2
        col = "#fff" if mid < black else "#1f2937"
        for x, y in [(0, -mid), (0, mid), (-mid, 0), (mid, 0)]:
            out.append(f'<text x="{x:.1f}" y="{y + 6:.1f}" font-size="17" font-weight="600" fill="{col}" font-family="{FONT}" text-anchor="middle">{n}</text>')
    shots = [(-12, 9), (15, -6), (4, -14), (-8, -12), (11, 13), (-16, -5), (2, 1.5)]   # mm, y up; last = latest
    hole = 4.5 / 2 * mm
    for i, (x, y) in enumerate(shots):
        latest = i == len(shots) - 1
        out.append(f'<circle cx="{x*mm:.1f}" cy="{-y*mm:.1f}" r="{hole:.1f}" fill="{"#f59e0b" if latest else "#ef4444"}" stroke="#fff" stroke-width="2.5"/>')
    x, y = shots[-1]
    out.append(f'<circle cx="{x*mm:.1f}" cy="{-y*mm:.1f}" r="{hole + 8:.1f}" fill="none" stroke="#f59e0b" stroke-width="3.5"/>')
    return "\n    ".join(out)


def cover(w=1640, h=856):
    """Quiet on purpose: the mark, the name, one line, on plain midnight."""
    cx = w / 2
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">
  <defs>{DEFS}
    <linearGradient id="page" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#14305a"/><stop offset="1" stop-color="#070f1f"/></linearGradient>
  </defs>
  <rect width="{w}" height="{h}" fill="url(#page)"/>
  <g transform="translate({cx - 84} 176) scale(2.625)">{mark(tile=False)}</g>
  <text x="{cx}" y="494" font-size="132" font-weight="800" fill="#fff" font-family="{FONT}" text-anchor="middle" letter-spacing="-2">Spotter</text>
  <text x="{cx}" y="580" font-size="42" font-weight="600" fill="#cbd5e1" font-family="{FONT}" text-anchor="middle">DIY electronic target for 10 m air pistol &amp; rifle</text>
</svg>'''


open("icon.svg", "w").write(icon())
open("facebook-cover.svg", "w").write(cover())
subprocess.run(["rsvg-convert", "facebook-cover.svg", "-o", "facebook-cover.png"], check=True)
subprocess.run(["rsvg-convert", "-w", "1024", "-h", "1024", "icon.svg", "-o", "icon-1024.png"], check=True)

# The web app's icons.
web = "../../web/public"
open(f"{web}/icon.svg", "w").write(icon(rx=14).replace('width="1024" height="1024" ', ""))
subprocess.run(["rsvg-convert", "-w", "512", "-h", "512", "icon.svg", "-o", f"{web}/icon.png"], check=True)
