# Gold POI v6 — XAUUSD price-behaviour engine + **top‑2 probability zones per timeframe**

مؤشر تحليلي لـ MetaTrader 5 (ملف واحد: `hh.mq5`) للذهب، لا يفتح صفقات ولا يرسل أوامر.
يقوم ببناء خريطة مناطق (Demand/Supply + FVG) على عدة فريمات زمنية، يرتّبها، ثم **يعرض منطقتين فقط لكل فريم**
(الأعلى احتمالاً) في لوحة واحدة + سكة تسميات (rail) على يمين الشارت، بدون تراكب النصوص.

An analysis-only MQL5 indicator for XAUUSD. It detects order blocks / FVGs on several
timeframes, ranks them, and then shows **at most two zones per timeframe** on the chart
(one de-cluttered panel + a per-timeframe label rail), instead of dumping every label on
the same column.

---

## الملفات / Files

| الملف | الوصف |
|---|---|
| `hh.mq5` | المؤشر الكامل (v7.00): ست طبقات ذكاء فوق محركات v6. | يحتوي المحرّكات القديمة + طبقة العرض الجديدة. |
| `docs/TOP2_AR.md` | الشرح الكامل بالعربية: التشخيص، الخوارزميات، المعاملات، طريقة التداول، الحدود. |
| `docs/CHANGELOG_v6.md` | قائمة ما تغيّر وما أُصلح. |
| `docs/AUDIT_v6.md` | تقرير التدقيق الكامل: الأخطاء المؤكدة، السبب الجذري، الإصلاحات، الأداء، القيود، نتائج الاختبار. |
| `docs/AUDIT_v601_DEEP.md` | تدقيق معمّق v6.02: ثقب سلسلة الأشرطة، إحصاء النتائج عبر إعادة البناء، النظرة المستقبلية في نموذج آسيا، وسبريد الضلع البيعي (بانتظار قرار). |
| `docs/V7_AR.md` | v7: ما أُضيف في كل طبقة، ما تقرأه، نتائج اختبارها، وكيف تُشغّلها. |
| `docs/PLAN_v7_AR.md` | خطة الترقية v7: مصفوفة ما هو موجود/مفقود مقابل طلبك، معمارية الدمج، التعارضات، الخطة المرحلية، والقرارات التي تحتاج موافقتك. |
| `docs/TRADER_REVIEW_AR.md` | مراجعة كمتداول/محلل: قراءة الشموع والأنماط عند الدعم والمقاومة، التحليل الأساسي، اللوحة، وما بقي يحتاج قرارًا. |
| `tools/top2_sim.py` | نسخة مرجعية بلغة Python لخوارزميتَي الاختيار وتثبيت النصوص + 8000 اختبار عشوائي. |
| `tools/mock_layout.py` | يرسم `docs/layout_v6_mock.png`: مقارنة تخطيطية بين v5 و v6 بنفس هندسة الكود. |

## التركيب / Install

1. انسخ `hh.mq5` إلى `MQL5/Indicators/` (أو `MQL5/Indicators/GoldPOI/`).
2. MetaEditor → `Compile` (F7).
3. أضِف المؤشر على شارت **XAUUSD** (يُفضّل M5 أو M15 للسكالبينغ).
4. اترك `InpCleanLayer = true` (الافتراضي) للحصول على العرض الجديد.

## أهم المعاملات / Key inputs

```text
InpTf1..InpTf4         = M15, H1, H4, D1      // محرّكات الفريمات (مستقلة عن فريم الشارت)
InpPickFocusTf         = PERIOD_H1            // الفريم الذي يملك سطر الخطة PLAN
InpPickPerTf           = 2                    // عدد المناطق لكل فريم (1..3)
InpPickMode            = PICK_ONE_PER_SIDE    // طلب + عرض، أو أفضل منطقتين مهما كان الاتجاه
InpPickMinProb         = 40                   // أقل احتمال P يُعرض
InpPickRelMin          = 0.72                 // شرط القوة للمنطقة الثانية المعاكسة
InpPickMaxDistAtr      = 12                   // تجاهل المناطق الأبعد من N×ATR للفريم
InpPickMergeOv          = 0.55                // دمج المناطق التوأم
InpCleanStruct         = 2                    // خطوط BOS/CHoCH الرئيسية على الشارت (0 = بدون)
InpCleanPrevDay        = true                 // خطا PDH / PDL فقط
InpAlerts / InpPush    = true / false         // التنبيهات كما هي
```

الشرح الكامل لكل معامل + وصفات ضبط (لندن، نيويورك، آسيا) في `docs/TOP2_AR.md`.

## الاختبار / Tests

```bash
python3 tools/top2_sim.py     # 8000 حالة عشوائية + عرض ASCII للفروق
```

## تنبيه / Disclaimer

`P` هو **وزن التقاء** (0–100) وليس احتمالاً إحصائياً مُقاساً، ولا يُغني عن إدارة المخاطر.
المؤشر يحلّل فقط: لا يفتح ولا يغلق صفقات، ولا ينفّذ أوامر.
