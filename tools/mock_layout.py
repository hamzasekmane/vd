#!/usr/bin/env python3
"""
mock_layout.py -- draw a *mock* (not a screenshot) of the two presentation
layers, using the same geometry rules as hh.mq5:

  v5: every zone/level label anchored at the last bar on one column, spaced by
      0.5 x ATR in price units -> collisions when the chart is compressed.
  v6: at most 2 zones per timeframe, one pixel column per timeframe on the
      right, chip y-positions packed with a guaranteed gap, one panel.

Output: docs/layout_v6_mock.png
"""

from PIL import Image, ImageDraw, ImageFont
import math, random

W, H = 1500, 780
FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"
BG = (14, 16, 22)
GRID = (32, 36, 46)
UP, DN = (38, 166, 108), (205, 74, 74)
TXT, DIM = (201, 209, 217), (139, 148, 158)
DEM, SUP, GOLD = (46, 204, 113), (235, 87, 87), (240, 192, 0)
CHIP = (24, 27, 38)
PANEL = (16, 18, 24)

f8 = ImageFont.truetype(FONT, 11)
f9 = ImageFont.truetype(FONT, 12)
f10 = ImageFont.truetype(FONT, 13)
f11 = ImageFont.truetype(FONT, 15)
f12 = ImageFont.truetype(FONT, 16)


def candles(dr, x0, x1, y0, y1, lo, hi, seed=5, n=150, wick_only=False):
    """random-walk candles mapped into the price window [lo, hi]"""
    random.seed(seed)
    px = (lo + hi) / 2
    path = []
    for i in range(n):
        px += random.gauss(0, (hi - lo) * 0.006)
        px = max(lo + (hi - lo) * 0.05, min(hi - (hi - lo) * 0.05, px))
        path.append(px)
    step = (x1 - x0) / n

    def ymap(p):
        return y1 - (p - lo) / (hi - lo) * (y1 - y0)

    for i, p in enumerate(path):
        cx = x0 + i * step
        o = path[i - 1] if i else p
        c = p
        hi_ = max(o, c) + abs(random.gauss(0, (hi - lo) * 0.002))
        lo_ = min(o, c) - abs(random.gauss(0, (hi - lo) * 0.002))
        col = UP if c >= o else DN
        dr.line([(cx, ymap(hi_)), (cx, ymap(lo_))], fill=col, width=1)
        top, bot = ymap(max(o, c)), ymap(min(o, c))
        dr.rectangle([cx - step * 0.3, top, cx + step * 0.3, max(bot, top + 1)], fill=col)
    return ymap


def panel(dr, x, y, rows, width_px, font, row_h, title=None):
    w = width_px
    h = len(rows) * row_h + 12
    dr.rectangle([x, y, x + w, y + h], fill=PANEL, outline=(56, 64, 84))
    for i, (txt, col) in enumerate(rows):
        dr.text((x + 8, y + 6 + i * row_h), txt, fill=col, font=font)
    return h


def chip(dr, x, y, txt, col, font, hpx):
    tw = dr.textlength(txt, font=font)
    dr.rectangle([x, y, x + tw + 10, y + hpx], fill=CHIP, outline=col)
    dr.text((x + 5, y + (hpx - font.size) / 2 - 1), txt, fill=col, font=font)


def draw_v6(dr, ox, oy, cw, ch):
    lo, hi = 3555.0, 3650.0
    ymap = candles(dr, ox + 10, ox + cw - 400, oy + 30, oy + ch - 10, lo, hi, seed=5)

    zones = [  # (tf, dir, bot, top)
        ("M15", +1, 3576.5, 3579.5), ("M15", -1, 3592.0, 3594.6),
        ("H1", +1, 3571.5, 3576.2), ("H1", -1, 3610.0, 3616.5),
        ("H4", +1, 3559.1, 3567.4), ("H4", -1, 3630.5, 3641.0),
        ("D1", +1, 3555.0, 3560.0), ("D1", -1, 3643.0, 3649.0),
    ]
    rect_x2 = ox + cw - 396
    for i, (tf, d, bot, top) in enumerate(zones):
        col = DEM if d > 0 else SUP
        x1 = ox + 620 + (i % 4) * 70
        dr.rectangle([x1, ymap(top), rect_x2, ymap(bot)], outline=col, width=1)

    # rail: one column per timeframe, chips packed vertically
    tfs = ["M15", "H1", "H4", "D1"]
    font = f9
    chip_h = 15
    gap = chip_h + 2
    min_y = oy + 30 + chip_h + 6
    for col_i, tf in enumerate(tfs):
        xcol = ox + cw - 8 - 76 * (col_i + 1)
        chip(dr, xcol, oy + 32, tf + ("*" if tf == "H1" else ""), GOLD, font, chip_h)
        ys = []
        for i, (t, d, b, tp) in enumerate([z for z in zones if z[0] == tf]):
            ys.append([ymap((b + tp) / 2), i, d, tp - b])
        ys.sort(key=lambda r: r[0])
        for k in range(len(ys)):
            if ys[k][0] < min_y:
                ys[k][0] = min_y
            if k and ys[k][0] < ys[k - 1][0] + gap:
                ys[k][0] = ys[k - 1][0] + gap
        probs = [71, 64, 81, 58, 77, 61, 71, 55]
        pi = 0
        for y, i, d, hgt in ys:
            txt = f"{i + 1}{'D' if d > 0 else 'S'} {probs[(tfs.index(tf) * 2 + i) % len(probs)]}"
            chip(dr, xcol, y, txt, DEM if d > 0 else SUP, font, chip_h)

    rows = [
        ("GOLD POI v6  |  XAUUSD M30  |  LONDON  |  ATR 4.1  |  spread 12 (0.12)", TXT),
        ("TOP-2 PER TIMEFRAME   P = confluence weight 0-100   D=demand  S=supply", DIM),
        ("M15  #1 D 3576.5-3579.5 P71 TEST d1.2 R2.1  |  #2 S 3592.0-3594.6 P64 ACT d0.4 R1.6", TXT),
        ("H1*  #1 D 3571.5-3576.2 P81 ACT d1.4 R2.6  |  #2 S 3610.0-3616.5 P58 ACT d4.1 R1.9", GOLD),
        ("H4   #1 D 3559.1-3567.4 P77 ACT d2.9 R2.0  |  #2 S 3630.5-3641.0 P61 ACT d7.3 R2.4", TXT),
        ("D1   #1 D 3555.0-3560.0 P66 ACT d6.0 R3.1  |  #2 S 3643.0-3649.0 P55 ACT d9.8 R3.6", TXT),
        ("----------------------------------------------------------------------------", (56, 64, 84)),
        ("PLAN  BUY H1 3571.5-3576.2 | SL 3569.6 | TP 3594.6 | RR 2.6 | WAIT 1.4 ATR", DEM),
        ("BIAS  LONG +0.34 | regime RANGING | flow E | macro B | news clear", TXT),
        ("HIST  H1 zone touches n=41 reaction 62% | blended 30% into P | pick 0.8 ms", DIM),
        ("NOTE  P ranks confluence; size the risk on the zone, never on P alone.", DIM),
    ]
    rail_left = ox + cw - 8 - 76 * 5 - 12
    panel(dr, ox + 14, oy + 26, rows, min(620, rail_left - ox - 30), f8, 15)


def draw_v5(dr, ox, oy, cw, ch):
    lo, hi = 3555.0, 3650.0
    ymap = candles(dr, ox + 10, ox + cw - 20, oy + 30, oy + ch - 10, lo, hi, seed=5)
    # one column, raw placement -> collisions
    labels = [("M30 SUPPLY OB 58 | ACTIVE", 3616.5), ("H1 DEMAND OB 67 | REACTING", 3576.2),
              ("M15 SUPPLY FVG 60 | ACTIVE", 3610.0), ("EQH", 3594.6), ("EQH", 3594.2),
              ("BSL", 3593.8), ("POC [tick-vol, class C]", 3593.4), ("PDH", 3593.0),
              ("M15 DEMAND OB 71", 3579.5), ("H4 DEMAND OB 74", 3567.4), ("CHOCH", 3576.0),
              ("D1 SUPPLY OB 55", 3641.0), ("ASIA HI", 3601.0), ("SUPPLY H1 3610-3616", 3613.0)]
    x = ox + cw - 240
    for txt, p in labels:
        y = ymap(p)
        dr.text((x, y - 5), txt, fill=(210, 214, 220), font=f9)
    for tf, d, bot, top in [("M30", -1, 3614.0, 3617.0), ("H1", +1, 3574.0, 3577.0)]:
        dr.rectangle([ox + 60, ymap(top), ox + cw - 20, ymap(bot)],
                     outline=DEM if d > 0 else SUP, width=2)
    rows = [
        ("H1 NO TREND   ADX 23 (min 20)  EMA50<EMA200 | structure Bullish", TXT),
        ("HTF BIAS | D1 Bearish / H4 Bullish", TXT),
        ("STATE: NO TREND - stand aside | last reject: zone broken", TXT),
        ("MAIN WAITING ZONES | H1 ONLY", GOLD),
        ("DEMAND H1 3559.10-3567.45 FVG | REACTING | dist 11.46", TXT),
        ("SUPPLY H1 3596.20-3605.19 FVG | ACTIVE | dist 17.64", TXT),
        ("HISTORY TEST (spread in, no slippage)", GOLD),
        ("H1 n=31 win 48% avgR +0.36 | LTF n=11 8R maxDD 2.0R", TXT),
        ("sample too small to trust (OOS < 30)", (240, 140, 60)),
        ("Zone engine: NONE", TXT),
        ("MHO IS IN CONTROL (closed bars, not a signal)", GOLD),
        ("BALANCED net +25 / 100", TXT),
        ("prev H 3572.69 (broken) L 3513.66 (swept & rejected)", TXT),
    ]
    panel(dr, ox + 14, oy + 26, rows, 430, f8, 15)
    panel(dr, ox + 14, oy + 26 + 14 * 15 + 18,
          [("MHO IS IN CONTROL (closed bars, not a signal)", GOLD), ("no side: stand aside", TXT)],
          380, f8, 15)


def main():
    global W, H
    W, H = 1560, 1120
    img = Image.new("RGB", (W, H), BG)
    dr = ImageDraw.Draw(img)
    dr.text((18, 8), "v5  -  what your screenshot shows: one label column, three text panels, every timeframe on top of each other",
            fill=(235, 120, 120), font=f11)
    draw_v5(dr, 0, 24, W, 520)
    dr.line([(0, 552), (W, 552)], fill=(60, 66, 82), width=2)
    dr.text((18, 562), "v6  -  at most two zones per timeframe, one panel, one pixel column per timeframe on the right (packed, cannot overlap)",
            fill=DEM, font=f11)
    draw_v6(dr, 0, 578, W, 520)
    dr.text((18, H - 20),
            "mock-up drawn with the same geometry as hh.mq5 (76 px columns, gap-packed chips, panel width limited by the rail) - not a screenshot",
            fill=DIM, font=f9)
    img.save("docs/layout_v6_mock.png")
    print("written docs/layout_v6_mock.png", img.size)


if __name__ == "__main__":
    main()
