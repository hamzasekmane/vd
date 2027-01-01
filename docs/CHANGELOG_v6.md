# Changelog — Gold POI

## 6.00 — clean layer: top-2 probability zones per timeframe

### Added
- **Per-timeframe ranking** (`BuildPicks`): filters, orders by `Q = P·(1 − 0.30·min(d/6,1))`,
  merges same-side twins, then keeps at most `InpPickPerTf` zones per timeframe
  (default 2, preferred one demand + one supply).
- **`P` — confluence weight 0–100** (`ZoneProb`): 40% structure, 27% behaviour, 13% liquidity,
  12% higher-timeframe agreement, 8% freshness; penalised by mitigation and failed tests;
  optionally blended with the engine's own observed reaction rate (`InpHistBlend`).
- **De-cluttering rail**: one pixel column per timeframe on the right edge, chips placed by
  `ChartTimePriceToXY` and packed in pixel space (`PackPairs`) → labels can never overlap.
- **Single compact panel** (`RenderCleanPanel`, ≤ 24 rows): header, top-2 per timeframe,
  `PLAN` (entry / SL / TP / RR / state), `BIAS`, calibration line, one-line disclaimer.
- **`PLAN` line**: entry at the zone edge, SL 0.25 ATR behind it, TP at the first opposing
  structure, RR computed live, plus `RISK` warnings for compressed ranges.
- **O(1) cross-timeframe overlap test**: a 192-bucket price histogram per engine replaces the
  O(zones²) scan inside `ScoreMTF` (`BuildBuckets`, `BucketOf`, `PickMtf`).
- **Chart-change handling**: `OnChartEvent` re-renders the rail after zoom/scroll/rescale
  (throttled to 180 ms).
- **`tools/top2_sim.py`**: Python reference implementation of the selection and packing
  algorithms + 8,000 randomised property checks.

### Fixed
- Chart labels no longer collide: placement moved from price-space staggering (0.5 × ATR)
  to pixel-space packing with a guaranteed gap.
- The "second pick" search used the highest-ranked opposite zone even when it failed the
  strength threshold, silently dropping a stronger opposite zone. It now selects the best
  *qualifying* opposite zone.
- Duplicate zones covering the same price from different timeframes are suppressed only when
  they are the same size; nested (smaller, precise) zones are preserved.
- Dead, mitigated, invalidated, oversized, stale and far-away zones are no longer drawn.
- Three overlapping text panels reduced to one panel in clean mode.

### Changed
- `InpCleanLayer` (default `true`). Set it to `false` to restore the complete v5 drawing.
- `RenderStatic`, `RenderDashboard`, `RenderTrendDash`, `RenderTrend` and `RenderGuide`
  return immediately while the clean layer is on.
- Version string `Gold POI v6 top2`; `#property version` 6.00.
- New inputs are validated in `ValidInputs()`.

### Unchanged
- All detection engines (structure, order blocks, FVG, liquidity sweeps, profiles, sessions,
  order-flow estimates, USD macro, Asia sweep + MSS + FVG model, trend entry, guide).
- All 16 indicator buffers and their published values.
- Alerts, notifications and the analysis-only policy (the indicator never trades).
