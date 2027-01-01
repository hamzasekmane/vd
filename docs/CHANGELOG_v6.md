# Changelog — Gold POI

## 7.00 — six intelligence layers (price action, liquidity, regime, confirmation, learning, dashboard)

Full Arabic write-up: `docs/V7_AR.md`. Plan it implements: `docs/PLAN_v7_AR.md`.

Every phase ships behind no new threshold: one new input in total (`InpConfEngine`,
off by default). No weight, gate, buffer, ENUM_GP_REGIME or `IsConfirmed` was changed.

- **Phase 1 — price action.** `CEngine::UpdateMomentum()`: the delta of the newest
  bar against the mean of the last `InpFlowDivBars` bars, normalised by the larger
  of the two, so acceleration is measured without a threshold. `SZone.momD`
  (signed for the zone) and `SZone.failCont` (the leg into the zone lost
  momentum). `Exhaust()` is now evaluated once per bar instead of per zone.
- **Phase 2 — liquidity map.** `LevelExternal()` splits the ten pool codes into
  external (BSL/SSL/PDH/PDL/PWH/PWL/ASH/ASL) and internal (EQH/EQL);
  `SZone.sweepLvCode` records which pool a confirmed sweep liquidated;
  `induce` marks an internal pool inside the zone (same 0.3 ATR tolerance that
  already scored liquidity); `stopRun` marks a confirmed external sweep that was
  reclaimed. New `LIQ` panel row with pool counts and the next target each way.
- **Phase 3 — regime detail.** `UpdateRegimeDetail()` derives STRONG/WEAK,
  ACCUM/DISTRIB (thirds of the measured range, POC as fallback), EXPAND,
  COMPRESS, NEWS, TRANS on top of the untouched `RG_*` primary classification.
- **Phase 4 — central confirmation.** `SEvidence` + `ConfBuild()` /
  `ConfStateOf()`: ten evidence items and eight gates, all reusing existing
  inputs, producing NONE / WATCH / SETUP / CONFIRMED plus the reason of the first
  failing gate. CONFIRMED is still produced only by `ComputeScenario`, so the
  layer explains and cannot create or suppress a signal.
- **Phase 5 — learning.** `SetupType()` labels every zone exclusively; new
  `stTyN/stTyOK` (by type) and `stOiN/stOiOK` (out-of-sample subset) buckets; the
  OOS cutoff is a birth-time split fixed once per session and carried through the
  periodic rebuild. `PrintStats` gained the type / timeframe / IS-vs-OOS tables
  and the panel `HIST` row now shows IS and OOS continuation.
- **Phase 6 — dashboard.** `LastStructureText()` (latest structure event with its
  age), `STATE` row with the evidence lists, `REJECT`/`AGAINST` rows. Panel
  maximum is 20 rows of `CP_ROWS=24`.
- `#property version` 7.00, panel header GOLD POI v7.

Verification: balance 788/788 · 4022/4022 · 1929/1929 (6228 lines); seven g++
harnesses on the extracted functions (phase 1 momentum, phase 2 pool
classification, phase 3 regime detail 14 branches, phase 4 13 gate scenarios,
phase 5 32 flag combinations, phase 6 event selection, plus a 300,000-case
regression proving the rewritten liquidity loop still contributes exactly one
+0.15 bonus, as the pre-v7 `break` did) — all passed;
`tools/top2_sim.py` clean; still zero trading functions; **MetaEditor not run
here**.

## 6.02 — deep audit: silent series hole, statistics reset, Asia fill-bar look-ahead

Full report: `docs/AUDIT_v601_DEEP.md`.

### Fixed (no signal, threshold or weight was touched)
- **`ContiguousCount()`** — a short `CopyRates` range is no longer appended as is:
  only the longest internally contiguous prefix is added and the rest is retried on
  the next tick. Applied to the zone engines, the Asia model and the trend model
  (PS / M5 / M15 / H1). A weekend gap sits at the chunk boundary and is not rejected.
- **Outcome buckets survive the periodic rebuild** — `LoadInitial()` inside
  `SyncNew()` used to zero `stN/stOK/stMFE/stMAE/stTTR/rgN/rgOK/ssN/ssOK` every
  ~8000 bars, so the `HIST` row and the `InpHistBlend` term of `ZoneProb` dropped to
  "no sample" for no market reason. They are saved and restored around the reload.
- **No win booked on the fill bar** — the favourable extreme of the bar that filled
  a resting limit may have printed before the touch, so only the adverse side is
  settled there and the target is evaluated from the next bar (same rule as the
  existing "both levels in one bar = loss"). IS/OOS numbers are now less optimistic.
- `#property version` is `6.02` (was `6.00`).

### Reported, not applied (needs your decision)
- **Asia sell leg pays no spread**: `risk=sl-ent` and `reward=ent-tp` carry no `sp`
  while the buy leg pays one on entry, so mirrored geometry gives RR 2.1818 for the
  sell against 1.5362 for the buy, and `InpAsMinRR=1.50` admits sells whose mirror
  buys are rejected. The two-line patch is in `docs/AUDIT_v601_DEEP.md` §4.

## 6.01 — trader review: candle patterns at zones, dashboard evidence, fundamentals gate

الشرح الكامل بالعربية في `docs/TRADER_REVIEW_AR.md`.

### Added
- **`CEngine::PatternName()`**: يتعرّف على `ENGULF` / `PIN` / `DISPLACEMENT` بنفس تعريفات
  `CTrendEntry::Trigger` — مفردات أنماط واحدة للنظام كله، على شموع مغلقة فقط.
- **`CEngine::PatternScore()`**: درجة 0..1 متدرّجة بحدود المنطقة: إغلاق خارج الحافة البعيدة
  0.70، إغلاق داخل المنطقة 0.35، الجهة الخاطئة 0.00، +0.30 للابتلاع، +0.15 للإزاحة.
  `PIN` غير مضاف كوزن لأن الفتيل مُقاس أصلًا في الحد 0.50 من `RejectionQ` (لا ازدواج).
- **`InpPatWeight`** (0.25): وزن دليل النمط داخل جودة الرفض. الإضافة **مقيّدة بسقف 1.0**
  وليست متوسطًا موزونًا (المتوسط كان يخفض درجة فتيل رفض قوي لا يطابق مفردات الأنماط).
  `InpPatWeight=0` يُعيد القياس القديم حرفيًا.
- **سطر `CANDLE`** في لوحة v6: النمط لآخر شمعة مغلقة لمست منطقة الخطة، وهل الإغلاق في الجهة
  الصحيحة، وجودة رفض تلك الشمعة مقابل متوسط عمر المنطقة. والنمط ظهر أيضًا في `PickTip`.

### Fixed
- **قياس عرض النص**: `TextGetSize` بعد `TextSetFont` أعطى عرضًا أكبر من النص المرسوم عدة
  أضعاف (اختلاف وحدة الحجم عن `OBJPROP_FONTSIZE`) فقصّت اللوحة صفوفها عند 25 حرفًا رغم وجود
  مساحة. العرض صار حسابيًا (`0.78×InpCleanFont`) والقياس الفعلي يُقبل فقط داخل نطاق معقول،
  مع `InpCleanCharW` كمعايرة يدوية.
- **هندسة اللوحة/السكة**: سقف لعرض عمود السكة (`≤220px`) وأرضية لميزانية الصف تتناسب مع عرض
  الشارت (بدل 240px الثابتة) فلا تنكمش اللوحة على شارت عريض.
- **التحليل الأساسي**: `InpUsdMacro=false` كان يطبع `"Macro OFF"` ثم يواصل تغذية `g_fundBias`
  من DXY والعائد. الآن تُصفَّر المجموعة وتُعلَن غير متاحة، فتُستبعد من الموزون بدل أن تدخل
  بصفر — لا مفتاح يُغيّر النتيجة وهو يعلن أنه مغلق.

- **سطر `WAIT`** (`PickNeed`): «أي شرط تأكيد تحقّق وأيّه ناقص» + سعر الإبطال، من قاعدة
  `IsConfirmed` الموجودة بلا أي عتبة جديدة. عرض فقط.
- **تسمية صادقة**: `reaction %` → `continuation %` في سطر `HIST`، و`tests/react` →
  `touches/continuation` في تلميح السكة: الرقم بعدي (حركة 1 ATR بعد اللمسة) لا احتمال.

### Verification
- اختبار C++ على الكود المستخرج حرفيًا من `hh.mq5`: ابتلاع صعودي يُغلق فوق الدعم = `ENGULF`
  بدرجة 1.00 وجودة رفض 0.686، ومرآته الهبوطية عند المقاومة = **0.686 نفسها** (تناظر تام،
  فرق < 1e-9)؛ شمعة هبوطية تحت الدعم = بلا دليل (0.00)؛ مطرقة داخل الدعم = 0.35 وترفع
  الجودة 0.869 → 0.957؛ `InpPatWeight=0` يحفظ القيمة القديمة 0.869. **كل الفحوص نجحت**.
- توازن الأقواس بعد إزالة التعليقات: 720/720 · 3724/3724 · 1784/1784 (5752 سطرًا).
- **MetaEditor F7 لم يُنفَّذ** في بيئة المراجعة.

---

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
