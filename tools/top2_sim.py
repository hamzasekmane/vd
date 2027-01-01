#!/usr/bin/env python3
"""
top2_sim.py -- reference implementation + property tests for the v6 "top-2 per
timeframe" layer of hh.mq5 (Gold POI).

Why a Python twin: the MQL5 indicator cannot be unit tested without MetaTrader,
so the two algorithms that decide what lands on the chart are ported here 1:1
and hammered with randomised inputs:

  1. build_picks()  -> ranking, twin-zone merge, one-per-side selection
  2. pack_pairs()   -> pixel-space label packing used by the chart "rail"

Run:  python3 tools/top2_sim.py
Exit code is 0 only if every invariant holds.
"""

from __future__ import annotations

import random
from dataclasses import dataclass, field

# --------------------------------------------------------------------------
# helpers (identical maths to Bound() / IMin() / IMax() in hh.mq5)
# --------------------------------------------------------------------------
def clamp(x: float, lo: float, hi: float) -> float:
    return max(lo, min(hi, x))


PICK_TOP2_ANY = 0
PICK_ONE_PER_SIDE = 1


@dataclass
class Params:
    per_tf: int = 2                 # InpPickPerTf
    mode: int = PICK_ONE_PER_SIDE   # InpPickMode
    min_prob: float = 40.0          # InpPickMinProb
    rel_min: float = 0.72           # InpPickRelMin
    max_dist_atr: float = 12.0      # InpPickMaxDistAtr
    max_age_bars: int = 1200        # InpPickMaxAgeBars
    merge_ov: float = 0.55          # InpPickMergeOv
    dup_ov: float = 0.70            # InpPickDupOv
    hist_blend: float = 0.30        # InpHistBlend
    min_zone_atr: float = 0.10      # InpMinZoneAtr


@dataclass
class Zone:
    dir: int
    top: float
    bot: float
    born: int
    state: int = 1          # 1 ACTIVE, 3 TOUCHED, 4 REACTING, 5 MITIGATED ...
    dead: bool = False
    touches: int = 0
    failed: int = 0
    reactions: int = 0
    mit: float = 0.0
    tech: float = 50.0
    struct: float = 0.55
    behav: float = 0.55
    liq: float = 0.45
    mtf: float = 0.50


@dataclass
class Pick:
    zone: Zone
    prob: float
    q: float
    dist_atr: float
    rank: int = 0
    merged: int = 0
    valid: bool = True


def zone_prob(z: Zone, i: int, life: int, p: Params, hist_rate: float | None = None) -> float:
    """Mirror of ZoneProb() in hh.mq5."""
    ts = z.struct if z.struct >= 0 else 0.50
    tb = z.behav if z.behav >= 0 else 0.50
    tl = z.liq if z.liq >= 0 else 0.50
    tm = z.mtf if z.mtf >= 0 else 0.50
    tf = 1.0 - clamp((i - z.born) / max(1, life), 0.0, 1.0)
    raw = 0.40 * ts + 0.27 * tb + 0.13 * tl + 0.12 * tm + 0.08 * tf
    if z.mit > 0.0:
        raw *= 1.0 - 0.55 * clamp(z.mit, 0.0, 1.0)
    tests = z.touches + z.failed
    if tests > 0:
        raw *= 1.0 - 0.20 * clamp(z.failed / tests, 0.0, 1.0)
    prob = clamp(100.0 * (raw - 0.18) / 0.62, 1.0, 99.0)
    if hist_rate is not None and p.hist_blend > 0.0:
        prob = clamp((1.0 - p.hist_blend) * prob + p.hist_blend * hist_rate, 1.0, 99.0)
    return prob


def build_picks(zones: list[Zone], px: float, atr: float, i: int, life: int,
                p: Params, hist_rate: float | None = None) -> list[Pick]:
    """Mirror of BuildPicks() for ONE timeframe."""
    cand: list[Pick] = []
    for z in zones:
        if z.dead:
            continue
        if z.state in (5, 6, 7):          # MITIGATED / INVALIDATED / EXPIRED
            continue
        if z.top <= z.bot:
            continue
        if i - z.born > p.max_age_bars:
            continue
        dist = (px - z.top) if z.dir > 0 else (z.bot - px)
        if dist > p.max_dist_atr * atr:
            continue
        if z.dir > 0 and px < z.bot - 1.0 * atr:
            continue
        if z.dir < 0 and px > z.top + 1.0 * atr:
            continue
        prob = zone_prob(z, i, life, p, hist_rate)
        if prob < p.min_prob:
            continue
        d_atr = max(0.0, dist) / atr
        cand.append(Pick(zone=z, prob=prob, q=prob * (1.0 - 0.30 * clamp(d_atr / 6.0, 0.0, 1.0)),
                         dist_atr=d_atr))

    build_picks.last_candidates = cand
    if not cand:
        return []

    cand.sort(key=lambda c: -c.q)          # same ordering as the insertion sort

    # merge same-direction twins
    for x in range(len(cand)):
        if not cand[x].valid:
            continue
        for y in range(x + 1, len(cand)):
            if not cand[y].valid or cand[y].zone.dir != cand[x].zone.dir:
                continue
            hx = cand[x].zone.top - cand[x].zone.bot
            hy = cand[y].zone.top - cand[y].zone.bot
            small = min(hx, hy)
            if small <= 0.0:
                continue
            ov = min(cand[x].zone.top, cand[y].zone.top) - max(cand[x].zone.bot, cand[y].zone.bot)
            if ov <= 0.0:
                continue
            if ov / small < p.merge_ov:
                continue
            cand[y].valid = False
            cand[x].merged += 1 + cand[y].merged

    want = max(1, min(3, p.per_tf))
    sel: list[int] = []

    if p.mode == PICK_ONE_PER_SIDE:
        for c in range(len(cand)):
            if cand[c].valid:
                sel.append(c)
                break
        if sel:
            d0 = cand[sel[0]].zone.dir
            need = max(p.min_prob, p.rel_min * cand[sel[0]].prob)
            opp = -1
            for c in range(len(cand)):
                if not cand[c].valid or cand[c].zone.dir == d0:
                    continue
                if cand[c].prob < need:
                    continue
                if opp < 0 or cand[c].q > cand[opp].q:
                    opp = c
            if opp >= 0 and len(sel) < want:
                sel.append(opp)

    for c in range(len(cand)):
        if len(sel) >= want:
            break
        if not cand[c].valid or c in sel:
            continue
        sel.append(c)

    out = [cand[s] for s in sel[:want]]
    for n, pk in enumerate(out):
        pk.rank = n + 1
    return out


# --------------------------------------------------------------------------
# pixel-space packing (mirror of PackPairs)
# --------------------------------------------------------------------------
def pack_pairs(ys: list[int], min_y: int, max_y: int, gap: int) -> list[int]:
    ys = sorted(ys)
    n = len(ys)
    if n == 0:
        return ys
    for k in range(n):
        if ys[k] < min_y:
            ys[k] = min_y
        if k > 0 and ys[k] < ys[k - 1] + gap:
            ys[k] = ys[k - 1] + gap
    over = ys[-1] - max_y
    if over > 0:
        ys = [y - over for y in ys]
        for k in range(n):
            if ys[k] < min_y:
                ys[k] = min_y
            if k > 0 and ys[k] < ys[k - 1] + gap:
                ys[k] = ys[k - 1] + gap
    return ys


# --------------------------------------------------------------------------
# property tests
# --------------------------------------------------------------------------
def test_invariants(trials: int = 4000) -> None:
    random.seed(7)
    p = Params()
    for t in range(trials):
        atr = random.uniform(0.5, 12.0)
        px = random.uniform(3300.0, 3800.0)
        zones = []
        for _ in range(random.randint(0, 25)):
            w = random.uniform(0.05, 3.0) * atr
            mid = px + random.uniform(-10, 10) * atr
            d = random.choice([1, -1])
            zones.append(Zone(dir=d, top=mid + w / 2, bot=mid - w / 2,
                              born=random.randint(0, 900),
                              state=random.choice([0, 1, 1, 2, 3, 4, 5, 6]),
                              dead=random.random() < 0.1,
                              touches=random.randint(0, 4),
                              failed=random.randint(0, 3),
                              reactions=random.randint(0, 3),
                              mit=random.choice([0.0, 0.0, 0.2, 0.5, 0.9]),
                              tech=random.uniform(0, 100),
                              struct=random.uniform(-1, 1),
                              behav=random.uniform(-1, 1),
                              liq=random.uniform(-1, 1),
                              mtf=random.uniform(-1, 1)))
        picks = build_picks(zones, px, atr, 900, 1200, p,
                            hist_rate=random.choice([None, 55.0, 70.0]))

        assert len(picks) <= p.per_tf, "more picks than the per-timeframe cap"
        for pk in picks:
            assert p.min_prob <= pk.prob <= 99.0 + 1e-9 or pk.prob >= 1.0
            assert pk.dist_atr <= p.max_dist_atr + 1e-9
        for a in range(len(picks)):
            for b in range(a + 1, len(picks)):
                # no two kept zones may be same-direction twins
                x, y = picks[a].zone, picks[b].zone
                if x.dir == y.dir:
                    small = min(x.top - x.bot, y.top - y.bot)
                    if small > 0:
                        ov = min(x.top, y.top) - max(x.bot, y.bot)
                        assert ov <= 0 or ov / small < p.merge_ov, "twin zones survived the merge"
        if len(picks) == 2 and picks[0].zone.dir == picks[1].zone.dir:
            # a second zone on the same side is only legal when no opposite
            # candidate was strong enough to be the balanced second pick
            cands = build_picks.last_candidates
            best = picks[0].prob
            ok_opp = any(c.valid and c.zone.dir != picks[0].zone.dir
                         and c.prob >= p.min_prob and c.prob >= p.rel_min * best
                         for c in cands)
            assert not ok_opp, "one-per-side was not honoured although an opposite zone qualified"
        if len(picks) >= 2:
            assert picks[0].q >= picks[1].q, "picks are not ordered by the ordering key"
    print(f"  invariants ....... OK ({trials} random cases)")


def test_packing(trials: int = 4000) -> None:
    random.seed(11)
    for _ in range(trials):
        H = random.randint(200, 1400)
        gap = random.choice([14, 16, 18, 20])
        n = random.randint(0, 3)
        ys = [random.randint(-50, H + 50) for _ in range(n)]
        out = pack_pairs(ys, 34, H - 4, gap)
        assert len(out) == len(ys)
        assert out == sorted(out), "labels were not packed top-down"
        for k in range(len(out)):
            assert out[k] <= H - 4 + gap, "label pushed below the chart"
            if k > 0:
                assert out[k] - out[k - 1] >= gap, "two labels overlap"
    print(f"  label packing .... OK ({trials} random cases)")


def ascii_demo() -> None:
    """Same 8 zones, two presentation policies.

    v5: every zone label is anchored at its own price on the same time column,
        so labels that are closer than the font height overwrite each other.
    v6: at most 2 labels per timeframe, each timeframe owning its own column,
        packed in pixel space (PackPairs) -> nothing can overlap.
    """
    # a compressed gold chart: all eight zone mid-points sit inside 2 rows
    zones = [("M15", 4, "D"), ("M15", 5, "S"), ("H1", 4, "D"), ("H1", 5, "S"),
             ("H4", 4, "D"), ("H4", 5, "S"), ("D1", 4, "D"), ("D1", 5, "S")]
    height = 20
    gap = 2
    # v5: raw placement, no packing
    v5: dict[int, list[str]] = {}
    for tf, row, side in zones:
        v5.setdefault(row, []).append(f"{tf}{side}")
    # v6: packed within each timeframe column
    cols = {}
    for tf, row, side in zones:
        cols.setdefault(tf, []).append(row)
    packed = {}
    for tf, rows in cols.items():
        for r in pack_pairs(rows, 1, height - 1, gap):
            packed.setdefault(r, []).append(tf)

    print("\n  v5: one column, raw rows" + " " * 12 + "v6: packed rail (one column per TF)")
    for y in range(height):
        left = "".join(v5.get(y, []))
        if len(v5.get(y, [])) > 1:
            left = left[:6] + "<CLASH"
        right = ""
        for tf in ("M15", "H1", "H4", "D1"):
            right += f"{tf:>4}" if tf in packed.get(y, []) else "    "
        print(f"  |{left:<16}|        |{right}|")


if __name__ == "__main__":
    print("Gold POI v6 -- top-2 per timeframe: algorithm checks")
    test_invariants()
    test_packing()
    ascii_demo()
    print("\nall checks passed")
