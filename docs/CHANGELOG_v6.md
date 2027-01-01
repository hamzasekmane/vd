# Changelog — Gold POI

## 6.00.1 — audit pass (2027-01-01)

الكامل في `docs/AUDIT_v6.md`. كل بند أدناه مؤكَّد ومُصلَح، ولم تُضَف أي قاعدة تحليل جديدة.

### Fixed
- **لوحة v6 كانت تُقصّ**: لم تُقس النصوص إطلاقًا. الآن `CleanTextPx`/`CleanFit` تقيس بخط
  الرسم الفعلي وتقصّر على حدود الكلمات، وثلاث درجات تفصيل (`PickRow(e,level)`)، وخلفية
  بمقاس أوسع صف. سبب النص المشوَّش `... NO M) H4 CIS` و`PLAN` المتجاوز.
- **وحدة قياس الخط**: `TextSetFont` بالاصطلاح الموجب (نقاط) ليطابق `OBJPROP_FONTSIZE`، مع
  `InpCleanCharW` كمعايرة يدوية (0 = قياس تلقائي).
- **اللوحة والسكة**: هندسة واحدة (`RailColWidth/RailCols/RailLeftEdge/g_cpPanelRight`) فلا
  تتراكب عند أي عرض شارت.
- **`ScoreMTF`**: كان يمسح كل مناطق كل إطار لكل مرشح، وخريطة الدلاء في طبقة v6 كانت ميتة.
  الآن خريطة واحدة `PK_BK=512` بمجاميع بادئة: O(1) لكل استعلام، صفر إغفال، ودقة دلو واحد
  (≈ maxATR/16) موثّقة في الكود.
- **`PLAN`**: يُشتق من نفس `SPick` المعروضة (`bot/top/sl/tp/rr`) + سطر `CONFLICT` عند مخالفة
  الانحياز بدل إخفاء التعارض.
- **`OnCalculate`**: تمرير الشارت للخلف/تحميل التاريخ لا يهدم ويعيد بناء المحركات إن لم تظهر
  شمعة مغلقة جديدة؛ والحذف يبدأ من `prev_calculated` لا قبله.
- **الإشعارات**: `AlertDataFresh()` يمنع إعلان سيناريو بعد عطلة/انقطاع طويل (الحداثة بالساعة لا
  بعدد الشموع فقط).
- **`StepLevel`**: المستوى لا يُعلَّم «مكسوحًا» إلا عند نجاح فحص الفتيل/الإغلاق.
- **كائنات الشارت**: `PruneArrows` يبقي أحدث 200 سهم لكل نوع (كانت تتراكم بلا حد).
- **CSV**: كتابة واحدة كل 5 دقائق بدل كل شمعة.
- **`CpLabel`**: لا كتابة نصية إن لم يتغيّر.
- **`PickEnabled`**: بوابة واحدة للترتيب واللوحة والسكة (كانت اللوحة تُدرج إطارًا قد يتخطاه الترتيب).
- **التسمية**: الوصف ومجموعتا المدخلات لم تعُد تسمّي النتيجة «probability» — `P` وزن تلاقٍ.

### Verification
- `tools/top2_sim.py`: 8000 فحص ✔.
- هيكل g++ تحت ASan/UBSan: خريطة MTF مقابل مسح ساذج 48,000 استعلام (0 اختلاف)، 14,428 اختبار
  تداخل (0 إغفال)، ثوابت `BuildPicks` (0 فشل)، ملاءمة اللوحة على 7 عروض (0 فشل).
- توازن الأقواس بعد إزالة التعليقات: 706/706 · 3634/3634 · 1748/1748.
- **MetaEditor F7 لم يُنفَّذ** (غير متاح في بيئة المراجعة).

---

## 6.00 — clean layer: top-2 weighted zones per timeframe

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
- **O(1) cross-timeframe overlap test**: a 192-bucket price histogram per engine was intended to
  replace the O(zones²) scan inside `ScoreMTF` (`BuildBuckets`, `BucketOf`, `PickMtf`); it was
  never wired in and was removed in 6.00.1, which hooks a single 512-bucket map into
  `ScoreMTF` and `RankAll` instead.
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
