//+------------------------------------------------------------------+
//| GoldPOI_v5_15.mq5  (build 5.15)                                   |
//| XAUUSD Market Intelligence Engine - ANALYSIS ONLY                |
//|                                                                  |
//| - No trade functions. Notifications and chart drawing only.      |
//| - Every bar, including history, goes through ONE incremental     |
//|   path (OnBar). Only CLOSED bars feed confirmed state.           |
//| - Zones have a persistent identity and lifecycle.                |
//| - A score is NOT a probability. It is an explainable ranking.    |
//|                                                                  |
//| Changes in 5.16:                                                 |
//| - Dashboard wait list now shows only the strongest H1 Demand    |
//|   and H1 Supply zones; chart map retains multi-timeframe zones.  |
//| - H1 dashboard labels expose existing touch/reaction lifecycle. |
//|                                                                  |
//| Changes in 5.14:                                                 |
//| - Corrected touch-bar reaction measurement and zone ranking.     |
//| - Normalized map distance; default display is 2 zones per side.  |
//| - Fixed catch-up alert gating and failed H1 sync handling.       |
//| - Avoided duplicate trend-zone drawing when map zones are on.    |
//|                                                                  |
//| Changes in 5.13:                                                 |
//| - Fixed: failed history reload no longer wipes a live engine.    |
//| - Fixed: Asia Sweep stop follows the latest sweep extreme.       |
//| - Fixed: Asia Sweep uses the same broker clock as sessions.      |
//| - Fixed: H1/M5 ordering when Asia model catches up after a gap.  |
//| - Fixed: alert keys survive history reloads.                     |
//| - Added: previous-day high/low zones and a control/wait guide.   |
//|                                                                  |
//| Changes in 5.12:                                                 |
//| - Corrected manual GMT offset handling with DST.                |
//| - Kept flow data-quality classification per zone.               |
//| - Corrected short-side Asia Sweep RR and pre-retest TP checks.   |
//| - Separated the Trend dashboard from the legacy dashboard.      |
//| - Preserved all 5.11 engines, inputs, buffers and features.      |
//|                                                                  |
//| Changes in 5.10:                                                 |
//| - Trend entry (H1 bias, H1/M15 zones, M5 price action), stats.   |
//| - CCanvas dashboard. Asia Sweep outcome bias fixes.              |
//|                                                                  |
//| Changes in 5.04 (on top of 5.03):                                |
//| - Phase 1 fixes:                                                 |
//|   * Closed-bar scenario separated (g_scClosed) so closed-bar     |
//|     indicator buffers & arrows never receive live-bid state.     |
//|   * Mutual timeframe deduplication across InpTf1..InpTf4.        |
//|   * CEngine::nextId preserved across reloads; tick bid<=0 guard. |
//|   * OpposingEdge() skips ZS_MITIGATED on chart TF too.           |
//|   * LiveUpdate() throttled when bid & news state unchanged.      |
//|   * Dashboard background dimensions cached; ValidInputs extended.|
//| - Phase 2 addition:                                              |
//|   * OOP CAsiaSweepModel (Asia Sweep + MSS + FVG) on M5 + H1      |
//|     closed bars, UTC sessions, spread-adjusted RR & outcome sim, |
//|     IS/OOS stats, CSV logging, chart visuals, panel & alerts.    |
//+------------------------------------------------------------------+
#property copyright "GoldPOI v5"
#property version   "7.00"
#property description "XAUUSD price-behavior engine + top-2 confluence-weighted zones per timeframe (analysis only)."
#property indicator_chart_window
#include <Canvas\Canvas.mqh>
#property indicator_buffers 16
#property indicator_plots   16
#property indicator_label1  "State (0 none,1 watch,2 buy,3 sell)"
#property indicator_type1   DRAW_NONE
#property indicator_label2  "Scenario zone top"
#property indicator_type2   DRAW_NONE
#property indicator_label3  "Scenario zone bottom"
#property indicator_type3   DRAW_NONE
#property indicator_label4  "Scenario score"
#property indicator_type4   DRAW_NONE
#property indicator_label5  "Scenario invalidation"
#property indicator_type5   DRAW_NONE
#property indicator_label6  "Nearest opposing edge"
#property indicator_type6   DRAW_NONE
#property indicator_label7  "Reward/risk context"
#property indicator_type7   DRAW_NONE
#property indicator_label8  "Regime code"
#property indicator_type8   DRAW_NONE
#property indicator_label9  "Confidence (0 low,1 med,2 high)"
#property indicator_type9   DRAW_NONE
#property indicator_label10 "Data quality (1=A..5=E)"
#property indicator_type10  DRAW_NONE
#property indicator_label11 "Best demand top"
#property indicator_type11  DRAW_NONE
#property indicator_label12 "Best demand bottom"
#property indicator_type12  DRAW_NONE
#property indicator_label13 "Best demand score"
#property indicator_type13  DRAW_NONE
#property indicator_label14 "Best supply top"
#property indicator_type14  DRAW_NONE
#property indicator_label15 "Best supply bottom"
#property indicator_type15  DRAW_NONE
#property indicator_label16 "Best supply score"
#property indicator_type16  DRAW_NONE
//+------------------------------------------------------------------+
//| Constants and enums                                              |
//+------------------------------------------------------------------+
#define GP_TYPE_OB       1
#define GP_TYPE_FVG      2
#define GP_MAX_ZONES     400
#define GP_MAX_LEVELS    24
#define GP_MAX_SWEEPS    24
#define GP_MAX_PIV       12
#define GP_MAX_EVT       60
#define GP_NG            7
#define GP_ENG           5
#define GP_ALERT_KEYS    128
#define GP_USD_LOOKBACK  129600
#define GP_USD_POLL_SEC  60
#define GP_DASH_LINES    38
#define GP_DASH_CHUNK    62
#define GP_G_STRUCT 0
#define GP_G_BEHAV  1
#define GP_G_LIQ    2
#define GP_G_FLOW   3
#define GP_G_MTF    4
#define GP_G_FUND   5
#define GP_G_EXEC   6
#define LV_EQH 1
#define LV_EQL 2
#define LV_PDH 3
#define LV_PDL 4
#define LV_PWH 5
#define LV_PWL 6
#define LV_ASH 7
#define LV_ASL 8
#define LV_BSL 9
#define LV_SSL 10
enum ENUM_GP_ZSTATE
{
   ZS_DETECTED=0, ZS_ACTIVE=1, ZS_APPROACHING=2, ZS_TOUCHED=3,
   ZS_REACTING=4, ZS_MITIGATED=5, ZS_INVALIDATED=6, ZS_EXPIRED=7
};
enum ENUM_GP_REGIME
{
   RG_UNKNOWN=0, RG_TRENDING=1, RG_RANGING=2, RG_COMPRESSION=3, RG_EXPANSION=4,
   RG_HIGHVOL=5, RG_LOWVOL=6, RG_NEWS=7, RG_TRANSITION=8
};
enum ENUM_GP_SCEN { SCN_NONE=0, SCN_WATCH=1, SCN_BUY=2, SCN_SELL=3 };
enum ENUM_GP_DQ   { DQ_A=1, DQ_B=2, DQ_C=3, DQ_D=4, DQ_E=5 };
enum ENUM_GP_FLOWMODE { FLOW_AUTO=0, FLOW_OFF=1 };
enum ENUM_GP_DSTMODE  { DST_NONE=0, DST_US=1, DST_EU=2 };
enum ENUM_AS_STATE    { AS_WAIT=0, AS_SWEPT=1, AS_MSS=2, AS_ENTRY=3 };
enum ENUM_GP_PICKMODE { PICK_TOP2_ANY=0, PICK_ONE_PER_SIDE=1 };
//+------------------------------------------------------------------+
//| Inputs                                                           |
//+------------------------------------------------------------------+
input group "=== Engines (fixed map timeframes, independent of the chart) ==="
input ENUM_TIMEFRAMES InpTf1 = PERIOD_M15;
input ENUM_TIMEFRAMES InpTf2 = PERIOD_H1;
input ENUM_TIMEFRAMES InpTf3 = PERIOD_H4;
input ENUM_TIMEFRAMES InpTf4 = PERIOD_D1;
input int    InpHistoryBars   = 2500;
input int    InpATRPeriod     = 14;
input group "=== Structure and zone detection ==="
input int    InpSwingLeft     = 3;
input int    InpSwingRight    = 3;
input int    InpMajorSwing    = 10;
input double InpMinDispAtr    = 0.80;
input double InpMinFvgAtr     = 0.20;
input double InpMinZoneAtr    = 0.10;
input double InpMaxZoneAtr    = 3.00;
input double InpZoneLifeDays  = 14.0;
input group "=== Price behavior ==="
input double InpApproachAtr   = 1.5;
input int    InpApproachBars  = 5;
input double InpImpulseVel    = 0.35;
input double InpImpulseEff    = 0.60;
input double InpReactAtr      = 1.0;
input int    InpReactWindow   = 6;
input double InpPatWeight     = 0.25;   // Weight of the closed-bar candle pattern inside the rejection quality (0 = off)
input int    InpAbsorbBars    = 6;
input double InpAbsorbVol     = 1.2;
input double InpAbsorbRange   = 0.70;
input group "=== Liquidity ==="
input double InpEqTolAtr      = 0.15;
input double InpSweepBufAtr   = 0.05;
input double InpSweepMinWick  = 0.40;
input double InpSweepMinClose = 0.55;
input int    InpConfirmBars   = 6;
input double InpConfirmDispAtr= 0.60;
input int    InpAcceptBars    = 3;
input int    InpSweepRecency  = 40;
input group "=== Order flow (data integrity: see dashboard classes) ==="
input ENUM_GP_FLOWMODE InpFlowMode = FLOW_AUTO;
input int    InpFlowHistoryBars = 120;
input int    InpFlowDivBars     = 20;
input group "=== Sessions (GMT hours) ==="
input int    InpGmtOffsetOverride = 99;
input ENUM_GP_DSTMODE InpDstMode = DST_US;
input int    InpAsiaStart   = 0;
input int    InpAsiaEnd     = 6;
input int    InpLondonStart = 7;
input int    InpLondonEnd   = 10;
input int    InpNYStart     = 13;
input int    InpNYEnd       = 16;
input int    InpProfileHours= 24;
input int    InpProfileBins = 48;
input group "=== Ranking weights (renormalised over available groups) ==="
input double InpWStruct = 0.20;
input double InpWBehav  = 0.25;
input double InpWLiq    = 0.15;
input double InpWFlow   = 0.10;
input double InpWMtf    = 0.15;
input double InpWFund   = 0.05;
input double InpWExec   = 0.10;
input group "=== Scenario (BUY / SELL / WATCH) ==="
input double InpScenMinScore  = 68.0;
input double InpWatchMinScore = 55.0;
input double InpMinTechScore  = 55.0;
input double InpScenMaxDistAtr= 6.0;
input double InpMaxDistAtr    = 1.0;
input double InpMinRR         = 1.5;
input int    InpConfirmFresh  = 8;
input bool   InpBlockNews     = true;
input bool   InpConfEngine    = false;  // v7: evidence-based WATCH/SETUP/CONFIRMED explanation layer
                                        // (analysis only: it labels and explains, it never adds a signal)
input group "=== Fundamental context ==="
input bool   InpUsdMacro      = true;
input int    InpNewsLeadMin   = 20;
input int    InpNewsLagMin    = 20;
input string InpDxySymbol     = "";
input string InpYieldSymbol   = "";
input group "=== Zone map (chart: all TF | dashboard: H1 wait zones only) ==="
input bool   InpShowZones     = true;
input bool   InpShowHtfZones  = true;
input int    InpMaxShowZones  = 2;
input double InpMapMinScore   = 55.0;
input double InpStrongScore   = 70.0;
input double InpMapRangeAtr   = 8.0;
input group "=== Structure drawing ==="
input bool   InpShowStructure = true;
input bool   InpShowInternal  = false;
input int    InpMaxStructEvents = 8;
input group "=== Signals ==="
input bool   InpShowSignals   = true;
input group "=== Display ==="
input bool   InpShowLevels    = true;
input bool   InpDashboard     = false; // Old text dashboard
input int    InpDashX         = 10;
input int    InpDashY         = 18;
input int    InpFontSize      = 8;
input double InpDashCharW     = 0.0;
input int    InpExtendBars    = 30;
input color  InpDemandClr     = clrSeaGreen;
input color  InpSupplyClr     = clrFireBrick;
input color  InpBuyClr        = clrLime;
input color  InpSellClr       = clrOrangeRed;
input color  InpWatchClr      = clrGold;
input group "=== Alerts (notification only) ==="
input bool   InpAlerts        = true;
input bool   InpPush          = false;
input double InpZoneAlertScore= 75.0;
input bool   InpPauseAlertsNews = true;
input group "=== Asia Sweep + MSS + FVG (UTC times) ==="
input bool            InpAsEnable          = true;
input int             InpAsServerGmtOffset = 99;    // Broker GMT offset (99 = same clock as Sessions)
input ENUM_GP_DSTMODE InpAsDstMode         = DST_US; // used only with a manual offset
input int             InpAsAsiaStart       = 0;     // Asia start UTC hour
input int             InpAsAsiaEnd         = 6;     // Asia end UTC hour
input int             InpAsLondonStart     = 7;     // London killzone start UTC
input int             InpAsLondonEnd       = 10;    // London killzone end UTC
input int             InpAsNyStart         = 12;    // New York killzone start UTC
input int             InpAsNyEnd           = 15;    // New York killzone end UTC
input int             InpAsHistoryBars     = 15000; // Closed M5 bars replayed for IS/OOS
input int             InpAsH1Swing         = 3;     // H1 swing left/right bars
input int             InpAsM5Swing         = 3;     // M5 swing left/right bars
input int             InpAsAtrPeriod       = 14;    // M5 ATR period
input int             InpAsCloseBackBars   = 3;     // Max M5 bars to close back inside Asia range
input int             InpAsMssBars         = 12;    // Max M5 bars after close-back for MSS+FVG
input double          InpAsDispAtr         = 0.80;  // Min displacement body (ATR)
input double          InpAsMinFvgAtr       = 0.05;  // Min FVG gap (ATR)
input double          InpAsSlBufAtr        = 0.25;  // SL buffer beyond sweep extreme (ATR)
input double          InpAsMinRR           = 2.00;  // Min RR after spread
input int             InpAsExpiryBars      = 18;    // Max M5 bars waiting for FVG retest
input int             InpAsNewsMin         = 30;    // Live USD high-impact news filter +/- min
input bool            InpAsDraw            = true;  // Draw Asia range, entry/SL/TP & signals
input bool            InpAsAlerts          = true;  // Send one alert per Asia Sweep signal
input string          InpAsCsvFile         = "GoldPOI_AsiaSweep.csv";
input datetime        InpAsOosDate         = 0;     // OOS cutoff (0 = last 30% of loaded M5 bars)
input group "=== Trend entry (H1 > M15 > M5) ==="
input bool   InpTrEnable       = true;
input int    InpTrHistoryBars  = 20000; // Closed M5 bars replayed for IS/OOS
input int    InpTrEmaFast      = 50;
input int    InpTrEmaSlow      = 200;
input int    InpTrAdxPeriod    = 14;
input double InpTrAdxMin       = 20.0;
input int    InpTrMaxTouches   = 1;     // Max previous tests of a zone
input int    InpTrWaitBars     = 12;    // M5 bars to wait for a trigger inside a zone
input int    InpTrBreakBars    = 2;     // Trigger close must break this many M5 bars
input double InpTrDispAtr      = 0.80;
input double InpTrSlBufAtr     = 0.25;
input double InpTrMinRR        = 1.5;
input double InpTrTargetR      = 2.0;   // Used when no opposing level exists
input double InpTrMinScore     = 60.0;
input bool   InpTrKillOnly     = true;  // Signals only in London / New York
input bool   InpTrAlerts       = true;
input bool   InpTrDash         = true;  // New canvas dashboard
input bool   InpTrFillZones    = true;
input int    InpTrZonesPerSide = 2;
input group "=== Previous day zones and control guide ==="
input bool   InpPdShow       = true;   // Draw previous-day high / low zones
input double InpPdZoneAtr    = 0.50;   // Zone depth, in H1 ATR
input bool   InpGuide        = true;   // Who is in control and where to wait (needs Trend entry ON)
input int    InpGuideMin     = 30;     // Net points (of 100) needed to name a side
input bool   InpGuideAlerts  = true;   // Alert once when price enters the waiting zone
input group "=== Diagnostics ==="
input int    InpPrintStatsEvery = 0;
input string InpInstanceID    = "A";
input group "=== v6 clean layer: top-2 weighted zones per timeframe (P = weight, not a hit rate) ==="
input bool   InpCleanLayer   = true;    // Clean layer ON (one panel + de-cluttered rail). false = old v5 drawing
input bool   InpPickEnable   = true;    // Rank zones per timeframe at all
input int    InpPickPerTf    = 2;       // Zones kept per timeframe (1..3)
input ENUM_GP_PICKMODE InpPickMode = PICK_ONE_PER_SIDE; // Preferred: one demand + one supply per timeframe
input double InpPickMinProb  = 40.0;    // Hide a zone below this P (0..100)
input double InpPickRelMin   = 0.72;    // 2nd side must reach this share of the 1st P
input double InpPickMaxDistAtr = 12.0;  // Ignore zones farther than N ATR of their own timeframe
input int    InpPickMaxAgeBars = 1200;  // Ignore zones born more than N bars ago
input double InpPickMergeOv  = 0.55;    // Same-side overlap ratio that merges twin zones
input double InpPickDupOv    = 0.70;    // Cross-TF duplicate suppression (same size only)
input ENUM_TIMEFRAMES InpPickFocusTf = PERIOD_H1; // Timeframe that owns the PLAN line
input group "=== v6 clean layer: chart rail and panel ==="
input bool   InpRailHeader   = true;    // Timeframe header chips above the rail
input int    InpRailColW     = 76;      // Rail column width in pixels, per timeframe
input int    InpCleanX       = 12;      // Panel distance from the left edge
input int    InpCleanY       = 20;      // Panel distance from the top edge
input int    InpCleanFont    = 8;       // Panel font size
input double InpCleanCharW   = 0.0;     // Measured char width override in px (0 = measure with the chart font)
input int    InpCleanStruct  = 2;       // Major structure lines kept on the chart (0 = none)
input bool   InpCleanPrevDay = true;    // Keep previous-day high/low lines
input group "=== v6 clean layer: historical blending (own touch history) ==="
input double InpHistBlend    = 0.30;    // Weight of the engine's own reaction rate inside P (0 = pure model)
input int    InpHistMinN     = 12;      // Minimum bucket sample before history is blended
//+------------------------------------------------------------------+
//| Types                                                            |
//+------------------------------------------------------------------+
struct SZone
{
   long     id;
   int      type;
   int      dir;
   double   top;
   double   bot;
   int      bornBar;
   int      originBar;
   datetime bornTime;
   datetime originTime;
   int      state;
   bool     dead;
   int      deadBar;
   double   strength;
   bool     choch;
   bool     structSweep;
   bool     overlap;
   int      touches;
   int      reactions;
   int      failed;
   double   mit;
   double   extreme;
   bool     inTouch;
   bool     evalActive;
   bool     touchOK;
   int      touchStart;
   int      lastReactBar;
   double   touchFav;
   double   touchAdv;
   double   touchAtr;
   double   bestReact;
   double   lastReact;
   int      reactBars;
   double   rejSum;
   int      rejCnt;
   double   lastRej;
   bool     apprKnown;
   bool     apprImp;
   bool     apprExh;
   double   apprVel;
   double   apprEff;
   int      sweepLink;
   int      linkBar;
   bool     faLink;
   bool     cProf;
   double   snapTech;
   int      snapRegime;
   int      snapSess;
   int      sweepLvCode;   // which pool the confirmed sweep liquidated
   bool     induce;        // an internal pool sits inside the zone: price is drawn here first
   double   inducePx;
   bool     stopRun;       // external liquidity swept and reclaimed
   double   momD;          // momentum change of the touch bar vs the recent mean, signed for this zone
   int      momCls;        // data class of the momentum source (DQ_*)
   bool     failCont;      // the leg INTO this zone lost momentum after touching it
   double   g[GP_NG];
   double   overall;
   double   tech;
   int      conf;
   int      dq;
   int      missing;
   int      flowClass;
};
struct SLevel
{
   int    code;
   double price;
   int    dir;
   int    fromBar;
   int    state;
   int    beyond;
   int    firstBeyond;
   int    lastEvent;
   bool   active;
   int    scope;        // 0 = external pool, 1 = internal pool
};
struct SSweep
{
   int    dir;
   int    lvCode;
   double lvPrice;
   int    sweepBar;
   int    confirmBar;
   int    state;
   double extreme;
   double candHi;
   double candLo;
   double atrAt;
};
struct SEvt
{
   int    major;
   int    kind;
   int    dir;
   int    bar;
   int    fromBar;
   double price;
};
struct SScen
{
   int      state;
   int      dir;
   long     zoneId;
   datetime originTime;
   int      touches;
   double   top;
   double   bot;
   double   score;
   double   tech;
   double   inval;
   double   opposing;
   double   rr;
   double   distAtr;
   int      conf;
   int      dq;
   bool     confirmed;
   int      zoneState;
   string   kind;
   string   pros;
   string   cons;
   string   need;
   string   note;
};
struct SMapItem
{
   int      eng;
   int      k;
   int      dir;
   int      type;
   int      state;
   int      touches;
   int      reactions;
   double   top;
   double   bot;
   double   score;
   double   key;
   double   mit;
   datetime t0;
   long     id;
   bool     strong;
};
struct SAsSetup
{
   int      state;
   int      dir;
   double   sweepExt;
   int      sweepBar;
   int      closeBackDeadline;
   bool     closedBack;
   int      closeBackBar;
   int      mssDeadline;
   int      mssBar;
   double   fvgTop;
   double   fvgBot;
   double   entry;
   double   sl;
   double   tp;
   double   rr;
   double   spreadCost;
   int      expiryBar;
};
struct SAsTrade
{
   int      id;
   int      dir;
   datetime time;
   double   entry;
   double   sl;
   double   tp;
   double   rr;
   double   spreadCost;
   int      entryBar;
   bool     isOos;
   bool     closed;
   int      outcome;     // 1=win, -1=loss, 0=open
   double   rResult;
   datetime closeTime;
};
struct SAsStats
{
   int    total;
   int    closed;
   int    wins;
   int    losses;
   double sumR;
   double winRate;
   double avgR;
   double expectancy;
};
//+------------------------------------------------------------------+
//| Global state                                                     |
//+------------------------------------------------------------------+
long     g_gmtOff=0;
bool     g_newsWindow=false;
bool     g_lastNewsWin=false;
string   g_prefix="";
bool     g_ready=false;
bool     g_needRetry=false;
datetime g_lastBarTime=0;
int      g_barsSincePrint=0;
double b_state[],b_top[],b_bot[],b_score[],b_inval[],b_opp[],b_rr[],b_regime[],b_conf[],b_dq[];
double b_dTop[],b_dBot[],b_dScore[],b_sTop[],b_sBot[],b_sScore[];
datetime g_usdPoll=0;
datetime g_usdPrint=0;
datetime g_usdNews[];
bool     g_usdOK=false;
bool     g_usdPartial=false;
int      g_usdErr=0;
int      g_usdBias=0;
bool     g_usdConflict=false;
double   g_fundBias=0.0;
bool     g_fundAvail=false;
string   g_fundTxt="USD macro: n/a";
int      g_rank[];
int      g_nRank=0;
SMapItem g_map[];
int      g_nMap=0;
SScen    g_sc;
SScen    g_scClosed;
int      g_flowCls=DQ_E;
string   g_mtfTxt="";
int      g_confState=0;        // v7 phase 4: CF_NONE / CF_WATCH / CF_SETUP / CF_CONFIRMED
int      g_confPos=0, g_confNeg=0;
string   g_confWhy="", g_confPosTxt="", g_confNegTxt="";
int      g_regBits=0;          // v7 phase 3: derived regime detail (bits)
string   g_regDetail="";       // short token for the panel
double   g_lastBid=0.0;
string   g_alertKeys[];
int      g_alertHead=0;
ulong    g_usInit=0;
ulong    g_usBar=0;
ulong    g_usRank=0;
ulong    g_usRender=0;
int      g_drawnZones=0;
int      g_drawnLevels=0;
int      g_drawnStruct=0;
string   g_dashCache[GP_DASH_LINES];
color    g_dashClr[GP_DASH_LINES];
int      g_dashShown=0;
int      g_dashBgW=0;
int      g_dashBgH=0;
double   g_charW=0.0;
//+------------------------------------------------------------------+
//| Small helpers                                                    |
//+------------------------------------------------------------------+
int IMin(const int a,const int b) { return (a<b)?a:b; }
int IMax(const int a,const int b) { return (a>b)?a:b; }
double Bound(const double x,const double lo,const double hi)
{
   return MathMax(lo,MathMin(hi,x));
}
string Px(const double p) { return DoubleToString(p,_Digits); }
string TfName(const ENUM_TIMEFRAMES t) { return StringSubstr(EnumToString(t),7); }
color Mix(const color a,const color b,const double t)
{
   int ar=(int)(a&0xFF), ag=(int)((a>>8)&0xFF), ab=(int)((a>>16)&0xFF);
   int br=(int)(b&0xFF), bg=(int)((b>>8)&0xFF), bb=(int)((b>>16)&0xFF);
   int rr=(int)MathRound(ar+(br-ar)*t);
   int gg=(int)MathRound(ag+(bg-ag)*t);
   int bl=(int)MathRound(ab+(bb-ab)*t);
   return (color)(rr|(gg<<8)|(bl<<16));
}
int NthSunday(const int year,const int month,const int n)
{
   MqlDateTime s;
   s.year=year; s.mon=month; s.day=1; s.hour=0; s.min=0; s.sec=0;
   s.day_of_week=0; s.day_of_year=0;
   MqlDateTime f;
   TimeToStruct(StructToTime(s),f);
   int firstSun=1+((7-f.day_of_week)%7);
   if(n>0) return firstSun+7*(n-1);
   MqlDateTime e;
   e.year=(month==12)?year+1:year;
   e.mon=(month==12)?1:month+1;
   e.day=1; e.hour=0; e.min=0; e.sec=0; e.day_of_week=0; e.day_of_year=0;
   MqlDateTime l;
   TimeToStruct(StructToTime(e)-86400,l);
   return l.day-l.day_of_week;
}
bool IsDSTMode(const datetime t,const ENUM_GP_DSTMODE mode)
{
   if(mode==DST_NONE) return false;
   MqlDateTime d;
   TimeToStruct(t,d);
   int sM=3,eM=(mode==DST_US)?11:10;
   int sD=(mode==DST_US)?NthSunday(d.year,3,2):NthSunday(d.year,3,-1);
   int eD=(mode==DST_US)?NthSunday(d.year,11,1):NthSunday(d.year,10,-1);
   int v=d.mon*100+d.day;
   return (v>=sM*100+sD && v<eM*100+eD);
}
bool IsDST(const datetime t) { return IsDSTMode(t,InpDstMode); }
long GmtOffAt(const datetime t) { return g_gmtOff+(IsDST(t)?3600:0); }
double HourGmt(const datetime t)
{
   long g=(long)t-GmtOffAt(t);
   long s=((g%86400)+86400)%86400;
   return (double)s/3600.0;
}
bool InSessionH(const double h,const int s,const int e)
{
   if(s==e) return false;
   if(s<e) return (h>=s && h<e);
   return (h>=s || h<e);
}
bool IsKill(const datetime t)
{
   double h=HourGmt(t);
   return InSessionH(h,InpLondonStart,InpLondonEnd) || InSessionH(h,InpNYStart,InpNYEnd);
}
// A fetched chunk is appended only as far as it is internally contiguous.
// If the terminal is still downloading, CopyRates() happily returns a partial
// range; appending it would leave a hole in the engine's own bar series and
// every "previous bar" comparison downstream (ATR, pivots, structure,
// mitigation, i-1 reads) would silently jump across it. The longest
// contiguous prefix is appended instead and the remainder is retried on the
// next tick. A weekend/session gap can only ever sit at the chunk boundary,
// so a normal Monday morning is never rejected.
// v7 phase 2: every pool the engine already tracks is either EXTERNAL (the
// swings/states that define the dealing range and time extremes: BSL, SSL,
// PDH/PDL, PWH/PWL, ASH/ASL) or INTERNAL (equal highs/lows resting between
// them). No new computation - the tag follows the level code that SetLevel()
// already stores.
bool LevelExternal(const int code)
{
   return (code==LV_BSL || code==LV_SSL || code==LV_PDH || code==LV_PDL ||
           code==LV_PWH || code==LV_PWL || code==LV_ASH || code==LV_ASL);
}
string LevelScopeName(const int scope) { return (scope==1)?"internal":"external"; }
int ContiguousCount(const MqlRates &a[],const int n,const int ps)
{
   if(n<=0) return 0;
   if(ps<=0) return n;
   for(int k=1;k<n;k++)
      if((long)a[k].time-(long)a[k-1].time!=(long)ps) return k;
   return n;
}
int SessionId(const datetime t)
{
   double h=HourGmt(t);
   if(InSessionH(h,InpAsiaStart,InpAsiaEnd))     return 1;
   if(InSessionH(h,InpLondonStart,InpLondonEnd)) return 2;
   if(InSessionH(h,InpNYStart,InpNYEnd))         return 3;
   return 0;
}
string SessionName(const int s)
{
   if(s==1) return "ASIA";
   if(s==2) return "LONDON";
   if(s==3) return "NEW YORK";
   return "OFF-KZ";
}
long DetectGmtOffset()
{
   datetime nowSrv=TimeTradeServer();
   // Manual override is the configured standard server-to-GMT offset.
   // DST is handled by GmtOffAt(t), so do not subtract it here.
   if(InpGmtOffsetOverride!=99)
      return (long)InpGmtOffsetOverride*3600;

   // Automatic mode detects the current effective offset, then stores
   // the standard offset so historical timestamps can apply DST by date.
   long d=(long)nowSrv-(long)TimeGMT();
   long cur=(long)MathRound((double)d/900.0)*900;
   if(InpDstMode!=DST_NONE && IsDST(nowSrv)) cur-=3600;
   return cur;
}
string StateName(const int s)
{
   switch(s)
   {
      case ZS_DETECTED:    return "DETECTED";
      case ZS_ACTIVE:      return "ACTIVE";
      case ZS_APPROACHING: return "APPROACHING";
      case ZS_TOUCHED:     return "TOUCHED";
      case ZS_REACTING:    return "REACTING";
      case ZS_MITIGATED:   return "MITIGATED";
      case ZS_INVALIDATED: return "INVALIDATED";
      case ZS_EXPIRED:     return "EXPIRED";
   }
   return "?";
}
string RegimeName(const int r)
{
   switch(r)
   {
      case RG_TRENDING:    return "TRENDING";
      case RG_RANGING:     return "RANGING";
      case RG_COMPRESSION: return "COMPRESSION";
      case RG_EXPANSION:   return "EXPANSION";
      case RG_HIGHVOL:     return "HIGH-VOL";
      case RG_LOWVOL:      return "LOW-VOL";
      case RG_NEWS:        return "NEWS";
      case RG_TRANSITION:  return "TRANSITION";
   }
   return "UNKNOWN";
}
string DqName(const int d)
{
   switch(d)
   {
      case DQ_A: return "A";
      case DQ_B: return "B";
      case DQ_C: return "C";
      case DQ_D: return "D";
   }
   return "E";
}
string LevelName(const int c)
{
   switch(c)
   {
      case LV_EQH: return "EQH";
      case LV_EQL: return "EQL";
      case LV_PDH: return "PDH";
      case LV_PDL: return "PDL";
      case LV_PWH: return "PWH";
      case LV_PWL: return "PWL";
      case LV_ASH: return "Asia H";
      case LV_ASL: return "Asia L";
      case LV_BSL: return "BSL";
      case LV_SSL: return "SSL";
   }
   return "LVL";
}
string LevelStateName(const int s)
{
   switch(s)
   {
      case 1: return " (swept)";
      case 2: return " (breaking)";
      case 3: return " (accepted)";
      case 4: return " (failed auction)";
   }
   return "";
}
string TypeName(const int t) { return ((t&GP_TYPE_OB)!=0)?"OB":"FVG"; }
string TrendName(const int t) { return (t>0)?"Bullish":((t<0)?"Bearish":"Neutral"); }
string EvtName(const SEvt &e)
{
   string s=(e.kind==2)?"CHoCH":"BOS";
   if(e.major==0) s=(e.kind==2)?"choch":"bos";
   return s;
}
void ZoneInit(SZone &q)
{
   q.id=0; q.type=0; q.dir=0; q.top=0.0; q.bot=0.0; q.bornBar=0; q.originBar=0;
   q.bornTime=0; q.originTime=0; q.state=ZS_DETECTED; q.dead=false; q.deadBar=-1; q.strength=0.0;
   q.choch=false; q.structSweep=false; q.overlap=false;
   q.touches=0; q.reactions=0; q.failed=0; q.mit=0.0; q.extreme=0.0;
   q.inTouch=false; q.evalActive=false; q.touchOK=false; q.touchStart=-1;
   q.lastReactBar=-1; q.touchFav=0.0; q.touchAdv=0.0; q.touchAtr=0.0;
   q.bestReact=0.0; q.lastReact=0.0; q.reactBars=0;
   q.rejSum=0.0; q.rejCnt=0; q.lastRej=0.0;
   q.apprKnown=false; q.apprImp=false; q.apprExh=false; q.apprVel=0.0; q.apprEff=0.0;
   q.sweepLink=0; q.linkBar=-1; q.faLink=false; q.cProf=false;
   q.snapTech=0.0; q.snapRegime=0; q.snapSess=0;
   q.sweepLvCode=0; q.induce=false; q.inducePx=0.0; q.stopRun=false;
   q.momD=-9.0; q.momCls=DQ_E; q.failCont=false;
   for(int k=0;k<GP_NG;k++) q.g[k]=-1.0;
   q.overall=0.0; q.tech=0.0; q.conf=0; q.dq=DQ_A; q.missing=0; q.flowClass=DQ_E;
}
// v7 phase 5: one mutually-exclusive label per zone, in the order a trader
// would read it. It only describes what the zone already is - nothing is
// recomputed and no threshold is involved.
int SetupType(const SZone &q)
{
   if(q.sweepLink==2 && q.choch) return 0;
   if(q.sweepLink==2)            return 1;
   if(q.choch)                   return 2;
   if(q.faLink)                  return 3;
   if(q.overlap)                 return 4;
   if((q.type&GP_TYPE_OB)!=0)    return 5;
   if((q.type&GP_TYPE_FVG)!=0)   return 6;
   return 7;
}
string SetupTypeName(const int t)
{
   if(t==0) return "sweep+choch";
   if(t==1) return "sweep";
   if(t==2) return "choch";
   if(t==3) return "failed-auction";
   if(t==4) return "OB+FVG";
   if(t==5) return "OB";
   if(t==6) return "FVG";
   return "other";
}
void ScenInit(SScen &s)
{
   s.state=SCN_NONE; s.dir=0; s.zoneId=0; s.originTime=0; s.touches=0; s.top=0.0; s.bot=0.0; s.score=0.0; s.tech=0.0;
   s.inval=0.0; s.opposing=0.0; s.rr=0.0; s.distAtr=0.0; s.conf=0; s.dq=DQ_E;
   s.confirmed=false; s.zoneState=ZS_ACTIVE; s.kind="";
   s.pros=""; s.cons=""; s.need=""; s.note="";
}
void AsSetupInit(SAsSetup &s,const int dir)
{
   s.state=AS_WAIT; s.dir=dir; s.sweepExt=0.0; s.sweepBar=-1;
   s.closeBackDeadline=-1; s.closedBack=false; s.closeBackBar=-1;
   s.mssDeadline=-1; s.mssBar=-1; s.fvgTop=0.0; s.fvgBot=0.0;
   s.entry=0.0; s.sl=0.0; s.tp=0.0; s.rr=0.0; s.spreadCost=0.0; s.expiryBar=-1;
}
//+------------------------------------------------------------------+
//| Engine: one instance per timeframe, fully incremental            |
//+------------------------------------------------------------------+
class CEngine
{
public:
   ENUM_TIMEFRAMES tf;
   int       ps;
   bool      on;
   bool      loaded;
   int       role;
   int       lifeBars;
   MqlRates  r[];
   double    atr[];
   int       n;
   double    trSum;
   double    fTR;
   double    sTR;
   int       trend;
   double    swHi;
   double    swLo;
   int       swHiIdx;
   int       swLoIdx;
   bool      hiBroken;
   bool      loBroken;
   bool      hiSwept;
   bool      loSwept;
   int       pivH[GP_MAX_PIV];
   int       pivL[GP_MAX_PIV];
   int       nPivH;
   int       nPivL;
   bool      rangeOK;
   double    rangeHi;
   double    rangeLo;
   int       mjTrend;
   double    mjHi;
   double    mjLo;
   int       mjHiIdx;
   int       mjLoIdx;
   bool      mjHiBroken;
   bool      mjLoBroken;
   SEvt      ev[];
   int       nev;
   SZone     z[];
   int       nz;
   long      nextId;
   SLevel    lv[];
   int       nlv;
   SSweep    sw[];
   int       nsw;
   int       curDayKey;
   double    dayHi;
   double    dayLo;
   int       lastDow;
   double    weekHi;
   double    weekLo;
   bool      asiaAct;
   double    asiaHi;
   double    asiaLo;
   double    dlt[];
   int       dcl[];
   double    cvd[];
   int       flowFrom;
   int       flowClassNow;
   double    momRaw;          // -9 = unknown; else flow acceleration of the last bar vs its window
   int       momCls;
   bool      exhBuy;          // the sell-off into a demand zone lost momentum
   bool      exhSell;         // the rally into a supply zone lost momentum
   bool      hasProf;
   double    poc;
   double    vah;
   double    val;
   int       regime;
   double    atrRatio;
   double    er30;
   int       stN[10];
   int       stOK[10];
   int       stTyN[8];        // v7 phase 5: setups by type
   int       stTyOK[8];
   int       stOiN[10];       // out-of-sample subset of stN/stOK
   int       stOiOK[10];
   datetime  oosT;            // OOS cutoff; set once per session, never moves
   double    stMFE[10];
   double    stMAE[10];
   double    stTTR[10];
   int       rgN[9];
   int       rgOK[9];
   int       ssN[4];
   int       ssOK[4];
   int       initTotal;
   ulong     usBar;
   void ResetState()
   {
      n=0; trSum=0.0; fTR=0.0; sTR=0.0;
      trend=0; swHi=0.0; swLo=0.0; swHiIdx=-1; swLoIdx=-1;
      hiBroken=true; loBroken=true; hiSwept=false; loSwept=false;
      nPivH=0; nPivL=0; rangeOK=false; rangeHi=0.0; rangeLo=0.0;
      mjTrend=0; mjHi=0.0; mjLo=0.0; mjHiIdx=-1; mjLoIdx=-1; mjHiBroken=true; mjLoBroken=true;
      nev=0; nz=0; nlv=0; nsw=0;
      if(nextId<=0) nextId=1;
      curDayKey=-1; dayHi=0.0; dayLo=0.0; lastDow=-1; weekHi=0.0; weekLo=0.0;
      asiaAct=false; asiaHi=0.0; asiaLo=0.0;
      flowFrom=2000000000; flowClassNow=DQ_E;
      momRaw=-9.0; momCls=DQ_E; exhBuy=false; exhSell=false;
      hasProf=false; poc=0.0; vah=0.0; val=0.0;
      regime=RG_UNKNOWN; atrRatio=1.0; er30=0.0;
      initTotal=0; usBar=0;
      ArrayInitialize(stN,0);   ArrayInitialize(stOK,0);
      ArrayInitialize(stTyN,0); ArrayInitialize(stTyOK,0);
      ArrayInitialize(stOiN,0); ArrayInitialize(stOiOK,0);
      ArrayInitialize(stMFE,0.0); ArrayInitialize(stMAE,0.0); ArrayInitialize(stTTR,0.0);
      ArrayInitialize(rgN,0);   ArrayInitialize(rgOK,0);
      ArrayInitialize(ssN,0);   ArrayInitialize(ssOK,0);
      ArrayResize(r,0);   ArrayResize(atr,0);
      ArrayResize(z,0);   ArrayResize(lv,0);   ArrayResize(sw,0);   ArrayResize(ev,0);
      ArrayResize(dlt,0); ArrayResize(dcl,0);  ArrayResize(cvd,0);
   }
   void Setup(const ENUM_TIMEFRAMES t,const int rl)
   {
      tf=t;
      ps=PeriodSeconds(t);
      role=rl;
      on=(ps>0);
      loaded=false;
      nextId=1;
      double lb=InpZoneLifeDays*86400.0/(double)MathMax(1,ps);
      lifeBars=(int)Bound(lb,100.0,1500.0);
      ResetState();
   }
   double ER(const int i,const int k)
   {
      if(k<=0 || i-k<0) return 0.0;
      double net=MathAbs(r[i].close-r[i-k].close);
      double path=0.0;
      for(int j=i-k+1;j<=i;j++) path+=MathAbs(r[j].close-r[j-1].close);
      return (path>0.0)?net/path:0.0;
   }
   bool IsPivotHighN(const int p,const int L,const int R)
   {
      if(p-L<0 || p+R>=n) return false;
      for(int a=1;a<=L;a++) if(r[p-a].high>=r[p].high) return false;
      for(int b=1;b<=R;b++) if(r[p+b].high> r[p].high) return false;
      return true;
   }
   bool IsPivotLowN(const int p,const int L,const int R)
   {
      if(p-L<0 || p+R>=n) return false;
      for(int a=1;a<=L;a++) if(r[p-a].low<=r[p].low) return false;
      for(int b=1;b<=R;b++) if(r[p+b].low< r[p].low) return false;
      return true;
   }
   bool IsPivotHigh(const int p) { return IsPivotHighN(p,InpSwingLeft,InpSwingRight); }
   bool IsPivotLow(const int p)  { return IsPivotLowN(p,InpSwingLeft,InpSwingRight); }
   void AddPivot(int &arr[],int &cnt,const int idx)
   {
      if(cnt<GP_MAX_PIV) { arr[cnt]=idx; cnt++; return; }
      for(int k=1;k<GP_MAX_PIV;k++) arr[k-1]=arr[k];
      arr[GP_MAX_PIV-1]=idx;
   }
   void AppendBar(const MqlRates &b)
   {
      int i=n;
      ArrayResize(r,i+1,512);
      ArrayResize(atr,i+1,512);
      ArrayResize(dlt,i+1,512);
      ArrayResize(dcl,i+1,512);
      ArrayResize(cvd,i+1,512);
      r[i]=b;
      double tr=b.high-b.low;
      if(i>0)
         tr=MathMax(tr,MathMax(MathAbs(b.high-r[i-1].close),MathAbs(b.low-r[i-1].close)));
      if(i<InpATRPeriod)
      {
         trSum+=tr;
         atr[i]=trSum/(double)(i+1);
      }
      else
         atr[i]=(atr[i-1]*(InpATRPeriod-1)+tr)/(double)InpATRPeriod;
      if(i==0) { fTR=tr; sTR=tr; }
      else     { fTR+=(tr-fTR)*2.0/6.0; sTR+=(tr-sTR)*2.0/35.0; }
      dlt[i]=0.0;
      dcl[i]=DQ_E;
      cvd[i]=(i>0)?cvd[i-1]:0.0;
      n=i+1;
   }
   void AddEvt(const int major,const int kind,const int dir,const int bar,const int fromBar,const double price)
   {
      if(nev>=GP_MAX_EVT)
      {
         for(int k=1;k<nev;k++) ev[k-1]=ev[k];
         nev--;
      }
      ArrayResize(ev,nev+1,32);
      ev[nev].major=major; ev[nev].kind=kind; ev[nev].dir=dir;
      ev[nev].bar=bar; ev[nev].fromBar=fromBar; ev[nev].price=price;
      nev++;
   }
   void SetLevel(const int code,const double price,const int dir,const int fromBar)
   {
      for(int k=0;k<nlv;k++)
      {
         if(lv[k].code!=code) continue;
         if(MathAbs(lv[k].price-price)<_Point*0.5) { lv[k].active=true; return; }
         lv[k].price=price; lv[k].dir=dir; lv[k].fromBar=fromBar;
         lv[k].scope=LevelExternal(code)?0:1;
         lv[k].state=0; lv[k].beyond=0; lv[k].firstBeyond=-1; lv[k].lastEvent=-1;
         lv[k].active=true;
         return;
      }
      if(nlv>=GP_MAX_LEVELS) return;
      ArrayResize(lv,nlv+1,16);
      lv[nlv].code=code; lv[nlv].price=price; lv[nlv].dir=dir; lv[nlv].fromBar=fromBar;
      lv[nlv].scope=LevelExternal(code)?0:1;
      lv[nlv].state=0; lv[nlv].beyond=0; lv[nlv].firstBeyond=-1; lv[nlv].lastEvent=-1;
      lv[nlv].active=true;
      nlv++;
   }
   void EqCheck(const bool highs,const int p,const int j)
   {
      double tol=InpEqTolAtr*atr[j];
      if(tol<=0.0) return;
      double pp=highs?r[p].high:r[p].low;
      int cnt=highs?nPivH:nPivL;
      for(int k=cnt-2;k>=0;k--)
      {
         int q=highs?pivH[k]:pivL[k];
         double qq=highs?r[q].high:r[q].low;
         if(MathAbs(pp-qq)<=tol)
         {
            if(highs) SetLevel(LV_EQH,MathMax(pp,qq),-1,j);
            else      SetLevel(LV_EQL,MathMin(pp,qq),+1,j);
            return;
         }
      }
   }
   bool NearSweep(const SZone &q,const SSweep &s,const double tol)
   {
      if(q.top<s.lvPrice-tol || q.bot>s.lvPrice+tol) return false;
      if(s.candLo>q.top+tol || s.candHi<q.bot-tol)   return false;
      return true;
   }
   void LinkZones(const SSweep &s,const int level)
   {
      double tol=0.3*s.atrAt;
      int ref=(level==2)?s.confirmBar:s.sweepBar;
      for(int k=0;k<nz;k++)
      {
         if(z[k].dead || z[k].dir!=s.dir || z[k].bornBar>ref) continue;
         if(!NearSweep(z[k],s,tol)) continue;
         if(level>z[k].sweepLink) { z[k].sweepLink=level; z[k].linkBar=ref; z[k].sweepLvCode=s.lvCode; }
      }
   }
   void LinkNewZone(SZone &q)
   {
      for(int k=0;k<nsw;k++)
      {
         if(sw[k].state==2 || sw[k].dir!=q.dir) continue;
         int ref=(sw[k].state==1)?sw[k].confirmBar:sw[k].sweepBar;
         if(q.bornBar>ref || ref-q.bornBar>InpSweepRecency) continue;
         if(!NearSweep(q,sw[k],0.3*sw[k].atrAt)) continue;
         int lvl=(sw[k].state==1)?2:1;
         if(lvl>q.sweepLink) { q.sweepLink=lvl; q.linkBar=ref; q.sweepLvCode=sw[k].lvCode; }
      }
   }
   void Kill(SZone &q,const int st,const int i) { q.state=st; q.dead=true; q.deadBar=i; }
   void Compact(const int i)
   {
      int m=0;
      for(int k=0;k<nz;k++)
      {
         if(z[k].dead && i-z[k].deadBar>3) continue;
         if(m!=k) z[m]=z[k];
         m++;
      }
      if(m!=nz) { nz=m; ArrayResize(z,nz,64); }
      int ml=0;
      for(int k=0;k<nlv;k++)
      {
         if(!lv[k].active) continue;
         if(ml!=k) lv[ml]=lv[k];
         ml++;
      }
      if(ml!=nlv) { nlv=ml; ArrayResize(lv,nlv,16); }
      int ms=0;
      for(int k=0;k<nsw;k++)
      {
         if(sw[k].state==2 && i-sw[k].sweepBar>InpConfirmBars+2) continue;
         if(i-sw[k].sweepBar>300) continue;
         if(ms!=k) sw[ms]=sw[k];
         ms++;
      }
      if(ms!=nsw) { nsw=ms; ArrayResize(sw,nsw,16); }
   }
   int AddZone(const int type,const int dir,const double top,const double bot,
               const int bornBar,const int originBar,const double strength,
               const bool sweep,const bool choch)
   {
      if(nz>=GP_MAX_ZONES) { Compact(bornBar); if(nz>=GP_MAX_ZONES) return -1; }
      for(int d=0;d<nz;d++)
         if(!z[d].dead && z[d].dir==dir && z[d].type==type && z[d].originBar==originBar) return -1;
      int idx=nz;
      if(ArrayResize(z,nz+1,64)<0) return -1;
      ZoneInit(z[idx]);
      z[idx].id=nextId; nextId++;
      z[idx].type=type; z[idx].dir=dir; z[idx].top=top; z[idx].bot=bot;
      z[idx].bornBar=bornBar; z[idx].originBar=originBar; z[idx].bornTime=r[bornBar].time;
      z[idx].originTime=r[originBar].time;
      z[idx].strength=strength; z[idx].structSweep=sweep; z[idx].choch=choch;
      z[idx].extreme=(dir>0)?top:bot;
      nz++;
      LinkNewZone(z[idx]);
      return idx;
   }
   void MakeOB(const int dir,const int from,const int j,const bool sweep,const bool choch)
   {
      int hi=j-1;
      if(from<0 || hi<from) return;
      int ext=from;
      for(int k=from;k<=hi;k++)
      {
         if(dir>0) { if(r[k].low<r[ext].low)   ext=k; }
         else      { if(r[k].high>r[ext].high) ext=k; }
      }
      int ob=ext;
      int lim=IMin(ext+2,hi);
      for(int k1=ext;k1<=lim;k1++)
         if(dir*(r[k1].close-r[k1].open)<0.0) { ob=k1; break; }
      double strength=0.0;
      for(int k2=ob+1;k2<=j;k2++)
         if(atr[k2-1]>0.0)
            strength=MathMax(strength,dir*(r[k2].close-r[k2].open)/atr[k2-1]);
      if(strength<InpMinDispAtr) return;
      double top=MathMax(r[ob].open,r[ob].close);
      double bot=MathMin(r[ob].open,r[ob].close);
      double h=top-bot, a=atr[j];
      if(a<=0.0 || h<InpMinZoneAtr*a || h>InpMaxZoneAtr*a) return;
      AddZone(GP_TYPE_OB,dir,top,bot,j,ob,strength,sweep,choch);
   }
   void DetectFVG(const int i)
   {
      if(i<2) return;
      double midATR=atr[i-2], gapATR=atr[i-1];
      if(midATR<=0.0 || gapATR<=0.0) return;
      double body=r[i-1].close-r[i-1].open;
      double up=r[i].low-r[i-2].high;
      double dn=r[i-2].low-r[i].high;
      if(body>0.0 && body>=InpMinDispAtr*midATR && up>0.0 && up>=InpMinFvgAtr*gapATR)
      {
         if(up<=InpMaxZoneAtr*gapATR && up>=InpMinZoneAtr*gapATR)
            AddZone(GP_TYPE_FVG,+1,r[i].low,r[i-2].high,i,i-1,up/gapATR,false,false);
      }
      if(body<0.0 && -body>=InpMinDispAtr*midATR && dn>0.0 && dn>=InpMinFvgAtr*gapATR)
      {
         if(dn<=InpMaxZoneAtr*gapATR && dn>=InpMinZoneAtr*gapATR)
            AddZone(GP_TYPE_FVG,-1,r[i-2].low,r[i].high,i,i-1,dn/gapATR,false,false);
      }
   }
   void StepStructure(const int j)
   {
      int L=InpSwingLeft, R=InpSwingRight;
      if(j>=L+R)
      {
         if(!hiBroken && r[j].close>swHi)
         {
            bool ch=(trend<0);
            hiBroken=true; trend=1;
            if(swHiIdx>=0) AddEvt(0,ch?2:1,+1,j,swHiIdx,swHi);
            if(swLoIdx>=0) MakeOB(+1,swLoIdx,j,loSwept,ch);
         }
         else if(!loBroken && r[j].close<swLo)
         {
            bool ch2=(trend>0);
            loBroken=true; trend=-1;
            if(swLoIdx>=0) AddEvt(0,ch2?2:1,-1,j,swLoIdx,swLo);
            if(swHiIdx>=0) MakeOB(-1,swHiIdx,j,hiSwept,ch2);
         }
         int p=j-R;
         if(IsPivotHigh(p))
         {
            hiSwept=(swHiIdx>=0 && !hiBroken && r[p].high>swHi && r[p].close<swHi);
            swHi=r[p].high; swHiIdx=p; hiBroken=false;
            AddPivot(pivH,nPivH,p);
            EqCheck(true,p,j);
            SetLevel(LV_BSL,swHi,-1,j);
         }
         if(IsPivotLow(p))
         {
            loSwept=(swLoIdx>=0 && !loBroken && r[p].low<swLo && r[p].close>swLo);
            swLo=r[p].low; swLoIdx=p; loBroken=false;
            AddPivot(pivL,nPivL,p);
            EqCheck(false,p,j);
            SetLevel(LV_SSL,swLo,+1,j);
         }
         rangeOK=(!hiBroken && !loBroken && swHiIdx>=0 && swLoIdx>=0 &&
                  swHi>swLo && (swHi-swLo)>=1.5*atr[j]);
         if(rangeOK) { rangeHi=swHi; rangeLo=swLo; }
      }
      int M=IMax(3,InpMajorSwing);
      if(j>=2*M)
      {
         if(!mjHiBroken && r[j].close>mjHi)
         {
            bool mc=(mjTrend<0);
            mjHiBroken=true; mjTrend=1;
            if(mjHiIdx>=0) AddEvt(1,mc?2:1,+1,j,mjHiIdx,mjHi);
         }
         else if(!mjLoBroken && r[j].close<mjLo)
         {
            bool mc2=(mjTrend>0);
            mjLoBroken=true; mjTrend=-1;
            if(mjLoIdx>=0) AddEvt(1,mc2?2:1,-1,j,mjLoIdx,mjLo);
         }
         int pm=j-M;
         if(IsPivotHighN(pm,M,M)) { mjHi=r[pm].high; mjHiIdx=pm; mjHiBroken=false; }
         if(IsPivotLowN(pm,M,M))  { mjLo=r[pm].low;  mjLoIdx=pm; mjLoBroken=false; }
      }
   }
   void StepTimeLevels(const int i)
   {
      MqlDateTime dt;
      TimeToStruct(r[i].time,dt);
      if(ps<86400)
      {
         int key=dt.year*400+dt.day_of_year;
         if(curDayKey<0)
         {
            curDayKey=key; dayHi=r[i].high; dayLo=r[i].low;
            weekHi=dayHi; weekLo=dayLo; lastDow=dt.day_of_week;
         }
         else if(key!=curDayKey)
         {
            SetLevel(LV_PDH,dayHi,-1,i);
            SetLevel(LV_PDL,dayLo,+1,i);
            if(dt.day_of_week<lastDow)
            {
               SetLevel(LV_PWH,weekHi,-1,i);
               SetLevel(LV_PWL,weekLo,+1,i);
               weekHi=r[i].high; weekLo=r[i].low;
            }
            else
            {
               weekHi=MathMax(weekHi,r[i].high);
               weekLo=MathMin(weekLo,r[i].low);
            }
            curDayKey=key; dayHi=r[i].high; dayLo=r[i].low; lastDow=dt.day_of_week;
         }
         else
         {
            dayHi=MathMax(dayHi,r[i].high); dayLo=MathMin(dayLo,r[i].low);
            weekHi=MathMax(weekHi,r[i].high); weekLo=MathMin(weekLo,r[i].low);
         }
      }
      if(ps<=3600)
      {
         double h=HourGmt(r[i].time);
         bool ina=InSessionH(h,InpAsiaStart,InpAsiaEnd);
         if(ina)
         {
            if(!asiaAct) { asiaAct=true; asiaHi=r[i].high; asiaLo=r[i].low; }
            else { asiaHi=MathMax(asiaHi,r[i].high); asiaLo=MathMin(asiaLo,r[i].low); }
         }
         else if(asiaAct)
         {
            asiaAct=false;
            SetLevel(LV_ASH,asiaHi,-1,i);
            SetLevel(LV_ASL,asiaLo,+1,i);
         }
      }
   }
   void CreateSweep(const int li,const int i)
   {
      if(nsw>=GP_MAX_SWEEPS)
      {
         for(int k=1;k<nsw;k++) sw[k-1]=sw[k];
         nsw--;
      }
      int s=nsw;
      ArrayResize(sw,nsw+1,16);
      sw[s].dir=lv[li].dir;
      sw[s].lvCode=lv[li].code;
      sw[s].lvPrice=lv[li].price;
      sw[s].sweepBar=i;
      sw[s].confirmBar=-1;
      sw[s].state=0;
      sw[s].extreme=(lv[li].dir<0)?r[i].high:r[i].low;
      sw[s].candHi=r[i].high;
      sw[s].candLo=r[i].low;
      sw[s].atrAt=atr[i-1];
      nsw++;
      LinkZones(sw[s],1);
   }
   void LinkFailedAuction(const int li,const int i)
   {
      double tol=0.3*atr[i];
      for(int k=0;k<nz;k++)
      {
         if(z[k].dead || z[k].dir!=lv[li].dir || z[k].bornBar>i) continue;
         if(z[k].top<lv[li].price-tol || z[k].bot>lv[li].price+tol) continue;
         z[k].faLink=true;
      }
   }
   void StepLevel(const int li,const int i)
   {
      if(!lv[li].active || lv[li].fromBar>=i) return;
      double a=atr[i-1];
      if(a<=0.0) return;
      double hi=r[i].high, lo=r[i].low, op=r[i].open, cl=r[i].close;
      double range=hi-lo;
      int dir=lv[li].dir;
      double p=lv[li].price;
      bool beyondClose=(dir<0)?(cl>p):(cl<p);
      double pen=(dir<0)?(hi-p):(p-lo);
      int st=lv[li].state;
      if(st==0 || st==1)
      {
         if(beyondClose) { lv[li].state=2; lv[li].beyond=1; lv[li].firstBeyond=i; }
         else if(st==0 && pen>InpSweepBufAtr*a && range>0.0)
         {
            double wick=(dir<0)?(hi-MathMax(op,cl)):(MathMin(op,cl)-lo);
            double closeQ=(dir<0)?((hi-cl)/range):((cl-lo)/range);
            // A level only counts as swept when the penetration was rejected.
            // Marking it swept on mere penetration left levels that failed the
            // wick/close test unable to ever register a valid sweep later,
            // because the st==1 branch only watches for a close beyond.
            if(wick/range>=InpSweepMinWick && closeQ>=InpSweepMinClose)
            {
               lv[li].state=1; lv[li].lastEvent=i;
               CreateSweep(li,i);
            }
         }
      }
      else if(st==2)
      {
         if(beyondClose)
         {
            lv[li].beyond++;
            if(lv[li].beyond>=InpAcceptBars) lv[li].state=3;
         }
         else { lv[li].state=4; lv[li].lastEvent=i; LinkFailedAuction(li,i); }
      }
   }
   void StepSweeps(const int i)
   {
      for(int k=0;k<nsw;k++)
      {
         if(sw[k].state!=0 || i<=sw[k].sweepBar) continue;
         if(i-sw[k].sweepBar>InpConfirmBars) { sw[k].state=2; continue; }
         int d=sw[k].dir;
         if(d*(r[i].close-sw[k].extreme)<0.0) { sw[k].state=2; continue; }
         double body=d*(r[i].close-r[i].open);
         double brk=(d>0)?sw[k].candHi:sw[k].candLo;
         if(d*(r[i].close-brk)>0.0 && body>0.0 && atr[i-1]>0.0 &&
            body>=InpConfirmDispAtr*atr[i-1])
         {
            sw[k].state=1; sw[k].confirmBar=i;
            LinkZones(sw[k],2);
         }
      }
   }
   bool Exhaust(const int i,const int dir)
   {
      if(i<12) return false;
      double e0=ER(i-3,6), e1=ER(i,3);
      double d0=r[i-3].close-r[i-9].close;
      bool toward=(dir>0)?(d0<0.0):(d0>0.0);
      if(!toward || e0<0.6 || e1>=0.5) return false;
      double b1=0.0,b0=0.0;
      for(int k=0;k<3;k++)
      {
         b1+=MathAbs(r[i-k].close-r[i-k].open);
         b0+=MathAbs(r[i-3-k].close-r[i-3-k].open);
      }
      return (b1<0.7*b0);
   }
   void CalcApproach(SZone &q,const int endIdx)
   {
      int k=InpApproachBars;
      if(endIdx-k<1) { q.apprKnown=false; return; }
      double a=atr[endIdx];
      if(a<=0.0) { q.apprKnown=false; return; }
      double net=MathAbs(r[endIdx].close-r[endIdx-k].close);
      double path=0.0;
      for(int j=endIdx-k+1;j<=endIdx;j++) path+=MathAbs(r[j].close-r[j-1].close);
      q.apprEff=(path>0.0)?net/path:0.0;
      q.apprVel=net/((double)k*a);
      bool toward=(q.dir>0)?(r[endIdx].close<r[endIdx-k].close):(r[endIdx].close>r[endIdx-k].close);
      q.apprImp=(toward && q.apprVel>=InpImpulseVel && q.apprEff>=InpImpulseEff);
      q.apprExh=Exhaust(endIdx,q.dir);
      q.apprKnown=true;
   }
   //--- price action at a zone touch -------------------------------+
   // Same vocabulary as CTrendEntry::Trigger (ENGULF / PIN / DISPLACEMENT)
   // so both engines name the same candle the same way. Closed bars only:
   // the engine feeds OnBar() from AppendBar()/SyncNew().
   string PatternName(const SZone &q,const int i)
   {
      if(i<2) return "";
      double hi=r[i].high, lo=r[i].low, op=r[i].open, cl=r[i].close;
      double range=hi-lo;
      if(range<=0.0) return "";
      int d=q.dir;
      double body=d*(cl-op);
      if(body<=0.0) return "";                        // the candle must go the zone's way
      double po=r[i-1].open, pc=r[i-1].close;
      if(d*(pc-po)<0.0 && d*(cl-po)>0.0 && d*(op-pc)<=_Point*5) return "ENGULF";
      double wick=(d>0)?(MathMin(op,cl)-lo):(hi-MathMax(op,cl));
      if(wick/range>=0.5) return "PIN";
      double a=atr[i];
      if(a>0.0 && body>=InpMinDispAtr*a) return "DISPLACEMENT";
      return "";
   }
   // 0..1 pattern evidence *for this zone*. Graded exactly like a trader reads
   // it: closing beyond the far edge of the zone is full acceptance, closing
   // back inside the zone is partial, closing on the wrong side is nothing.
   // PIN is deliberately absent here - the wick is already the 0.5-weighted
   // term of RejectionQ(), and counting it twice would double-count it.
   double PatternScore(const SZone &q,const int i)
   {
      if(i<2) return 0.0;
      double range=r[i].high-r[i].low;
      if(range<=0.0) return 0.0;
      int d=q.dir;
      double s=0.0;
      if(d>0)
      {
         if(r[i].close>q.top)      s+=0.70;           // closed beyond demand: accepted
         else if(r[i].close>q.bot) s+=0.35;           // closed back inside demand
      }
      else
      {
         if(r[i].close<q.bot)      s+=0.70;           // closed beyond supply: accepted
         else if(r[i].close<q.top) s+=0.35;           // closed back inside supply
      }
      string pat=PatternName(q,i);
      if(pat=="ENGULF")           s+=0.30;
      else if(pat=="DISPLACEMENT") s+=0.15;
      return Bound(s,0.0,1.0);
   }
   double RejectionQ(const SZone &q,const int i)
   {
      double range=r[i].high-r[i].low;
      if(range<=0.0) return 0.0;
      double wick,loc;
      if(q.dir>0) { wick=MathMin(r[i].open,r[i].close)-r[i].low; loc=(r[i].close-r[i].low)/range; }
      else        { wick=r[i].high-MathMax(r[i].open,r[i].close); loc=(r[i].high-r[i].close)/range; }
      double body=(q.dir*(r[i].close-r[i].open)>0.0)?1.0:0.0;
      double base=0.5*Bound(wick/range,0.0,1.0)+0.35*Bound((loc-0.5)*2.0,0.0,1.0)+0.15*body;
      if(InpPatWeight<=0.0) return base;               // InpPatWeight=0 restores the old measure
      // Evidence is additive, never diluting: a candle with a strong rejection
      // wick must not lose points for failing to match the pattern vocabulary.
      return Bound(base+InpPatWeight*PatternScore(q,i),0.0,1.0);
   }
   double Absorption(const int i,const int dir,const double top,const double bot)
   {
      int W=InpAbsorbBars;
      if(i<W+25) return -1.0;
      double base=0.0;
      for(int k=i-W-19;k<=i-W;k++) base+=(double)r[k].tick_volume;
      base/=20.0;
      if(base<=0.0) return -1.0;
      int nearCnt=0, hit=0;
      for(int k2=i-W+1;k2<=i;k2++)
      {
         double a=atr[k2];
         if(a<=0.0) continue;
         if(!(r[k2].low<=top+0.5*a && r[k2].high>=bot-0.5*a)) continue;
         nearCnt++;
         double range=r[k2].high-r[k2].low;
         bool smallR=(range<InpAbsorbRange*a);
         bool volHi=((double)r[k2].tick_volume>InpAbsorbVol*base);
         bool side=(dir*(r[k2].close-(r[k2].high+r[k2].low)*0.5)>=0.0);
         if(smallR && volHi && side) hit++;
      }
      return (nearCnt==0)?-1.0:(double)hit/(double)W;
   }
   int DeltaDiv(const int i,const int dir)
   {
      int W=InpFlowDivBars;
      if(i<2*W+1) return -9;
      int a=-1,b=-1;
      double ea=0.0,eb=0.0;
      for(int k=i-W+1;k<=i;k++)
      {
         double v=(dir>0)?r[k].low:r[k].high;
         if(a<0 || ((dir>0)?(v<ea):(v>ea))) { a=k; ea=v; }
      }
      for(int k2=i-2*W+1;k2<=i-W;k2++)
      {
         double v2=(dir>0)?r[k2].low:r[k2].high;
         if(b<0 || ((dir>0)?(v2<eb):(v2>eb))) { b=k2; eb=v2; }
      }
      if(a<0 || b<0 || dcl[a]>=DQ_E || dcl[b]>=DQ_E) return -9;
      if(!((dir>0)?(ea<eb):(ea>eb))) return 0;
      return ((dir>0)?(cvd[a]>cvd[b]):(cvd[a]<cvd[b]))?1:-1;
   }
   double FlowScore(const SZone &q,const int i,int &cls)
   {
      cls=DQ_E;
      if(role!=0) return -1.0;
      double sum=0.0,w=0.0;
      int c=0;
      double ab=Absorption(i,q.dir,q.top,q.bot);
      if(ab>=0.0) { sum+=1.0*Bound(ab/0.5,0.0,1.0); w+=1.0; c=IMax(c,DQ_C); }
      int dd=DeltaDiv(i,q.dir);
      if(dd!=-9)
      {
         double v=(dd>0)?1.0:((dd<0)?0.0:0.5);
         double wt=(dd==0)?0.4:1.0;
         sum+=wt*v; w+=wt;
         c=IMax(c,flowClassNow);
      }
      if(w<=0.0) return -1.0;
      cls=(c==0)?DQ_E:c;
      return sum/w;
   }
   bool HasOverlap(const SZone &q)
   {
      double h=q.top-q.bot;
      for(int k=0;k<nz;k++)
      {
         if(z[k].dead || z[k].dir!=q.dir || z[k].type==q.type) continue;
         double small=MathMin(h,z[k].top-z[k].bot);
         if(small<=0.0) continue;
         double ov=MathMin(q.top,z[k].top)-MathMax(q.bot,z[k].bot);
         if(ov>0.30*small) return true;
      }
      return false;
   }
   void IntrinsicScore(SZone &q,const int i,const bool useProfile)
   {
      double a=atr[i];
      if(a<=0.0) a=_Point;
      q.overlap=HasOverlap(q);
      double s=((q.type&GP_TYPE_OB)!=0)?0.45:0.35;
      if(q.overlap) s+=0.15;
      double sc=((q.type&GP_TYPE_OB)!=0)?2.5:1.0;
      s+=0.20*Bound(q.strength/sc,0.0,1.0);
      if(q.choch) s+=0.05;
      if(mjTrend!=0) s+=(mjTrend==q.dir)?0.05:-0.05;
      if(rangeOK)
      {
         double eq=(rangeHi+rangeLo)*0.5, mid=(q.top+q.bot)*0.5;
         if((q.dir>0 && mid<eq) || (q.dir<0 && mid>eq)) s+=0.15; else s-=0.10;
      }
      double af=1.0-0.3*Bound((double)(i-q.bornBar)/(double)MathMax(1,lifeBars),0.0,1.0);
      q.g[GP_G_STRUCT]=Bound(s*af,0.0,1.0);
      double sum=0.0,w=0.0;
      int tests=q.reactions+q.failed;
      if(tests>0)
      {
         sum+=1.0*((q.reactions+1.0)/(tests+2.0)); w+=1.0;
         if(q.reactions>=2 && q.bestReact>0.0)
         { sum+=0.5*Bound(q.lastReact/q.bestReact,0.0,1.0); w+=0.5; }
      }
      if(q.rejCnt>0) { sum+=0.8*Bound(q.rejSum/(double)q.rejCnt,0.0,1.0); w+=0.8; }
      if(q.touches>0 || q.mit>0.0) { sum+=0.6*(1.0-q.mit); w+=0.6; }
      if(q.apprKnown)
      {
         double ap=q.apprExh?0.8:(q.apprImp?0.35:0.55);
         sum+=0.5*ap; w+=0.5;
      }
      q.g[GP_G_BEHAV]=(w>0.0)?Bound(sum/w,0.0,1.0):-1.0;
      double l=0.15;
      if(q.sweepLink==2) l+=0.45; else if(q.sweepLink==1) l+=0.20;
      if(q.structSweep) l+=0.10;
      if(q.faLink) l+=0.15;
      q.induce=false; q.inducePx=0.0;
      // Exactly ONE liquidity bonus, as before: the original loop stopped at the
      // first match with `break`. The scan now continues, but only to record
      // WHICH kind of pool it is - the score contribution stays +0.15 once.
      bool liqHit=false;
      for(int k=0;k<nlv;k++)
      {
         if(!lv[k].active || lv[k].state!=0 || lv[k].dir!=q.dir) continue;
         if(lv[k].price<q.bot-0.3*a || lv[k].price>q.top+0.3*a) continue;
         if(!liqHit) { l+=0.15; liqHit=true; }
         if(lv[k].scope==1 && !q.induce) { q.induce=true; q.inducePx=lv[k].price; }
      }
      // a confirmed sweep of EXTERNAL liquidity that was then reclaimed is the
      // stop-run / liquidity-grab pattern; on an internal pool it is inducement.
      q.stopRun=(q.sweepLink==2 && q.sweepLvCode>0 && LevelExternal(q.sweepLvCode));
      q.cProf=false;
      if(useProfile && hasProf)
      {
         if(poc>=q.bot-0.5*a && poc<=q.top+0.5*a) { l+=0.12; q.cProf=true; }
         else
         {
            double edge=(q.dir>0)?val:vah;
            if(edge>=q.bot-0.5*a && edge<=q.top+0.5*a) { l+=0.08; q.cProf=true; }
         }
      }
      q.g[GP_G_LIQ]=Bound(l,0.0,1.0);
      // --- v7 phase 1: momentum change and failed continuation -------------
      // Flow is measured on the chart timeframe only (role 0); on every other
      // engine the value stays "unknown" instead of being filled with a guess.
      if(role==0 && momRaw>-1.0)
      {
         q.momD=(q.dir>0)?momRaw:-momRaw;         // positive = flow accelerating the zone's way
         q.momCls=momCls;
      }
      else { q.momD=-9.0; q.momCls=DQ_E; }
      bool ex=(q.dir>0)?exhBuy:exhSell;           // the leg INTO the zone lost momentum
      q.failCont=(ex && q.touches>0);
   }
   double IntrinsicTech(const SZone &q)
   {
      double ws=0.0,sm=0.0;
      if(q.g[GP_G_STRUCT]>=0.0) { sm+=0.20*q.g[GP_G_STRUCT]; ws+=0.20; }
      if(q.g[GP_G_BEHAV]>=0.0)  { sm+=0.25*q.g[GP_G_BEHAV];  ws+=0.25; }
      if(q.g[GP_G_LIQ]>=0.0)    { sm+=0.15*q.g[GP_G_LIQ];    ws+=0.15; }
      return (ws>0.0)?100.0*sm/ws:0.0;
   }
   void RecordOutcome(SZone &q)
   {
      int b=IMin(9,IMax(0,(int)(q.snapTech/10.0)));
      double a=(q.touchAtr>0.0)?q.touchAtr:1.0;
      stN[b]++;
      if(q.touchOK) { stOK[b]++; stTTR[b]+=(double)q.reactBars; }
      stMFE[b]+=q.touchFav/a;
      stMAE[b]+=q.touchAdv/a;
      int rg=IMin(8,IMax(0,q.snapRegime));
      rgN[rg]++;
      if(q.touchOK) rgOK[rg]++;
      int ss=IMin(3,IMax(0,q.snapSess));
      ssN[ss]++;
      if(q.touchOK) ssOK[ss]++;
      // v7 phase 5: the same outcome, split by setup type and by sample.
      // The split is by TIME of birth, never by the order of the loaded bars,
      // so a reload cannot move a setup from one sample to the other.
      int ty=SetupType(q);
      stTyN[ty]++;
      if(q.touchOK) stTyOK[ty]++;
      if(oosT>0 && q.originTime>=oosT)
      {
         stOiN[b]++;
         if(q.touchOK) stOiOK[b]++;
      }
   }
   void FinishEval(SZone &q)
   {
      if(!q.touchOK) q.failed++;
      RecordOutcome(q);
      q.evalActive=false;
   }
   void StartTouch(SZone &q,const int i,const double a)
   {
      q.touches++;
      q.evalActive=true; q.touchOK=false; q.touchStart=i; q.touchAtr=a;
      q.touchFav=0.0; q.touchAdv=0.0; q.reactBars=0;
      CalcApproach(q,i-1);
      IntrinsicScore(q,i,false);
      q.snapTech=IntrinsicTech(q);
      q.snapRegime=regime;
      q.snapSess=SessionId(r[i].time);
   }
   void StepEval(SZone &q,const int i)
   {
      // On the first touch bar, use the close as the favorable reference:
      // its high/low may have occurred before price actually touched the zone.
      double upRef=(i==q.touchStart)?r[i].close:r[i].high;
      double dnRef=(i==q.touchStart)?r[i].close:r[i].low;
      double fav=(q.dir>0)?(upRef-q.top):(q.bot-dnRef);
      double adv=(q.dir>0)?(q.top-r[i].low):(r[i].high-q.bot);
      q.touchFav=MathMax(q.touchFav,fav);
      q.touchAdv=MathMax(q.touchAdv,adv);
      double rq=(q.touchAtr>0.0)?q.touchFav/q.touchAtr:0.0;
      if(!q.touchOK && q.touchFav>=InpReactAtr*q.touchAtr)
      {
         q.touchOK=true; q.reactions++; q.lastReactBar=i; q.reactBars=i-q.touchStart;
         q.lastReact=rq; q.bestReact=MathMax(q.bestReact,rq);
      }
      else if(q.touchOK) { q.lastReact=rq; q.bestReact=MathMax(q.bestReact,rq); }
      if(i-q.touchStart>=InpReactWindow) FinishEval(q);
   }
   void UpdateZone(SZone &q,const int i)
   {
      if(q.dead || q.bornBar>=i) return;
      double a=atr[i];
      if(a<=0.0) a=_Point;
      double hi=r[i].high, lo=r[i].low, cl=r[i].close;
      int d=q.dir;
      if(q.state==ZS_DETECTED) q.state=ZS_ACTIVE;
      if(i-q.bornBar>lifeBars)
      {
         if(q.evalActive) FinishEval(q);
         Kill(q,ZS_EXPIRED,i);
         return;
      }
      if((d>0 && cl<q.bot) || (d<0 && cl>q.top))
      {
         if(q.evalActive) FinishEval(q);
         Kill(q,ZS_INVALIDATED,i);
         return;
      }
      double h=q.top-q.bot;
      if(h<=0.0) h=_Point;
      if(d>0) { q.extreme=MathMin(q.extreme,lo); q.mit=Bound((q.top-q.extreme)/h,0.0,1.0); }
      else    { q.extreme=MathMax(q.extreme,hi); q.mit=Bound((q.extreme-q.bot)/h,0.0,1.0); }
      bool hit=(lo<=q.top && hi>=q.bot);
      if(hit)
      {
         if(!q.inTouch) { q.inTouch=true; if(!q.evalActive) StartTouch(q,i,a); }
         double rq=RejectionQ(q,i);
         q.rejSum+=rq; q.rejCnt++; q.lastRej=rq;
      }
      else q.inTouch=false;
      if(q.evalActive) StepEval(q,i);
      if(q.mit>=1.0)                          q.state=ZS_MITIGATED;
      else if(q.evalActive && q.touchOK)      q.state=ZS_REACTING;
      else if(q.inTouch)                      q.state=ZS_TOUCHED;
      else
      {
         double dist=(d>0)?(cl-q.top):(q.bot-cl);
         bool toward=(d>0)?(cl<r[i-1].close):(cl>r[i-1].close);
         if(dist>0.0 && dist<=InpApproachAtr*a && toward)
         { q.state=ZS_APPROACHING; CalcApproach(q,i); }
         else q.state=ZS_ACTIVE;
      }
   }
   void ComputeFlow(const int i)
   {
      if(i<flowFrom) return;
      MqlTick ticks[];
      ulong from=(ulong)r[i].time*1000;
      ulong to=(ulong)(r[i].time+ps)*1000-1;
      int got=CopyTicksRange(_Symbol,ticks,COPY_TICKS_ALL,from,to);
      if(got<=1) return;
      bool anyFlag=false;
      double dv=0.0;
      for(int k=0;k<got;k++)
      {
         uint f=ticks[k].flags;
         double vol=(ticks[k].volume_real>0.0)?ticks[k].volume_real:(double)ticks[k].volume;
         if((f&TICK_FLAG_BUY)!=0 && vol>0.0)       { dv+=vol; anyFlag=true; }
         else if((f&TICK_FLAG_SELL)!=0 && vol>0.0) { dv-=vol; anyFlag=true; }
      }
      if(anyFlag) { dlt[i]=dv; dcl[i]=DQ_B; }
      else
      {
         double prev=0.0;
         int up=0,dn=0;
         for(int k2=0;k2<got;k2++)
         {
            double b=ticks[k2].bid;
            if(b<=0.0) continue;
            if(prev>0.0)
            {
               if(b>prev) up++;
               else if(b<prev) dn++;
            }
            prev=b;
         }
         dlt[i]=(double)(up-dn); dcl[i]=DQ_D;
      }
      cvd[i]=((i>0)?cvd[i-1]:0.0)+dlt[i];
      int worst=dcl[i];
      int lim=IMax(0,i-19);
      for(int m=i;m>=lim;m--) if(dcl[m]>worst && dcl[m]<DQ_E) worst=dcl[m];
      flowClassNow=worst;
   }
   // Momentum CHANGE, not momentum level: the signed delta of the newest bar
   // against the mean delta of the last InpFlowDivBars bars, normalised by the
   // larger of the two so it lands in [-1,+1] with no new threshold. On top of
   // it the existing Exhaust() is evaluated once per bar for both directions so
   // no zone has to recompute it.
   void UpdateMomentum(const int i)
   {
      exhBuy=false; exhSell=false;
      if(i>=13) { exhBuy=Exhaust(i,+1); exhSell=Exhaust(i,-1); }
      momRaw=-9.0; momCls=DQ_E;
      int W=InpFlowDivBars;
      if(W<2 || i<W+1) return;
      if(dcl[i]>=DQ_E) return;
      double acc=0.0;
      int ok=0;
      for(int k=i-W;k<=i-1;k++)
      {
         if(dcl[k]>=DQ_E) continue;
         acc+=dlt[k]; ok++;
      }
      if(ok<3) return;
      double base=acc/(double)ok;
      double now=dlt[i];
      double scale=MathMax(MathMax(MathAbs(base),MathAbs(now)),1e-10);
      momRaw=Bound((now-base)/scale,-1.0,1.0);
      momCls=dcl[i];
   }
   void UpdateRegime(const int i)
   {
      atrRatio=(sTR>0.0)?fTR/sTR:1.0;
      er30=ER(i,30);
      if(atrRatio>1.8)       regime=RG_HIGHVOL;
      else if(atrRatio>1.3)  regime=RG_EXPANSION;
      else if(atrRatio<0.55) regime=RG_LOWVOL;
      else if(atrRatio<0.75) regime=RG_COMPRESSION;
      else if(er30>0.35)     regime=RG_TRENDING;
      else if(er30<0.20)     regime=RG_RANGING;
      else                   regime=RG_TRANSITION;
   }
   void OnBar(const MqlRates &b)
   {
      ulong t0=GetMicrosecondCount();
      AppendBar(b);
      int i=n-1;
      if(i>=1)
      {
         StepTimeLevels(i);
         StepStructure(i);
         DetectFVG(i);
         for(int k=0;k<nlv;k++) StepLevel(k,i);
         StepSweeps(i);
         if(role==0) ComputeFlow(i);
         if(role==0) UpdateMomentum(i);
         UpdateRegime(i);
         for(int k2=0;k2<nz;k2++) UpdateZone(z[k2],i);
      }
      if((i&31)==0) Compact(i);
      usBar=GetMicrosecondCount()-t0;
   }
   void BuildProfile()
   {
      hasProf=false; poc=0.0; vah=0.0; val=0.0;
      if(n<30) return;
      int lb=(int)Bound((double)InpProfileHours*3600.0/(double)MathMax(1,ps),20.0,(double)n);
      int from=n-lb;
      int bins=IMax(10,IMin(512,InpProfileBins));
      double hi=r[from].high, lo=r[from].low;
      for(int i=from+1;i<n;i++) { hi=MathMax(hi,r[i].high); lo=MathMin(lo,r[i].low); }
      double step=(hi-lo)/(double)bins;
      if(step<=0.0) return;
      double vol[];
      if(ArrayResize(vol,bins)<0) return;
      ArrayInitialize(vol,0.0);
      for(int i2=from;i2<n;i2++)
      {
         int b0=(int)((r[i2].low-lo)/step);
         int b1=(int)((r[i2].high-lo)/step);
         b0=IMax(0,IMin(bins-1,b0));
         b1=IMax(0,IMin(bins-1,b1));
         double share=(double)r[i2].tick_volume/(double)(b1-b0+1);
         for(int b=b0;b<=b1;b++) vol[b]+=share;
      }
      int pb=0;
      double total=0.0;
      for(int b=0;b<bins;b++) { total+=vol[b]; if(vol[b]>vol[pb]) pb=b; }
      if(total<=0.0) return;
      int up=pb,dn=pb;
      double acc=vol[pb], target=total*0.70;
      while(acc<target && (up<bins-1 || dn>0))
      {
         double vu=(up<bins-1)?vol[up+1]:-1.0;
         double vd=(dn>0)?vol[dn-1]:-1.0;
         if(vu>=0.0 && vu>=vd) { up++; acc+=vu; }
         else if(vd>=0.0)      { dn--; acc+=vd; }
         else break;
      }
      poc=lo+((double)pb+0.5)*step;
      vah=lo+(double)(up+1)*step;
      val=lo+(double)dn*step;
      hasProf=true;
   }
   bool LoadInitial(const int want)
   {
      if(!on) { ResetState(); return true; }
      // fetch first: a failed reload must leave the running state untouched
      if(!SeriesInfoInteger(_Symbol,tf,SERIES_SYNCHRONIZED)) return false;
      MqlRates tmp[];
      ArraySetAsSeries(tmp,false);
      int got=CopyRates(_Symbol,tf,1,want,tmp);
      if(got<150) return false;
      ResetState();
      initTotal=got;
      if(role==0 && InpFlowMode==FLOW_AUTO) flowFrom=IMax(0,got-InpFlowHistoryBars);
      for(int k=0;k<got;k++) OnBar(tmp[k]);
      if(oosT<=0 && got>=100) oosT=r[(int)(got*0.70)].time;   // fixed for the session
      BuildProfile();
      loaded=true;
      return true;
   }
   int SyncNew()
   {
      if(!on || n==0) return 0;
      datetime forming=iTime(_Symbol,tf,0);
      if(forming<=0 || forming<=r[n-1].time) return 0;
      MqlRates tmp[];
      ArraySetAsSeries(tmp,false);
      int got=CopyRates(_Symbol,tf,r[n-1].time+1,forming-1,tmp);
      if(got<=0) return 0;
      got=ContiguousCount(tmp,got,ps);              // never append across a hole
      if(got<=0) return 0;
      for(int k=0;k<got;k++) OnBar(tmp[k]);
      if(n>InpHistoryBars*3+500)
      {
         // The periodic rebuild reconstructs the series from scratch. The
         // outcome buckets are the only state that cannot be re-derived from
         // that replay (a touch whose zone aged out of the loaded window is
         // gone), so they are carried across the reload instead of being
         // silently zeroed - otherwise the HIST row and the InpHistBlend term
         // of ZoneProb drop to "no sample" mid-session and the ranking jumps
         // for no market reason.
         int    kN[10],kOK[10],krN[9],krOK[9],ksN[4],ksOK[4];
         int    ktyN[8],ktyOK[8],koiN[10],koiOK[10];
         datetime kOos=oosT;
         double kMFE[10],kMAE[10],kTTR[10];
         ArrayCopy(kN,stN);     ArrayCopy(kOK,stOK);
         ArrayCopy(kMFE,stMFE); ArrayCopy(kMAE,stMAE); ArrayCopy(kTTR,stTTR);
         ArrayCopy(krN,rgN);    ArrayCopy(krOK,rgOK);
         ArrayCopy(ksN,ssN);    ArrayCopy(ksOK,ssOK);
         ArrayCopy(ktyN,stTyN); ArrayCopy(ktyOK,stTyOK);
         ArrayCopy(koiN,stOiN); ArrayCopy(koiOK,stOiOK);
         LoadInitial(InpHistoryBars);
         ArrayCopy(stN,kN);     ArrayCopy(stOK,kOK);
         ArrayCopy(stMFE,kMFE); ArrayCopy(stMAE,kMAE); ArrayCopy(stTTR,kTTR);
         ArrayCopy(rgN,krN);    ArrayCopy(rgOK,krOK);
         ArrayCopy(ssN,ksN);    ArrayCopy(ssOK,ksOK);
         ArrayCopy(stTyN,ktyN); ArrayCopy(stTyOK,ktyOK);
         ArrayCopy(stOiN,koiN); ArrayCopy(stOiOK,koiOK);
         oosT=kOos;                                // the split never moves
      }
      BuildProfile();
      return got;
   }
};
CEngine g_eng[GP_ENG];
//+------------------------------------------------------------------+
//| USD calendar and fundamental context (updated from OnTimer)       |
//+------------------------------------------------------------------+
bool MacroEnabled()
{
   return InpUsdMacro && MQLInfoInteger(MQL_TESTER)==0;
}
bool USDVote(const MqlCalendarEvent &ev,const MqlCalendarValue &v,int &vote)
{
   vote=0;
   if(v.actual_value==LONG_MIN || v.forecast_value==LONG_MIN) return false;
   int surprise=0;
   if(v.actual_value>v.forecast_value)      surprise=1;
   else if(v.actual_value<v.forecast_value) surprise=-1;
   string code=ev.event_code;
   if(code=="unemployment-rate") { vote=-surprise; return true; }
   if(code=="nonfarm-payrolls" || code=="consumer-price-index-mm" ||
      code=="core-consumer-price-index-mm") { vote=surprise; return true; }
   if(surprise==0) return true;
   if(v.impact_type==CALENDAR_IMPACT_POSITIVE) { vote=1; return true; }
   if(v.impact_type==CALENDAR_IMPACT_NEGATIVE) { vote=-1; return true; }
   return false;
}
void RefreshUSD(const datetime now)
{
   if(!MacroEnabled() || now<=0) return;
   if(g_usdPoll>0 && now>=g_usdPoll && now-g_usdPoll<GP_USD_POLL_SEC) return;
   g_usdPoll=now;
   g_usdOK=false; g_usdPartial=false; g_usdErr=0; g_usdPrint=0; g_usdBias=0; g_usdConflict=false;
   ArrayResize(g_usdNews,0);
   long lead=(long)IMax(InpNewsLeadMin,InpAsNewsMin)*60;
   MqlCalendarValue values[];
   ResetLastError();
   int count=CalendarValueHistory(values,(datetime)((long)now-GP_USD_LOOKBACK),
                                  (datetime)((long)now+lead+GP_USD_POLL_SEC+60),"US","USD");
   if(count<0) { g_usdErr=GetLastError(); return; }
   g_usdOK=true;
   int mask=0;
   for(int i=0;i<count;i++)
   {
      MqlCalendarEvent ev;
      if(!CalendarEventById(values[i].event_id,ev)) { g_usdPartial=true; continue; }
      datetime t=values[i].time;
      if(ev.importance!=CALENDAR_IMPORTANCE_HIGH ||
         ev.time_mode!=CALENDAR_TIMEMODE_DATETIME || t<=0) continue;
      int nn=ArraySize(g_usdNews);
      if(ArrayResize(g_usdNews,nn+1,32)>=0) g_usdNews[nn]=t; else g_usdPartial=true;
      if(t>now || (long)now-(long)t>GP_USD_LOOKBACK) continue;
      int vote=0;
      if(!USDVote(ev,values[i],vote)) continue;
      if(t>g_usdPrint) { g_usdPrint=t; mask=0; }
      if(t!=g_usdPrint) continue;
      if(vote>0) mask|=1;
      if(vote<0) mask|=2;
   }
   g_usdConflict=(mask==3);
   g_usdBias=(mask==1)?1:((mask==2)?-1:0);
}
bool USDNewsWindowMin(const datetime now,const int leadMin,const int lagMin)
{
   if(!MacroEnabled() || !g_usdOK) return false;
   long lead=(long)leadMin*60;
   long lag=(long)lagMin*60;
   for(int i=0;i<ArraySize(g_usdNews);i++)
   {
      long d=(long)g_usdNews[i]-(long)now;
      if(d>=-lag && d<=lead) return true;
   }
   return false;
}
bool USDNewsWindow(const datetime now)
{
   return USDNewsWindowMin(now,InpNewsLeadMin,InpNewsLagMin);
}
bool SymbolChangePct(const string sym,double &chg)
{
   chg=0.0;
   if(StringLen(sym)==0) return false;
   if(!SymbolSelect(sym,true)) return false;
   MqlRates rr[];
   ArraySetAsSeries(rr,false);
   if(CopyRates(sym,PERIOD_D1,0,2,rr)!=2) return false;
   if(rr[0].close<=0.0) return false;
   chg=(rr[1].close/rr[0].close-1.0)*100.0;
   return true;
}
void UpdateFundamentals(const datetime now)
{
   double wsum=0.0,bsum=0.0;
   string txt="";
   if(!InpUsdMacro)
   {
      // Macro OFF means the whole fundamental group is off. The DXY/yield
      // proxies used to keep feeding g_fundBias while the panel printed
      // "Macro OFF", i.e. a hidden input that still moved the score.
      g_fundAvail=false; g_fundBias=0.0; g_fundTxt="Macro OFF";
      return;
   }
   if(MQLInfoInteger(MQL_TESTER)!=0)
   {
      g_fundAvail=false; g_fundBias=0.0; g_fundTxt="Macro disabled in tester";
      return;
   }
   if(!g_usdOK) txt=StringFormat("Calendar N/A (%d)",g_usdErr);
   else if(g_usdPartial) txt="Calendar partial";
   else if(g_usdPrint==0) txt="Calendar: no recent high-impact release";
   else
   {
      double ageH=((double)((long)now-(long)g_usdPrint))/3600.0;
      double decay=Bound(1.0-ageH/36.0,0.0,1.0);
      double v=-(double)g_usdBias*decay;
      if(g_usdConflict) txt="Calendar: conflicting releases";
      else
      {
         bsum+=0.5*v; wsum+=0.5;
         txt=(g_usdBias>0)?"USD surprise up (gold-negative)":((g_usdBias<0)?"USD surprise down (gold-positive)":"USD surprise in line");
         txt+=StringFormat(" %.0fh ago",ageH);
      }
   }
   double c1=0.0;
   if(SymbolChangePct(InpDxySymbol,c1))
   { bsum+=0.3*(-Bound(c1/0.4,-1.0,1.0)); wsum+=0.3; txt+=StringFormat(" | DXY %+.2f%%",c1); }
   double c2=0.0;
   if(SymbolChangePct(InpYieldSymbol,c2))
   { bsum+=0.2*(-Bound(c2/2.0,-1.0,1.0)); wsum+=0.2; txt+=StringFormat(" | Yld %+.2f%%",c2); }
   g_fundAvail=(wsum>0.0);
   g_fundBias=g_fundAvail?bsum/wsum:0.0;
   g_fundTxt=txt;
}
//+------------------------------------------------------------------+
//| Context scoring groups (flow, MTF, fundamental, execution)       |
//+------------------------------------------------------------------+
double SpreadPrice()
{
   return (double)SymbolInfoInteger(_Symbol,SYMBOL_SPREAD)*_Point;
}
//+------------------------------------------------------------------+
//| Cross-timeframe presence map (single implementation)             |
//| ScoreMTF() has to answer, for every candidate zone and every     |
//| higher timeframe: "is a live zone of this timeframe covering any  |
//| part of this price band, and is it same-side or opposite-side?"   |
//| The v5 code scanned every zone of every timeframe for each        |
//| candidate: O(candidates x zones) per bar. The same question is    |
//| now answered by a fixed histogram with inclusive prefix sums,     |
//| built once per bar: O(1) per query. The answer is exact to one    |
//| bucket = span/PK_BK ~= maxATR/16 in price (2-3 points on gold at  |
//| PK_BK=512), far below the smallest detectable zone. Same-side     |
//| wins over opposite side, exactly like the scan it replaces.       |
//+------------------------------------------------------------------+
#define PK_BK 512
double g_bkUp[];      // [engine*PK_BK+b] live demand zones covering bucket b
double g_bkDn[];      // [engine*PK_BK+b] live supply zones covering bucket b
double g_bkPreUp[];   // inclusive prefix sums of g_bkUp
double g_bkPreDn[];   // inclusive prefix sums of g_bkDn
double g_bkLo=0.0;
double g_bkStep=0.0;
bool   g_bkReady=false;

int BucketOf(const double price)
{
   if(!g_bkReady || g_bkStep<=0.0) return -1;
   double f=(price-g_bkLo)/g_bkStep;
   if(f<0.0) return -1;                  // below the map
   int b=(int)MathFloor(f);
   if(b>=PK_BK) return PK_BK;            // above the map
   return b;
}
// Map a price band onto clipped bucket indices. Returns false when the band
// lies completely outside the map; a band that merely crosses an edge is
// clipped, not discarded (a 40-ATR D1 zone must still cover the whole map).
bool ClampBuckets(const double bot,const double top,int &b0,int &b1)
{
   b0=BucketOf(bot);
   b1=BucketOf(top);
   if(b1<0 || b0>PK_BK-1) return false;
   if(b0<0) b0=0;
   if(b1>PK_BK-1) b1=PK_BK-1;
   if(b1<b0) { int t=b0; b0=b1; b1=t; }
   return true;
}
bool BkHasDir(const int e,const int dir,const double bot,const double top)
{
   if(!g_bkReady) return false;
   int b0=0,b1=0;
   if(!ClampBuckets(bot,top,b0,b1)) return false;
   int o=e*PK_BK;
   double lo=0.0,hi=0.0;
   if(dir>0) { lo=(b0>0)?g_bkPreUp[o+b0-1]:0.0; hi=g_bkPreUp[o+b1]; }
   else      { lo=(b0>0)?g_bkPreDn[o+b0-1]:0.0; hi=g_bkPreDn[o+b1]; }
   return (hi-lo)>0.0;
}
// Rebuild once per bar (cheap: O(total live zones)). Filter matches the
// original ScoreMTF scan: dead and mitigated zones are ignored.
void BuildBuckets(const double px)
{
   g_bkReady=false;
   int need=GP_ENG*PK_BK;
   if(ArraySize(g_bkUp)!=need)    { ArrayResize(g_bkUp,need);    ArrayResize(g_bkDn,need); }
   if(ArraySize(g_bkPreUp)!=need) { ArrayResize(g_bkPreUp,need); ArrayResize(g_bkPreDn,need); }
   for(int i=0;i<need;i++) { g_bkUp[i]=0.0; g_bkDn[i]=0.0; g_bkPreUp[i]=0.0; g_bkPreDn[i]=0.0; }
   // The map has to cover every band a candidate can occupy, plus a margin,
   // or a far higher-timeframe zone would silently stop counting (v5 scanned
   // all zones). PK_BK=512 keeps the quantisation ~0.06 ATR, i.e. below any
   // zone that the detector can produce.
   double reach=0.0,maxA=0.0;
   for(int e=0;e<GP_ENG;e++)
   {
      if(!g_eng[e].on || g_eng[e].n<50) continue;
      double a=g_eng[e].atr[g_eng[e].n-1];
      if(a<=0.0) continue;
      if(a>maxA) maxA=a;
      double sc=InpPickMaxDistAtr*a;
      if(sc>reach) reach=sc;
   }
   if(reach<=0.0 || maxA<=0.0 || px<=0.0) return;
   double span=2.0*(reach+4.0*maxA);
   g_bkLo=px-span*0.5;
   g_bkStep=span/(double)PK_BK;
   if(g_bkStep<=0.0) return;
   g_bkReady=true;                     // BucketOf() needs this flag
   for(int e2=0;e2<GP_ENG;e2++)
   {
      if(!g_eng[e2].on || g_eng[e2].n<50) continue;
      for(int k=0;k<g_eng[e2].nz;k++)
      {
         if(g_eng[e2].z[k].dead || g_eng[e2].z[k].state==ZS_MITIGATED) continue;
         int b0=0,b1=0;
         if(!ClampBuckets(g_eng[e2].z[k].bot,g_eng[e2].z[k].top,b0,b1)) continue;
         for(int b=b0;b<=b1;b++)
         {
            if(g_eng[e2].z[k].dir>0) g_bkUp[e2*PK_BK+b]+=1.0;
            else                     g_bkDn[e2*PK_BK+b]+=1.0;
         }
      }
   }
   for(int e3=0;e3<GP_ENG;e3++)
   {
      int o=e3*PK_BK;
      double cu=0.0,cd=0.0;
      for(int b=0;b<PK_BK;b++)
      {
         cu+=g_bkUp[o+b];  cd+=g_bkDn[o+b];
         g_bkPreUp[o+b]=cu; g_bkPreDn[o+b]=cd;
      }
   }
}
double ScoreMTF(const SZone &q)
{
   double sum=0.0,w=0.0;
   for(int e=1;e<GP_ENG;e++)
   {
      if(!g_eng[e].on || g_eng[e].n<50) continue;
      if(g_eng[e].ps<=g_eng[0].ps) continue;
      double wt=1.0+0.1*(double)e;
      int tr=g_eng[e].trend;
      if(tr!=0) { sum+=wt*((tr==q.dir)?1.0:-1.0); w+=wt; }
      int mt=g_eng[e].mjTrend;
      if(mt!=0) { sum+=0.7*wt*((mt==q.dir)?1.0:-1.0); w+=0.7*wt; }
      int best=0;
      if(g_bkReady)
      {
         // histogram path: same answer as the scan below, O(1)
         bool same=BkHasDir(e,q.dir,q.bot,q.top);
         bool opp =BkHasDir(e,-q.dir,q.bot,q.top);
         best=same?1:((opp)?-1:0);
      }
      else
      {
         // fallback: original scan (used before the first BuildBuckets())
         for(int k=0;k<g_eng[e].nz;k++)
         {
            if(g_eng[e].z[k].dead || g_eng[e].z[k].state==ZS_MITIGATED) continue;
            double ov=MathMin(q.top,g_eng[e].z[k].top)-MathMax(q.bot,g_eng[e].z[k].bot);
            if(ov<=0.0) continue;
            if(g_eng[e].z[k].dir==q.dir) { best=1; break; }
            best=-1;
         }
      }
      if(best!=0) { sum+=0.8*wt*(double)best; w+=0.8*wt; }
   }
   return (w<=0.0)?-1.0:Bound(0.5+0.5*sum/w,0.0,1.0);
}
bool OpposingEdge(const SZone &q,double &price)
{
   price=0.0;
   bool found=false;
   double best=DBL_MAX;
   int i=g_eng[0].n-1;
   if(i<0) return false;
   for(int e=0;e<GP_ENG;e++)
   {
      if(!g_eng[e].on || g_eng[e].n<50) continue;
      if(e>0 && g_eng[e].ps<=g_eng[0].ps) continue;
      for(int k=0;k<g_eng[e].nz;k++)
      {
         if(g_eng[e].z[k].dead || g_eng[e].z[k].dir==q.dir) continue;
         if(g_eng[e].z[k].state==ZS_MITIGATED) continue;
         double edge=(q.dir>0)?g_eng[e].z[k].bot:g_eng[e].z[k].top;
         double dd=(q.dir>0)?(edge-q.top):(q.bot-edge);
         if(dd>0.0 && dd<best) { best=dd; price=edge; found=true; }
      }
   }
   for(int k2=0;k2<g_eng[0].nlv;k2++)
   {
      if(!g_eng[0].lv[k2].active || g_eng[0].lv[k2].state!=0) continue;
      if(g_eng[0].lv[k2].dir==q.dir) continue;
      double lp=g_eng[0].lv[k2].price;
      double dd2=(q.dir>0)?(lp-q.top):(q.bot-lp);
      if(dd2>0.0 && dd2<best) { best=dd2; price=lp; found=true; }
   }
   return found;
}
double ScoreExec(const SZone &q,const int i)
{
   double a=g_eng[0].atr[i];
   if(a<=0.0) return -1.0;
   double sum=0.0;
   int cnt=0;
   double sr=SpreadPrice()/a;
   sum+=1.0-Bound((sr-0.03)/0.20,0.0,1.0); cnt++;
   if(g_newsWindow) sum+=0.0; else sum+=IsKill(g_eng[0].r[i].time)?1.0:0.55;
   cnt++;
   double rg=0.6;
   int regime=g_eng[0].regime;
   if(g_newsWindow) rg=0.0;
   else if(regime==RG_HIGHVOL) rg=0.4;
   else if(regime==RG_RANGING) rg=0.7;
   else if(regime==RG_TRENDING && g_eng[0].trend!=0 && g_eng[0].trend!=q.dir) rg=0.45;
   sum+=rg; cnt++;
   double dist=(q.dir>0)?(g_eng[0].r[i].close-q.top):(q.bot-g_eng[0].r[i].close);
   double dAtr=MathMax(0.0,dist)/a;
   sum+=((dAtr<=1.0)?1.0:((dAtr<=3.0)?0.75:((dAtr<=6.0)?0.5:0.25))); cnt++;
   double opp=0.0;
   if(OpposingEdge(q,opp))
   {
      double room=(q.dir>0)?(opp-q.top):(q.bot-opp);
      double risk=(q.top-q.bot)+0.2*a;
      sum+=Bound((room/risk)/3.0,0.0,1.0); cnt++;
   }
   return (cnt>0)?sum/(double)cnt:-1.0;
}
void FinalizeScore(SZone &q)
{
   double wts[GP_NG];
   wts[GP_G_STRUCT]=InpWStruct; wts[GP_G_BEHAV]=InpWBehav; wts[GP_G_LIQ]=InpWLiq;
   wts[GP_G_FLOW]=InpWFlow;     wts[GP_G_MTF]=InpWMtf;     wts[GP_G_FUND]=InpWFund;
   wts[GP_G_EXEC]=InpWExec;
   double sum=0.0,ws=0.0,st=0.0,wt=0.0;
   int pos=0,neg=0,dq=DQ_A,missing=0;
   for(int g=0;g<GP_NG;g++)
   {
      if(q.g[g]<0.0) { missing|=(1<<g); continue; }
      sum+=wts[g]*q.g[g]; ws+=wts[g];
      if(g!=GP_G_FUND && g!=GP_G_EXEC) { st+=wts[g]*q.g[g]; wt+=wts[g]; }
      if(q.g[g]>=0.60) pos++; else if(q.g[g]<=0.40) neg++;
      int c=DQ_A;
      if(g==GP_G_LIQ && q.cProf) c=DQ_C;
      if(g==GP_G_FLOW)           c=q.flowClass;
      if(g==GP_G_FUND)           c=DQ_B;
      if(c>dq) dq=c;
   }
   q.overall=(ws>0.0)?100.0*sum/ws:0.0;
   q.tech=(wt>0.0)?100.0*st/wt:0.0;
   q.dq=dq; q.missing=missing;
   int conf=0;
   bool behavior=(q.g[GP_G_BEHAV]>=0.0);
   if(q.overall>=60.0 && neg<=1 && behavior) conf=1;
   if(q.overall>=75.0 && pos>=4 && neg==0 && behavior && dq<=DQ_C) conf=2;
   q.conf=conf;
}
void ScoreZoneFull(SZone &q,const int i)
{
   g_eng[0].IntrinsicScore(q,i,true);
   int fc=DQ_E;
   double f=g_eng[0].FlowScore(q,i,fc);
   q.g[GP_G_FLOW]=f;
   q.flowClass=(f>=0.0)?fc:DQ_E;
   g_flowCls=q.flowClass;
   q.g[GP_G_MTF]=ScoreMTF(q);
   q.g[GP_G_FUND]=g_fundAvail?Bound(0.5+0.5*g_fundBias*(double)q.dir,0.0,1.0):-1.0;
   q.g[GP_G_EXEC]=ScoreExec(q,i);
   FinalizeScore(q);
}
//+------------------------------------------------------------------+
//| Asia Sweep + MSS + FVG Model (OOP, closed bars only, no repaint) |
//+------------------------------------------------------------------+
class CAsiaSweepModel
{
public:
   datetime csvTime;            // last CSV write (throttled); set to 0 by Reset()
   bool     loaded;
   MqlRates m5[];
   double   m5Atr[];
   int      nm5;
   double   m5TrSum;
   MqlRates h1[];
   int      nh1;
   int      h1Trend;
   double   h1SwHi;
   double   h1SwLo;
   int      h1HiIdx;
   int      h1LoIdx;
   bool     h1HiBrk;
   bool     h1LoBrk;
   double   m5SwHi;
   double   m5SwLo;
   int      m5HiIdx;
   int      m5LoIdx;
   int      curUtcDay;
   bool     asiaBuilt;
   double   asiaHi;
   double   asiaLo;
   datetime asiaStartTime;
   datetime asiaEndTime;
   bool     doneBuyToday;
   bool     doneSellToday;
   SAsSetup buySetup;
   SAsSetup sellSetup;
   int      dispState;
   int      dispDir;
   double   dispEntry;
   double   dispSl;
   double   dispTp;
   double   dispRr;
   string   lastRejectReason;
   SAsTrade trades[];
   int      nTrades;
   int      nextTradeId;
   datetime oosCutoff;
   SAsStats stIS;
   SAsStats stOOS;
   bool     pendingAlert;
   string   pendingAlertKey;
   string   pendingAlertMsg;

   void ResetStats(SAsStats &s)
   {
      s.total=0; s.closed=0; s.wins=0; s.losses=0;
      s.sumR=0.0; s.winRate=0.0; s.avgR=0.0; s.expectancy=0.0;
   }
   void Reset()
   {
      loaded=false; nm5=0; m5TrSum=0.0; nh1=0;
      h1Trend=0; h1SwHi=0.0; h1SwLo=0.0; h1HiIdx=-1; h1LoIdx=-1; h1HiBrk=true; h1LoBrk=true;
      m5SwHi=0.0; m5SwLo=0.0; m5HiIdx=-1; m5LoIdx=-1;
      curUtcDay=-1; asiaBuilt=false; asiaHi=0.0; asiaLo=0.0;
      asiaStartTime=0; asiaEndTime=0;
      doneBuyToday=false; doneSellToday=false;
      AsSetupInit(buySetup,+1);
      AsSetupInit(sellSetup,-1);
      dispState=AS_WAIT; dispDir=0; dispEntry=0.0; dispSl=0.0; dispTp=0.0; dispRr=0.0;
      lastRejectReason="None";
      nTrades=0; nextTradeId=1; oosCutoff=0;
      pendingAlert=false; pendingAlertKey=""; pendingAlertMsg="";
      csvTime=0;
      ResetStats(stIS); ResetStats(stOOS);
      ArrayResize(m5,0); ArrayResize(m5Atr,0); ArrayResize(h1,0); ArrayResize(trades,0);
   }
   long UtcTime(const datetime srvTime)
   {
      long off;
      if(InpAsServerGmtOffset!=99)
         off=(long)InpAsServerGmtOffset*3600+(IsDSTMode(srvTime,InpAsDstMode)?3600:0);
      else if(MQLInfoInteger(MQL_TESTER)!=0 && InpGmtOffsetOverride==99)
         off=7200+(IsDST(srvTime)?3600:0);   // tester has no GMT clock: assume GMT+2/+3
      else
         off=GmtOffAt(srvTime);
      return (long)srvTime-off;
   }
   int UtcDayKey(const datetime srvTime)
   {
      long u=UtcTime(srvTime);
      return (int)MathFloor((double)u/86400.0);
   }
   double UtcHour(const datetime srvTime)
   {
      long u=UtcTime(srvTime);
      long s=((u%86400)+86400)%86400;
      return (double)s/3600.0;
   }
   bool InKillzone(const datetime srvTime)
   {
      double h=UtcHour(srvTime);
      return InSessionH(h,InpAsLondonStart,InpAsLondonEnd) ||
             InSessionH(h,InpAsNyStart,InpAsNyEnd);
   }
   bool IsH1PivotHi(const int p)
   {
      int L=InpAsH1Swing;
      if(p-L<0 || p+L>=nh1) return false;
      for(int a=1;a<=L;a++) if(h1[p-a].high>=h1[p].high) return false;
      for(int b=1;b<=L;b++) if(h1[p+b].high> h1[p].high) return false;
      return true;
   }
   bool IsH1PivotLo(const int p)
   {
      int L=InpAsH1Swing;
      if(p-L<0 || p+L>=nh1) return false;
      for(int a=1;a<=L;a++) if(h1[p-a].low<=h1[p].low) return false;
      for(int b=1;b<=L;b++) if(h1[p+b].low< h1[p].low) return false;
      return true;
   }
   void StepH1(const int j)
   {
      int L=InpAsH1Swing;
      if(j<2*L) return;
      if(!h1HiBrk && h1[j].close>h1SwHi) { h1HiBrk=true; h1Trend=1; }
      else if(!h1LoBrk && h1[j].close<h1SwLo) { h1LoBrk=true; h1Trend=-1; }
      int p=j-L;
      if(IsH1PivotHi(p)) { h1SwHi=h1[p].high; h1HiIdx=p; h1HiBrk=false; }
      if(IsH1PivotLo(p)) { h1SwLo=h1[p].low;  h1LoIdx=p; h1LoBrk=false; }
   }
   bool IsM5PivotHi(const int p)
   {
      int L=InpAsM5Swing;
      if(p-L<0 || p+L>=nm5) return false;
      for(int a=1;a<=L;a++) if(m5[p-a].high>=m5[p].high) return false;
      for(int b=1;b<=L;b++) if(m5[p+b].high> m5[p].high) return false;
      return true;
   }
   bool IsM5PivotLo(const int p)
   {
      int L=InpAsM5Swing;
      if(p-L<0 || p+L>=nm5) return false;
      for(int a=1;a<=L;a++) if(m5[p-a].low<=m5[p].low) return false;
      for(int b=1;b<=L;b++) if(m5[p+b].low< m5[p].low) return false;
      return true;
   }
   void StepM5Swings(const int i)
   {
      int L=InpAsM5Swing;
      if(i<2*L) return;
      int p=i-L;
      if(IsM5PivotHi(p)) { m5SwHi=m5[p].high; m5HiIdx=p; }
      if(IsM5PivotLo(p)) { m5SwLo=m5[p].low;  m5LoIdx=p; }
   }
   void AppendM5Bar(const MqlRates &b)
   {
      int i=nm5;
      ArrayResize(m5,i+1,1024);
      ArrayResize(m5Atr,i+1,1024);
      m5[i]=b;
      double barTr=b.high-b.low;
      if(i>0)
         barTr=MathMax(barTr,MathMax(MathAbs(b.high-m5[i-1].close),MathAbs(b.low-m5[i-1].close)));
      if(i<InpAsAtrPeriod) { m5TrSum+=barTr; m5Atr[i]=m5TrSum/(double)(i+1); }
      else                  m5Atr[i]=(m5Atr[i-1]*(InpAsAtrPeriod-1)+barTr)/(double)InpAsAtrPeriod;
      nm5=i+1;
   }
   void UpdateTradesOnBar(const int i)
   {
      double hi=m5[i].high, lo=m5[i].low;
      for(int t=0;t<nTrades;t++)
      {
         if(trades[t].closed || i<=trades[t].entryBar) continue;
         double sp=trades[t].spreadCost;
         bool hitSL=false, hitTP=false;
         if(trades[t].dir>0)
         {
            // Long: bid hits SL, ask (bid+sp) hits TP -> bid >= TP => actually long exits on bid so SL/TP both evaluated vs bid;
            // entry already paid ask = entryBid + sp, so SL distance includes spreadCost.
            hitSL=(lo<=trades[t].sl);
            hitTP=(hi>=trades[t].tp);
         }
         else
         {
            // Short: exits on ask = bid + spreadCost -> ask >= sl <=> high + sp >= sl; ask <= tp <=> low + sp <= tp
            hitSL=(hi+sp>=trades[t].sl);
            hitTP=(lo+sp<=trades[t].tp);
         }
         if(hitSL && hitTP)
         {
            trades[t].closed=true; trades[t].outcome=-1; trades[t].rResult=-1.0;
            trades[t].closeTime=m5[i].time;
         }
         else if(hitSL)
         {
            trades[t].closed=true; trades[t].outcome=-1; trades[t].rResult=-1.0;
            trades[t].closeTime=m5[i].time;
         }
         else if(hitTP)
         {
            trades[t].closed=true; trades[t].outcome=1; trades[t].rResult=trades[t].rr;
            trades[t].closeTime=m5[i].time;
         }
      }
   }
   void StepSide(SAsSetup &st,const int i,const bool liveMode)
   {
      int d=st.dir;
      if((d>0 && doneBuyToday) || (d<0 && doneSellToday)) { AsSetupInit(st,d); return; }
      if(h1Trend!=d)
      {
         if(st.state!=AS_WAIT) { lastRejectReason="H1 bias flipped"; AsSetupInit(st,d); }
         return;
      }
      if(!asiaBuilt || asiaHi<=asiaLo) return;
      double a=m5Atr[i];
      if(a<=0.0) return;
      double hi=m5[i].high, lo=m5[i].low, op=m5[i].open, cl=m5[i].close;
      // Check invalidation for active setup
      if(st.state==AS_SWEPT)
      {
         if((d<0 && cl>st.sweepExt) || (d>0 && cl<st.sweepExt))
         {
            lastRejectReason="M5 closed beyond sweep extreme";
            AsSetupInit(st,d); return;
         }
         // a later wick can extend the sweep: the stop must sit beyond it
         st.sweepExt=(d<0)?MathMax(st.sweepExt,hi):MathMin(st.sweepExt,lo);
         if(!st.closedBack)
         {
            bool back=(d<0)?(cl<=asiaHi && cl>=asiaLo):(cl>=asiaLo && cl<=asiaHi);
            if(back) { st.closedBack=true; st.closeBackBar=i; st.mssDeadline=i+InpAsMssBars; }
            else if(i>st.closeBackDeadline)
            {
               lastRejectReason="No close back inside Asia range";
               AsSetupInit(st,d); return;
            }
            else return;
         }
         if(i>st.mssDeadline)
         {
            lastRejectReason="MSS window expired";
            AsSetupInit(st,d); return;
         }
         // Check MSS + displacement + FVG on closed bar i (requires i>=2)
         if(i>=2 && i>st.sweepBar)
         {
            double body=d*(cl-op);
            double prevA=(m5Atr[i-1]>0.0)?m5Atr[i-1]:a;
            bool mssOK=false;
            if(d<0 && m5LoIdx>=0 && cl<m5SwLo) mssOK=true;
            if(d>0 && m5HiIdx>=0 && cl>m5SwHi) mssOK=true;
            // FVG formed across [i-2, i-1, i] or [i-1] displacement
            double fTop=0.0, fBot=0.0, gap=0.0;
            bool fvgOK=false;
            if(d<0 && m5[i-2].low>hi)
            {
               fTop=m5[i-2].low; fBot=hi; gap=fTop-fBot;
               double dispBody=-(m5[i-1].close-m5[i-1].open);
               if(dispBody>=InpAsDispAtr*prevA || body>=InpAsDispAtr*a)
                  if(gap>=InpAsMinFvgAtr*a) fvgOK=true;
            }
            if(d>0 && lo>m5[i-2].high)
            {
               fTop=lo; fBot=m5[i-2].high; gap=fTop-fBot;
               double dispBody=(m5[i-1].close-m5[i-1].open);
               if(dispBody>=InpAsDispAtr*prevA || body>=InpAsDispAtr*a)
                  if(gap>=InpAsMinFvgAtr*a) fvgOK=true;
            }
            if(mssOK && fvgOK)
            {
               double sp=(m5[i].spread>0)?(double)m5[i].spread*_Point:SpreadPrice();
               double ent=(d<0)?fBot:fTop;
               double sl=(d<0)?(st.sweepExt+InpAsSlBufAtr*a):(st.sweepExt-InpAsSlBufAtr*a);
               double tp=(d<0)?asiaLo:asiaHi;
               double risk=(d<0)?(sl-ent):((ent+sp)-sl);
               double reward=(d<0)?(ent-tp):(tp-(ent+sp));
               if(risk<=0.0 || reward<=0.0)
               {
                  lastRejectReason="Invalid SL/TP geometry";
                  AsSetupInit(st,d); return;
               }
               double rr=reward/risk;
               if(rr<InpAsMinRR)
               {
                  lastRejectReason=StringFormat("RR %.2f < %.2f",rr,InpAsMinRR);
                  AsSetupInit(st,d); return;
               }
               st.state=AS_MSS; st.mssBar=i;
               st.fvgTop=fTop; st.fvgBot=fBot;
               st.entry=ent; st.sl=sl; st.tp=tp; st.rr=rr; st.spreadCost=sp;
               st.expiryBar=i+InpAsExpiryBars;
               if(liveMode && InpAsAlerts)
               {
                  pendingAlert=true;
                  pendingAlertKey=StringFormat("ASM|%d|%I64d",d,(long)m5[i].time);
                  pendingAlertMsg=StringFormat("%s ASIA SWEEP %s SETUP (not filled) | wait %s SL %s TP %s RR %.2f",
                                    _Symbol,(d>0)?"BUY":"SELL",Px(ent),Px(sl),Px(tp),rr);
               }
            }
         }
         return;
      }
      if(st.state==AS_MSS)
      {
         bool touched=(d<0)?(hi>=st.fvgBot && lo<=st.fvgTop):(lo<=st.fvgTop && hi>=st.fvgBot);
         // a resting limit fills before the bar closes: never drop a filled bar on its close
         if(!touched && ((d<0 && cl>st.sweepExt) || (d>0 && cl<st.sweepExt)))
         {
            lastRejectReason="Invalidated before retest";
            AsSetupInit(st,d); return;
         }
         double barSpread=(m5[i].spread>0)?(double)m5[i].spread*_Point:SpreadPrice();
         if((d<0 && lo+barSpread<=st.tp) || (d>0 && hi>=st.tp))
         {
            lastRejectReason="TP reached before FVG retest";
            AsSetupInit(st,d); return;
         }
         if(i>st.expiryBar)
         {
            lastRejectReason="Retest window expired";
            AsSetupInit(st,d); return;
         }
         if(touched)
         {
            if(liveMode && MQLInfoInteger(MQL_TESTER)==0 && USDNewsWindowMin(m5[i].time,InpAsNewsMin,InpAsNewsMin))
            {
               lastRejectReason="Blocked by USD high-impact news";
               AsSetupInit(st,d); return;
            }
            st.state=AS_ENTRY;
            if(d>0) doneBuyToday=true; else doneSellToday=true;
            int idx=nTrades;
            if(ArrayResize(trades,nTrades+1,64)>=0)
            {
               trades[idx].id=nextTradeId++;
               trades[idx].dir=d;
               trades[idx].time=m5[i].time;
               trades[idx].entry=st.entry;
               trades[idx].sl=st.sl;
               trades[idx].tp=st.tp;
               trades[idx].rr=st.rr;
               trades[idx].spreadCost=st.spreadCost;
               trades[idx].entryBar=i;
               trades[idx].isOos=(oosCutoff>0 && m5[i].time>=oosCutoff);
               trades[idx].closed=false; trades[idx].outcome=0; trades[idx].rResult=0.0; trades[idx].closeTime=0;
               // On the fill bar the intrabar order is unknown: the bar's
               // favourable extreme may have printed *before* the retest that
               // filled the resting limit. Booking that extreme as a win would
               // use information the model did not have, so only the adverse
               // side is settled here and the target is evaluated from the next
               // bar on. This is the same "unknown sequence = loss" convention
               // already used when both levels are inside one bar.
               bool entryHitSL=(d>0)?(lo<=st.sl):(hi+st.spreadCost>=st.sl);
               if(entryHitSL)
               {
                  trades[idx].closed=true;
                  trades[idx].outcome=-1;
                  trades[idx].rResult=-1.0;
                  trades[idx].closeTime=m5[i].time;
               }
               nTrades++;
               if(liveMode && InpAsAlerts)
               {
                  pendingAlert=true;
                  pendingAlertKey=StringFormat("AS|%d|%I64d|%d",d,(long)m5[i].time,trades[idx].id);
                  pendingAlertMsg=StringFormat("%s ASIA SWEEP %s | Entry %s SL %s TP %s RR %.2f",
                                    _Symbol,(d>0)?"BUY":"SELL",Px(st.entry),Px(st.sl),Px(st.tp),st.rr);
               }
            }
            dispState=AS_ENTRY; dispDir=d; dispEntry=st.entry; dispSl=st.sl; dispTp=st.tp; dispRr=st.rr;
            lastRejectReason="Signal triggered";
            AsSetupInit(st,d);
         }
         return;
      }
      // AS_WAIT: detect sweep inside London or NY killzone
      if(!InKillzone(m5[i].time)) return;
      bool swept=(d<0)?(hi>asiaHi):(lo<asiaLo);
      if(!swept) return;
      bool closedBeyond=(d<0)?(cl>asiaHi):(cl<asiaLo);
      st.state=AS_SWEPT;
      st.sweepExt=(d<0)?hi:lo;
      st.sweepBar=i;
      st.closeBackDeadline=i+InpAsCloseBackBars;
      st.closedBack=!closedBeyond && ((d<0)?(cl>=asiaLo):(cl<=asiaHi));
      if(st.closedBack) { st.closeBackBar=i; st.mssDeadline=i+InpAsMssBars; }
   }
   void OnM5Bar(const int i,const bool liveMode)
   {
      int dKey=UtcDayKey(m5[i].time);
      if(dKey!=curUtcDay)
      {
         curUtcDay=dKey; asiaBuilt=false; asiaHi=0.0; asiaLo=0.0;
         asiaStartTime=0; asiaEndTime=0;
         doneBuyToday=false; doneSellToday=false;
         AsSetupInit(buySetup,+1); AsSetupInit(sellSetup,-1);
         dispState=AS_WAIT; dispDir=0; dispEntry=0.0; dispSl=0.0; dispTp=0.0; dispRr=0.0;
      }
      double h=UtcHour(m5[i].time);
      if(InSessionH(h,InpAsAsiaStart,InpAsAsiaEnd))
      {
         if(asiaStartTime==0) { asiaStartTime=m5[i].time; asiaHi=m5[i].high; asiaLo=m5[i].low; }
         else { asiaHi=MathMax(asiaHi,m5[i].high); asiaLo=MathMin(asiaLo,m5[i].low); }
         asiaEndTime=m5[i].time+300;
      }
      else if(!asiaBuilt && asiaStartTime>0) asiaBuilt=true;

      StepM5Swings(i);
      UpdateTradesOnBar(i);
      StepSide(sellSetup,i,liveMode);
      StepSide(buySetup,i,liveMode);

      if(buySetup.state>=sellSetup.state && buySetup.state>AS_WAIT)
      {
         dispState=buySetup.state; dispDir=+1;
         dispEntry=buySetup.entry; dispSl=buySetup.sl; dispTp=buySetup.tp; dispRr=buySetup.rr;
      }
      else if(sellSetup.state>AS_WAIT)
      {
         dispState=sellSetup.state; dispDir=-1;
         dispEntry=sellSetup.entry; dispSl=sellSetup.sl; dispTp=sellSetup.tp; dispRr=sellSetup.rr;
      }
      else if(dispState!=AS_ENTRY)
      {
         dispState=AS_WAIT; dispDir=0; dispEntry=0.0; dispSl=0.0; dispTp=0.0; dispRr=0.0;
      }
   }
   void ComputeStats()
   {
      ResetStats(stIS); ResetStats(stOOS);
      for(int t=0;t<nTrades;t++)
      {
         if(trades[t].isOos)
         {
            stOOS.total++;
            if(trades[t].closed)
            {
               stOOS.closed++; stOOS.sumR+=trades[t].rResult;
               if(trades[t].outcome>0) stOOS.wins++; else stOOS.losses++;
            }
         }
         else
         {
            stIS.total++;
            if(trades[t].closed)
            {
               stIS.closed++; stIS.sumR+=trades[t].rResult;
               if(trades[t].outcome>0) stIS.wins++; else stIS.losses++;
            }
         }
      }
      if(stIS.closed>0)
      {
         stIS.winRate=100.0*(double)stIS.wins/(double)stIS.closed;
         stIS.avgR=stIS.sumR/(double)stIS.closed;
         stIS.expectancy=stIS.avgR;
      }
      if(stOOS.closed>0)
      {
         stOOS.winRate=100.0*(double)stOOS.wins/(double)stOOS.closed;
         stOOS.avgR=stOOS.sumR/(double)stOOS.closed;
         stOOS.expectancy=stOOS.avgR;
      }
   }
   void WriteCsv()
   {
      if(StringLen(InpAsCsvFile)==0) return;
      // the file is a report, not a signal: rewriting it every M5 bar is pure
      // disk churn. At most once per 5 minutes, and always after a full reload.
      datetime nowSrv=TimeTradeServer();
      if(csvTime>0 && nowSrv>csvTime && nowSrv-csvTime<300) return;
      csvTime=nowSrv;
      int fh=FileOpen(InpAsCsvFile,FILE_WRITE|FILE_CSV|FILE_ANSI,',');
      if(fh==INVALID_HANDLE) return;
      FileWrite(fh,"ID","Sample","Time","Dir","Entry","SL","TP","RR","Spread","Outcome","R_Result","CloseTime");
      for(int t=0;t<nTrades;t++)
      {
         string out=trades[t].closed?((trades[t].outcome>0)?"WIN":"LOSS"):"OPEN";
         FileWrite(fh,trades[t].id,trades[t].isOos?"OOS":"IS",
                   TimeToString(trades[t].time,TIME_DATE|TIME_MINUTES),
                   (trades[t].dir>0)?"BUY":"SELL",
                   Px(trades[t].entry),Px(trades[t].sl),Px(trades[t].tp),
                   DoubleToString(trades[t].rr,2),DoubleToString(trades[t].spreadCost,_Digits),
                   out,DoubleToString(trades[t].rResult,2),
                   (trades[t].closeTime>0)?TimeToString(trades[t].closeTime,TIME_DATE|TIME_MINUTES):"");
      }
      FileClose(fh);
   }
   bool LoadInitial()
   {
      Reset();
      if(!InpAsEnable) { loaded=true; return true; }
      if(!SeriesInfoInteger(_Symbol,PERIOD_M5,SERIES_SYNCHRONIZED) ||
         !SeriesInfoInteger(_Symbol,PERIOD_H1,SERIES_SYNCHRONIZED)) return false;
      MqlRates tmpH1[], tmpM5[];
      ArraySetAsSeries(tmpH1,false);
      ArraySetAsSeries(tmpM5,false);
      int wantH1=IMax(400,InpAsHistoryBars/12+100);
      int gotH1=CopyRates(_Symbol,PERIOD_H1,1,wantH1,tmpH1);
      int gotM5=CopyRates(_Symbol,PERIOD_M5,1,InpAsHistoryBars,tmpM5);
      if(gotH1<100 || gotM5<300) return false;

      if(InpAsOosDate>0) oosCutoff=InpAsOosDate;
      else               oosCutoff=tmpM5[(int)(gotM5*0.70)].time;

      ArrayResize(h1,gotH1);
      nh1=gotH1;
      for(int a=0;a<gotH1;a++) h1[a]=tmpH1[a];

      int hIdx=0;
      for(int m=0;m<gotM5;m++)
      {
         while(hIdx<nh1 && h1[hIdx].time+3600<=tmpM5[m].time)
         {
            StepH1(hIdx);
            hIdx++;
         }
         AppendM5Bar(tmpM5[m]);
         OnM5Bar(nm5-1,false);
      }
      while(hIdx<nh1) { StepH1(hIdx); hIdx++; }
      ComputeStats();
      WriteCsv();
      loaded=true;
      return true;
   }
   void AddH1Bar(const MqlRates &b)
   {
      ArrayResize(h1,nh1+1,64);
      h1[nh1]=b;
      nh1++;
      StepH1(nh1-1);
   }
   int SyncNew(const bool liveMode=true)
   {
      if(!InpAsEnable || !loaded || nm5==0) return 0;
      MqlRates addH1[],addM5[];
      ArraySetAsSeries(addH1,false);
      ArraySetAsSeries(addM5,false);
      datetime formH1=iTime(_Symbol,PERIOD_H1,0);
      int gh=0;
      if(formH1>0 && nh1>0 && formH1>h1[nh1-1].time)
         gh=CopyRates(_Symbol,PERIOD_H1,h1[nh1-1].time+1,formH1-1,addH1);
      datetime formM5=iTime(_Symbol,PERIOD_M5,0);
      if(formM5<=0 || formM5<=m5[nm5-1].time) return 0;
      int gm=CopyRates(_Symbol,PERIOD_M5,m5[nm5-1].time+1,formM5-1,addM5);
      if(gm<=0) return 0;
      gm=ContiguousCount(addM5,gm,300);            // no replay across a hole
      if(gm<=0) return 0;
      gh=ContiguousCount(addH1,gh,3600);
      int ph=0;
      for(int m=0;m<gm;m++)
      {
         // same ordering as LoadInitial: an H1 bar counts only once it has closed
         while(ph<gh && addH1[ph].time+3600<=addM5[m].time) { AddH1Bar(addH1[ph]); ph++; }
         AppendM5Bar(addM5[m]);
         OnM5Bar(nm5-1,liveMode);
      }
      while(ph<gh) { AddH1Bar(addH1[ph]); ph++; }
      ComputeStats();
      WriteCsv();
      return gm;
   }
   string StateStr() const
   {
      if(dispState==AS_SWEPT) return "SWEPT";
      if(dispState==AS_MSS)   return "MSS";
      if(dispState==AS_ENTRY) return "ENTRY";
      return "WAIT";
   }
   void PrintReport()
   {
      Print(StringFormat("AsiaSweep IS  (n=%d closed=%d): win=%.1f%% avgR=%.2f exp=%.2f",
            stIS.total,stIS.closed,stIS.winRate,stIS.avgR,stIS.expectancy));
      Print(StringFormat("AsiaSweep OOS (n=%d closed=%d): win=%.1f%% avgR=%.2f exp=%.2f",
            stOOS.total,stOOS.closed,stOOS.winRate,stOOS.avgR,stOOS.expectancy));
   }
};
CAsiaSweepModel g_as;
//+------------------------------------------------------------------+
//| Trend entry: H1 bias -> H1/M15 zone -> M5 price action           |
//| Closed bars only. History and live share one path (FeedM5).      |
//+------------------------------------------------------------------+
struct STrTrade
{
   datetime time;
   datetime closeTime;
   int      dir;
   int      entryBar;
   double   entry;
   double   sl;
   double   tp;
   double   rr;
   double   spread;
   double   score;
   string   zoneTf;
   string   pattern;
   bool     closed;
   bool     isOos;
   double   rResult;
};
struct STrStats
{
   int    n;
   int    wins;
   double sumR;
   double maxDD;
};
class CTrendEntry
{
public:
   CEngine  h1;
   CEngine  m15;
   CEngine  m5;
   bool     loaded;
   double   emaF;
   double   emaS;
   double   sTr;
   double   sPdm;
   double   sMdm;
   double   adx;
   int      adxN;
   int      dir;
   // armed pullback
   int      armDir;
   int      armBar;
   double   armTop;
   double   armBot;
   double   armExt;
   long     armId;
   int      armTf;
   int      armTouches;
   string   usedKeys[];
   STrTrade tr[];
   int      nTr;
   datetime oosCutoff;
   STrStats stIS;
   STrStats stOOS;
   string   phase;
   string   reject;
   bool     pendingAlert;
   string   alertKey;
   string   alertMsg;

   void Reset()
   {
      loaded=false; emaF=0.0; emaS=0.0; sTr=0.0; sPdm=0.0; sMdm=0.0; adx=0.0; adxN=0; dir=0;
      Disarm();
      nTr=0; oosCutoff=0; phase="LOADING"; reject="-"; pendingAlert=false; alertKey=""; alertMsg="";
      ArrayResize(usedKeys,0); ArrayResize(tr,0);
      ZeroStats(stIS); ZeroStats(stOOS);
   }
   void ZeroStats(STrStats &s) { s.n=0; s.wins=0; s.sumR=0.0; s.maxDD=0.0; }
   void Disarm() { armDir=0; armBar=-1; armTop=0.0; armBot=0.0; armExt=0.0; armId=0; armTf=0; armTouches=0; }

   void FeedH1(const MqlRates &b)
   {
      h1.OnBar(b);
      int i=h1.n-1;
      if(i==0) { emaF=b.close; emaS=b.close; return; }
      emaF+=(b.close-emaF)*2.0/((double)InpTrEmaFast+1.0);
      emaS+=(b.close-emaS)*2.0/((double)InpTrEmaSlow+1.0);
      // Wilder ADX
      double up=h1.r[i].high-h1.r[i-1].high;
      double dn=h1.r[i-1].low-h1.r[i].low;
      double pdm=(up>dn && up>0.0)?up:0.0;
      double mdm=(dn>up && dn>0.0)?dn:0.0;
      double range=MathMax(b.high-b.low,MathMax(MathAbs(b.high-h1.r[i-1].close),MathAbs(b.low-h1.r[i-1].close)));
      double k=(double)InpTrAdxPeriod;
      sTr=sTr-sTr/k+range;
      sPdm=sPdm-sPdm/k+pdm;
      sMdm=sMdm-sMdm/k+mdm;
      if(sTr>0.0 && i>=InpTrAdxPeriod)
      {
         double pdi=100.0*sPdm/sTr, mdi=100.0*sMdm/sTr;
         double dx=(pdi+mdi>0.0)?100.0*MathAbs(pdi-mdi)/(pdi+mdi):0.0;
         adxN++;
         if(adxN<=InpTrAdxPeriod) adx+=(dx-adx)/(double)adxN;
         else                     adx=(adx*(k-1.0)+dx)/k;
      }
      dir=0;
      if(h1.n>InpTrEmaSlow && adx>=InpTrAdxMin)
      {
         if(h1.trend>0 && emaF>emaS && b.close>emaS) dir=1;
         if(h1.trend<0 && emaF<emaS && b.close<emaS) dir=-1;
      }
   }
   bool Used(const string key)
   {
      for(int k=ArraySize(usedKeys)-1;k>=0;k--) if(usedKeys[k]==key) return true;
      return false;
   }
   void MarkUsed(const string key)
   {
      int n=ArraySize(usedKeys);
      ArrayResize(usedKeys,n+1,64);
      usedKeys[n]=key;
   }
   // find a fresh zone in trend direction that the current M5 bar is testing
   bool FindZone(CEngine &e,const int tfCode,const int i)
   {
      double hi=m5.r[i].high, lo=m5.r[i].low, cl=m5.r[i].close;
      for(int k=e.nz-1;k>=0;k--)
      {
         if(e.z[k].dead || e.z[k].dir!=dir || e.z[k].state==ZS_MITIGATED) continue;
         if(e.z[k].touches>InpTrMaxTouches) continue;
         bool touch=(dir>0)?(lo<=e.z[k].top && cl>=e.z[k].bot):(hi>=e.z[k].bot && cl<=e.z[k].top);
         if(!touch) continue;
         if(Used(StringFormat("%d|%I64d",tfCode,e.z[k].id))) continue;
         armDir=dir; armBar=i; armTop=e.z[k].top; armBot=e.z[k].bot;
         armExt=(dir>0)?lo:hi; armId=e.z[k].id; armTf=tfCode; armTouches=e.z[k].touches;
         return true;
      }
      return false;
   }
   // M5 price action: micro break of structure + a candle pattern
   string Trigger(const int i)
   {
      if(i<InpTrBreakBars+1) return "";
      int d=armDir;
      double op=m5.r[i].open, cl=m5.r[i].close, hi=m5.r[i].high, lo=m5.r[i].low;
      double range=hi-lo, body=d*(cl-op), a=m5.atr[i-1];
      if(range<=0.0 || a<=0.0 || body<=0.0) return "";
      for(int k=1;k<=InpTrBreakBars;k++)
      {
         double ref=(d>0)?m5.r[i-k].high:m5.r[i-k].low;
         if(d*(cl-ref)<=0.0) return "";
      }
      double po=m5.r[i-1].open, pc=m5.r[i-1].close;
      if(d*(pc-po)<0.0 && d*(cl-po)>0.0 && d*(op-pc)<=_Point*5) return "ENGULF";
      double wick=(d>0)?(MathMin(op,cl)-lo):(hi-MathMax(op,cl));
      if(wick/range>=0.5) return "PIN";
      if(body>=InpTrDispAtr*a) return "DISPLACEMENT";
      return "";
   }
   double Target(const double entry,const double risk)
   {
      double best=0.0, bd=DBL_MAX;
      for(int pass=0;pass<2;pass++)
      {
         int cnt=(pass==0)?h1.nz:m15.nz;
         for(int k=0;k<cnt;k++)
         {
            bool dead=(pass==0)?h1.z[k].dead:m15.z[k].dead;
            int zd=(pass==0)?h1.z[k].dir:m15.z[k].dir;
            int zs=(pass==0)?h1.z[k].state:m15.z[k].state;
            if(dead || zd==armDir || zs==ZS_MITIGATED) continue;
            double edge;
            if(pass==0) edge=(armDir>0)?h1.z[k].bot:h1.z[k].top;
            else        edge=(armDir>0)?m15.z[k].bot:m15.z[k].top;
            double dist=armDir*(edge-entry);
            if(dist>0.0 && dist<bd) { bd=dist; best=edge; }
         }
      }
      double sw=(armDir>0)?h1.swHi:h1.swLo;
      if(sw>0.0 && armDir*(sw-entry)>0.0 && armDir*(sw-entry)<bd) best=sw;
      if(best==0.0) best=entry+armDir*InpTrTargetR*risk;
      return best;
   }
   double Score(const int i,const string pattern)
   {
      double s=25.0;                                           // H1 structure + EMA agree
      if(h1.mjTrend==armDir) s+=10.0;
      s+=15.0*Bound((adx-InpTrAdxMin)/15.0,0.0,1.0);
      s+=(armTf==60)?20.0:12.0;
      if(armTouches<=1) s+=10.0;
      s+=(pattern=="DISPLACEMENT")?7.0:10.0;
      if(IsKill(m5.r[i].time)) s+=10.0;
      return s;
   }
   void UpdateTrades(const int i)
   {
      for(int t=0;t<nTr;t++)
      {
         if(tr[t].closed || i<=tr[t].entryBar) continue;
         double sp=tr[t].spread;
         double hi=m5.r[i].high, lo=m5.r[i].low;
         bool hitSL=(tr[t].dir>0)?(lo<=tr[t].sl):(hi+sp>=tr[t].sl);
         bool hitTP=(tr[t].dir>0)?(hi>=tr[t].tp):(lo+sp<=tr[t].tp);
         if(!hitSL && !hitTP) continue;
         tr[t].closed=true;
         tr[t].rResult=hitSL?-1.0:tr[t].rr;      // both in one bar = loss
         tr[t].closeTime=m5.r[i].time;
      }
   }
   bool HasOpen()
   {
      for(int t=nTr-1;t>=0;t--) if(!tr[t].closed) return true;
      return false;
   }
   void Step(const int i,const bool live)
   {
      UpdateTrades(i);
      if(HasOpen()) { phase="IN SIGNAL (tracking SL/TP)"; Disarm(); return; }
      if(dir==0) { phase="NO TREND - stand aside"; Disarm(); return; }
      double a=m5.atr[i];
      if(a<=0.0) return;
      double cl=m5.r[i].close;
      if(armDir!=0)
      {
         bool broke=(armDir>0)?(cl<armBot-0.5*a):(cl>armTop+0.5*a);
         if(armDir!=dir)                 { reject="H1 trend changed"; Disarm(); }
         else if(broke)                  { reject="zone broken"; MarkUsed(StringFormat("%d|%I64d",armTf,armId)); Disarm(); }
         else if(i-armBar>InpTrWaitBars) { reject="no M5 trigger in time"; MarkUsed(StringFormat("%d|%I64d",armTf,armId)); Disarm(); }
      }
      if(armDir==0 && !FindZone(h1,60,i) && !FindZone(m15,15,i))
      {
         phase="WAIT PULLBACK to H1/M15 zone";
         return;
      }
      armExt=(armDir>0)?MathMin(armExt,m5.r[i].low):MathMax(armExt,m5.r[i].high);
      phase="IN ZONE - wait M5 price action";
      string pat=Trigger(i);
      if(pat=="") return;
      string key=StringFormat("%d|%I64d",armTf,armId);
      double sp=(m5.r[i].spread>0)?(double)m5.r[i].spread*_Point:SpreadPrice();
      // prices are bid; a buy fills at ask, a sell exits at ask
      double fill=(armDir>0)?cl+sp:cl;
      double sl=armExt-armDir*InpTrSlBufAtr*a;
      if(armDir<0) sl+=sp;
      double risk=armDir*(fill-sl);
      if(risk<0.5*a) { risk=0.5*a; sl=fill-armDir*risk; }
      double tp=Target(fill,risk);
      double rr=armDir*(tp-fill)/risk;
      double score=Score(i,pat);
      if(rr<InpTrMinRR)     { reject=StringFormat("RR %.1f too low",rr); return; }
      if(score<InpTrMinScore) { reject=StringFormat("score %.0f too low",score); return; }
      if(InpTrKillOnly && !IsKill(m5.r[i].time)) { reject="outside killzone"; return; }
      if(live && g_newsWindow) { reject="USD news window"; return; }
      ArrayResize(tr,nTr+1,64);
      tr[nTr].time=m5.r[i].time; tr[nTr].closeTime=0; tr[nTr].dir=armDir; tr[nTr].entryBar=i;
      tr[nTr].entry=fill; tr[nTr].sl=sl; tr[nTr].tp=tp; tr[nTr].rr=rr; tr[nTr].spread=sp;
      tr[nTr].score=score; tr[nTr].zoneTf=(armTf==60)?"H1":"M15"; tr[nTr].pattern=pat;
      tr[nTr].closed=false; tr[nTr].rResult=0.0;
      tr[nTr].isOos=(m5.r[i].time>=oosCutoff);
      nTr++;
      MarkUsed(key);
      if(live && InpTrAlerts)
      {
         pendingAlert=true;
         alertKey=StringFormat("TR|%d|%I64d",armDir,(long)m5.r[i].time);
         alertMsg=StringFormat("%s TREND %s | %s zone + M5 %s | entry %s SL %s TP %s RR %.1f score %.0f",
                  _Symbol,(armDir>0)?"BUY":"SELL",tr[nTr-1].zoneTf,pat,Px(fill),Px(sl),Px(tp),rr,score);
      }
      phase="SIGNAL";
      reject="-";
      Disarm();
   }
   void Stats()
   {
      ZeroStats(stIS); ZeroStats(stOOS);
      double eqI=0.0,pkI=0.0,eqO=0.0,pkO=0.0;
      for(int t=0;t<nTr;t++)
      {
         if(!tr[t].closed) continue;
         double x=tr[t].rResult;
         if(tr[t].isOos)
         {
            stOOS.n++; stOOS.sumR+=x; if(x>0.0) stOOS.wins++;
            eqO+=x; pkO=MathMax(pkO,eqO); stOOS.maxDD=MathMax(stOOS.maxDD,pkO-eqO);
         }
         else
         {
            stIS.n++; stIS.sumR+=x; if(x>0.0) stIS.wins++;
            eqI+=x; pkI=MathMax(pkI,eqI); stIS.maxDD=MathMax(stIS.maxDD,pkI-eqI);
         }
      }
   }
   // feed closed bars in the order their information became available
   void Replay(const MqlRates &a5[],const int n5,const MqlRates &a15[],const int n15,
               const MqlRates &a60[],const int n60,const bool live)
   {
      int p15=0,p60=0;
      for(int k=0;k<n5;k++)
      {
         datetime closeAt=a5[k].time+300;
         while(p60<n60 && a60[p60].time+3600<=closeAt) { FeedH1(a60[p60]); p60++; }
         while(p15<n15 && a15[p15].time+900<=closeAt)  { m15.OnBar(a15[p15]); p15++; }
         m5.OnBar(a5[k]);
         // Only the newest caught-up closed bar is eligible for a live alert.
         Step(m5.n-1,live && k==n5-1);
      }
      while(p60<n60) { FeedH1(a60[p60]); p60++; }
      while(p15<n15) { m15.OnBar(a15[p15]); p15++; }
      Stats();
   }
   bool Load()
   {
      Reset();
      h1.Setup(PERIOD_H1,1); m15.Setup(PERIOD_M15,1); m5.Setup(PERIOD_M5,1);
      if(!SeriesInfoInteger(_Symbol,PERIOD_M5,SERIES_SYNCHRONIZED) ||
         !SeriesInfoInteger(_Symbol,PERIOD_M15,SERIES_SYNCHRONIZED) ||
         !SeriesInfoInteger(_Symbol,PERIOD_H1,SERIES_SYNCHRONIZED)) return false;
      MqlRates a5[],a15[],a60[];
      ArraySetAsSeries(a5,false); ArraySetAsSeries(a15,false); ArraySetAsSeries(a60,false);
      int n5=CopyRates(_Symbol,PERIOD_M5,1,InpTrHistoryBars,a5);
      if(n5<1000) return false;
      int warm=InpTrEmaSlow*3;
      int n15=CopyRates(_Symbol,PERIOD_M15,1,n5/3+warm,a15);
      int n60=CopyRates(_Symbol,PERIOD_H1,1,n5/12+warm,a60);
      if(n15<300 || n60<InpTrEmaSlow+50) return false;
      oosCutoff=a5[(int)(n5*0.70)].time;
      Replay(a5,n5,a15,n15,a60,n60,false);
      loaded=true;
      return true;
   }
   bool Sync()
   {
      if(!loaded || m5.n==0 || h1.n==0 || m15.n==0) return false;
      datetime f5=iTime(_Symbol,PERIOD_M5,0);
      datetime f15=iTime(_Symbol,PERIOD_M15,0);
      datetime f60=iTime(_Symbol,PERIOD_H1,0);
      if(f5<=0 || f15<=0 || f60<=0 || f5<=m5.r[m5.n-1].time) return false;
      MqlRates a5[],a15[],a60[];
      ArraySetAsSeries(a5,false); ArraySetAsSeries(a15,false); ArraySetAsSeries(a60,false);
      int n5=CopyRates(_Symbol,PERIOD_M5,m5.r[m5.n-1].time+1,f5-1,a5);
      if(n5<=0) return false;
      n5=ContiguousCount(a5,n5,300);               // no replay across a hole
      if(n5<=0) return false;
      int n15=0,n60=0;
      if(iTime(_Symbol,PERIOD_M15,1)>m15.r[m15.n-1].time) n15=CopyRates(_Symbol,PERIOD_M15,m15.r[m15.n-1].time+1,f15-1,a15);
      if(iTime(_Symbol,PERIOD_H1,1)>h1.r[h1.n-1].time)    n60=CopyRates(_Symbol,PERIOD_H1,h1.r[h1.n-1].time+1,f60-1,a60);
      if(n15>0) n15=ContiguousCount(a15,n15,900);
      if(n60>0) n60=ContiguousCount(a60,n60,3600);
      // A failed higher-timeframe copy must not let M5 advance on stale context.
      // Retry the complete sync on the next timer tick.
      if(n15<0 || n60<0) return false;
      Replay(a5,n5,a15,n15,a60,n60,true);
      return true;
   }
};
CTrendEntry g_tr;
//+------------------------------------------------------------------+
//| Zone map: merge zones of ALL timeframes, keep the strongest       |
//+------------------------------------------------------------------+
// v7 phase 3: the existing RG_* classification stays the primary one (it feeds
// the buffer and the stats buckets). This is a derived, display-only detail on
// top of it, built from values that already exist: trend vs major trend for
// strong/weak, the position inside the measured range for accumulation vs
// distribution, the profile POC as a fallback. No new threshold: the only split
// introduced is "thirds of the range", which is a definition, not a tuning knob.
#define RG_D_STRONG   1
#define RG_D_WEAK     2
#define RG_D_ACCUM    3
#define RG_D_DISTRIB  4
#define RG_D_RANGE    5
#define RG_D_COMPRESS 6
#define RG_D_EXPAND   7
#define RG_D_NEWS     8
#define RG_D_TRANS    9
string RegimeDetailToken(const int bits)
{
   if(bits==RG_D_STRONG)   return "STRONG";
   if(bits==RG_D_WEAK)     return "WEAK";
   if(bits==RG_D_ACCUM)    return "ACCUM";
   if(bits==RG_D_DISTRIB)  return "DISTRIB";
   if(bits==RG_D_RANGE)    return "RANGE";
   if(bits==RG_D_COMPRESS) return "COMPRESS";
   if(bits==RG_D_EXPAND)   return "EXPAND";
   if(bits==RG_D_NEWS)     return "NEWS";
   return "TRANS";
}
void UpdateRegimeDetail()
{
   g_regBits=0; g_regDetail="";
   if(!g_eng[0].on || g_eng[0].n<50) return;
   int rg=g_eng[0].regime;
   int tr=g_eng[0].trend, mj=g_eng[0].mjTrend;
   double px=g_eng[0].r[g_eng[0].n-1].close;
   if(rg==RG_NEWS) { g_regBits=RG_D_NEWS; }
   else if(rg==RG_TRENDING)
      g_regBits=((tr!=0 && mj==tr) ? RG_D_STRONG : RG_D_WEAK);
   else if(rg==RG_EXPANSION || rg==RG_HIGHVOL) { g_regBits=RG_D_EXPAND; }
   else if(rg==RG_RANGING || rg==RG_COMPRESSION || rg==RG_LOWVOL)
   {
      if(g_eng[0].rangeOK && g_eng[0].rangeHi>g_eng[0].rangeLo)
      {
         double pos=(px-g_eng[0].rangeLo)/(g_eng[0].rangeHi-g_eng[0].rangeLo);
         if(pos<=1.0/3.0)      g_regBits=RG_D_ACCUM;
         else if(pos>=2.0/3.0) g_regBits=RG_D_DISTRIB;
         else                  g_regBits=RG_D_RANGE;
      }
      else if(g_eng[0].hasProf) g_regBits=(px<g_eng[0].poc)?RG_D_ACCUM:RG_D_DISTRIB;
      else g_regBits=(rg==RG_COMPRESSION)?RG_D_COMPRESS:RG_D_RANGE;
   }
   else { g_regBits=RG_D_TRANS; }
   g_regDetail=RegimeDetailToken(g_regBits);
}
void BuildMap()
{
   ArrayResize(g_map,0);
   g_nMap=0;
   int n0=g_eng[0].n;
   if(n0<2) return;
   double px=g_eng[0].r[n0-1].close;
   // Normalize distance to the ATR of the smallest enabled timeframe >= H1,
   // so chart-timeframe choice does not change the distance penalty.
   double ref=g_eng[0].atr[n0-1];
   int refPs=INT_MAX;
   for(int e=0;e<GP_ENG;e++)
      if(g_eng[e].on && g_eng[e].n>=50 && g_eng[e].ps>=3600 && g_eng[e].ps<refPs)
      { refPs=g_eng[e].ps; ref=g_eng[e].atr[g_eng[e].n-1]; }
   SMapItem cand[];
   int nc=0;
   for(int e=0;e<GP_ENG;e++)
   {
      if(!g_eng[e].on || g_eng[e].n<50) continue;
      if(e>0 && !InpShowHtfZones) continue;
      if(e==0 && InpShowHtfZones && g_eng[0].ps<PeriodSeconds(InpTf1)) continue;
      double a=g_eng[e].atr[g_eng[e].n-1];
      if(a<=0.0) continue;
      for(int k=0;k<g_eng[e].nz;k++)
      {
         if(g_eng[e].z[k].dead || g_eng[e].z[k].state==ZS_MITIGATED) continue;
         double sc=g_eng[e].IntrinsicTech(g_eng[e].z[k]);
         if(sc<InpMapMinScore) continue;
         double top=g_eng[e].z[k].top, bot=g_eng[e].z[k].bot;
         int d=g_eng[e].z[k].dir;
         double dist=(d>0)?(px-top):(bot-px);
         if(dist<-(top-bot)) continue;
         double dA=(ref>0.0)?MathMax(0.0,dist)/ref:0.0;
         if(dA>InpMapRangeAtr) continue;
         ArrayResize(cand,nc+1,64);
         cand[nc].eng=e; cand[nc].k=k; cand[nc].dir=d; cand[nc].type=g_eng[e].z[k].type;
         cand[nc].state=g_eng[e].z[k].state; cand[nc].touches=g_eng[e].z[k].touches;
         cand[nc].reactions=g_eng[e].z[k].reactions;
         cand[nc].top=top; cand[nc].bot=bot; cand[nc].score=sc;
         cand[nc].key=sc-3.0*dA;
         cand[nc].mit=g_eng[e].z[k].mit;
         cand[nc].t0=g_eng[e].z[k].originTime; cand[nc].id=g_eng[e].z[k].id;
         cand[nc].strong=(sc>=InpStrongScore);
         nc++;
      }
   }
   for(int a1=1;a1<nc;a1++)
   {
      SMapItem tmp=cand[a1];
      int b1=a1-1;
      while(b1>=0 && cand[b1].key<tmp.key) { cand[b1+1]=cand[b1]; b1--; }
      cand[b1+1]=tmp;
   }
   int cd=0,cs=0;
   for(int c=0;c<nc;c++)
   {
      if(cand[c].dir>0) { if(cd>=InpMaxShowZones) continue; }
      else              { if(cs>=InpMaxShowZones) continue; }
      bool dup=false;
      for(int m=0;m<g_nMap;m++)
      {
         if(g_map[m].dir!=cand[c].dir) continue;
         double small=MathMin(g_map[m].top-g_map[m].bot,cand[c].top-cand[c].bot);
         if(small<=0.0) continue;
         double ov=MathMin(g_map[m].top,cand[c].top)-MathMax(g_map[m].bot,cand[c].bot);
         if(ov>0.0) { dup=true; break; }
      }
      if(dup) continue;
      ArrayResize(g_map,g_nMap+1,16);
      g_map[g_nMap]=cand[c];
      g_nMap++;
      if(cand[c].dir>0) cd++; else cs++;
   }
}
void RankAll()
{
   ulong t0=GetMicrosecondCount();
   ArrayResize(g_rank,0);
   g_nRank=0;
   int i=g_eng[0].n-1;
   if(i<0) return;
   // one histogram per bar, shared by every ScoreMTF() call below
   BuildBuckets(g_eng[0].r[i].close);
   g_flowCls=g_eng[0].flowClassNow;
   for(int e=1;e<GP_ENG;e++)
   {
      if(!g_eng[e].on || g_eng[e].n<50) continue;
      int ie=g_eng[e].n-1;
      for(int k=0;k<g_eng[e].nz;k++)
      {
         if(g_eng[e].z[k].dead) continue;
         g_eng[e].IntrinsicScore(g_eng[e].z[k],ie,true);
         g_eng[e].z[k].tech=g_eng[e].IntrinsicTech(g_eng[e].z[k]);
         g_eng[e].z[k].overall=g_eng[e].z[k].tech;
      }
   }
   for(int k2=0;k2<g_eng[0].nz;k2++)
   {
      if(g_eng[0].z[k2].dead) continue;
      ScoreZoneFull(g_eng[0].z[k2],i);
      int pos=g_nRank;
      ArrayResize(g_rank,pos+1,64);
      int j=pos-1;
      while(j>=0 && g_eng[0].z[k2].overall>g_eng[0].z[g_rank[j]].overall)
      { g_rank[j+1]=g_rank[j]; j--; }
      g_rank[j+1]=k2;
      g_nRank++;
   }
   string t=TfName(g_eng[0].tf)+" "+TrendName(g_eng[0].trend)+" (major "+TrendName(g_eng[0].mjTrend)+")";
   bool conflict=false;
   for(int e2=1;e2<GP_ENG;e2++)
   {
      if(!g_eng[e2].on || g_eng[e2].n<50) continue;
      t+=" | "+TfName(g_eng[e2].tf)+" "+TrendName(g_eng[e2].trend);
      if(g_eng[e2].ps>g_eng[0].ps && g_eng[e2].trend!=0 && g_eng[0].trend!=0 &&
         g_eng[e2].trend!=g_eng[0].trend) conflict=true;
   }
   g_mtfTxt=t+(conflict?"  [TF CONFLICT]":"");
   UpdateRegimeDetail();
   BuildMap();
   g_usRank=GetMicrosecondCount()-t0;
}
//+------------------------------------------------------------------+
//| Scenario engine: BUY / SELL / WATCH, never forced                 |
//+------------------------------------------------------------------+
void BuildEvidence(const SZone &q,string &pros,string &cons)
{
   pros=""; cons="";
   if(q.overlap) pros+="OB+FVG overlap; ";
   if(q.sweepLink==2) pros+="confirmed sweep; ";
   if(q.faLink) pros+="failed auction; ";
   if(q.g[GP_G_MTF]>=0.62) pros+="HTF aligned; ";
   else if(q.g[GP_G_MTF]>=0.0 && q.g[GP_G_MTF]<=0.38) cons+="HTF opposite; ";
   int tests=q.reactions+q.failed;
   if(tests>0)
   {
      if(q.reactions>=q.failed) pros+=StringFormat("%d/%d tests reacted; ",q.reactions,tests);
      else cons+=StringFormat("%d/%d tests failed; ",q.failed,tests);
   }
   else if(q.touches==0) pros+="fresh; ";
   if(q.mit>=0.5) cons+=StringFormat("mitigated %.0f%%; ",q.mit*100.0);
   if(q.rejCnt>0 && q.rejSum/(double)q.rejCnt>=0.55) pros+="rejection wicks; ";
   if(q.apprExh) pros+="exhaustion into zone; ";
   else if(q.apprImp) cons+="impulsive approach; ";
   if(q.g[GP_G_FLOW]>=0.62) pros+="flow/absorption["+DqName(g_flowCls)+"]; ";
   else if(q.g[GP_G_FLOW]>=0.0 && q.g[GP_G_FLOW]<=0.38) cons+="flow opposes; ";
   if(q.g[GP_G_FUND]>=0.62) pros+="macro supportive; ";
   else if(q.g[GP_G_FUND]>=0.0 && q.g[GP_G_FUND]<=0.38) cons+="macro against; ";
   if(q.g[GP_G_EXEC]>=0.0 && q.g[GP_G_EXEC]<0.45) cons+="weak execution conditions; ";
   if(g_newsWindow) cons+="USD news window; ";
   if((q.missing&(1<<GP_G_BEHAV))!=0) cons+="no behavior evidence yet; ";
   if((q.missing&(1<<GP_G_FLOW))!=0) cons+="no flow evidence; ";
}
bool IsConfirmed(const SZone &q,const int i)
{
   if(q.state==ZS_MITIGATED) return false;
   if(q.evalActive && q.touchOK) return true;
   if(q.lastReactBar>=0 && i-q.lastReactBar<=InpConfirmFresh) return true;
   if(q.sweepLink==2 && q.linkBar>=0 && i-q.linkBar<=InpSweepRecency) return true;
   return false;
}
//+------------------------------------------------------------------+
//| v7 phase 4: central evidence-based confirmation                  |
//| Consumes what the engines already computed - it never re-scores  |
//| anything and never creates a signal. Gates use existing inputs.  |
//+------------------------------------------------------------------+
#define CF_NONE      0
#define CF_WATCH     1
#define CF_SETUP     2
#define CF_CONFIRMED 3
struct SEvidence
{
   int    pos;          // supportive items
   int    neg;          // opposing items
   int    failAt;       // index of the first failing gate, -1 = none
   string why;          // the reason of that gate
   string posTxt;       // which items are supportive
   string negTxt;       // which items oppose
};
string ConfName(const int st)
{
   if(st==CF_CONFIRMED) return "CONFIRMED";
   if(st==CF_SETUP)     return "SETUP";
   if(st==CF_WATCH)     return "WATCH";
   return "NONE";
}
// ten independent pieces of evidence, every one of them already measured
void ConfBuild(SEvidence &ev,const SZone &q,const int i,const double bid)
{
   ev.pos=0; ev.neg=0; ev.failAt=-1; ev.why=""; ev.posTxt=""; ev.negTxt="";
   double a=g_eng[0].atr[i];
   if(a<=0.0) a=_Point;
   // 1 structure
   if(q.choch || q.structSweep) { ev.pos++; ev.posTxt+="struct "; } else ev.negTxt+="noStruct ";
   // 2 liquidity
   if(q.sweepLink>=1 || q.faLink || q.stopRun) { ev.pos++; ev.posTxt+="liq "; }
   else if(q.induce) { ev.neg++; ev.negTxt+="induceOnly "; }
   else ev.negTxt+="noLiq ";
   // 3 price action at the zone
   if(q.lastRej>=0.55) { ev.pos++; ev.posTxt+="pa "; } else ev.negTxt+="noPA ";
   // 4 momentum / failed continuation
   if(q.failCont || q.apprExh || q.momD>0.0) { ev.pos++; ev.posTxt+="mom "; } else ev.negTxt+="noMom ";
   // 5 zone strength
   if(q.tech>=InpMinTechScore) { ev.pos++; ev.posTxt+="tech "; } else { ev.neg++; ev.negTxt+="weakTech "; }
   // 6 multi-timeframe
   if(q.g[GP_G_MTF]>=0.62) { ev.pos++; ev.posTxt+="mtf "; }
   else if(q.g[GP_G_MTF]>=0.0 && q.g[GP_G_MTF]<=0.38) { ev.neg++; ev.negTxt+="mtfAgainst "; }
   else ev.negTxt+="mtfNA ";
   // 7 regime agreement (uses the phase-3 detail, no new threshold)
   bool regOK=(g_regBits==RG_D_STRONG && g_eng[0].trend==q.dir) ||
              (g_regBits==RG_D_ACCUM   && q.dir>0) ||
              (g_regBits==RG_D_DISTRIB && q.dir<0) ||
              (g_regBits==RG_D_RANGE);
   bool regBad=(g_regBits==RG_D_STRONG && g_eng[0].trend!=q.dir && g_eng[0].trend!=0) ||
               (g_regBits==RG_D_ACCUM   && q.dir<0) ||
               (g_regBits==RG_D_DISTRIB && q.dir>0);
   if(regOK) { ev.pos++; ev.posTxt+="regime "; }
   else if(regBad) { ev.neg++; ev.negTxt+="regimeAgainst "; }
   // 8 volatility
   if(g_eng[0].regime!=RG_HIGHVOL) { ev.pos++; ev.posTxt+="vol "; } else { ev.neg++; ev.negTxt+="hiVol "; }
   // 9 data quality
   if(q.dq<=DQ_C) { ev.pos++; ev.posTxt+="dq "; } else { ev.neg++; ev.negTxt+="lowDQ "; }
   // 10 opposing context (news + missing groups)
   if((InpBlockNews && g_newsWindow) || (q.missing&(1<<GP_G_FLOW))!=0) { ev.neg++; ev.negTxt+="context "; }
   else { ev.pos++; ev.posTxt+="contextOK "; }
   //--- gates, in the order a trader would check them --------------------
   if(InpBlockNews && g_newsWindow)                                  { ev.failAt=0; ev.why="USD news window"; return; }
   if(q.state==ZS_MITIGATED || q.state==ZS_INVALIDATED || q.state==ZS_EXPIRED || q.dead)
                                                                     { ev.failAt=1; ev.why="zone mitigated/dead"; return; }
   if(q.tech<InpMinTechScore)                                        { ev.failAt=2; ev.why=StringFormat("zone tech %.0f < %.0f",q.tech,InpMinTechScore); return; }
   if(q.overall<InpScenMinScore)                                     { ev.failAt=3; ev.why=StringFormat("score %.0f < %.0f",q.overall,InpScenMinScore); return; }
   if(q.conf<1)                                                      { ev.failAt=4; ev.why="confidence LOW (evidence spread)"; return; }
   if(!IsConfirmed(q,i))                                             { ev.failAt=5; ev.why="waiting for the confirmation leg"; return; }
   double dz=(q.dir>0)?(bid-q.top):(q.bot-bid);
   if(MathAbs(dz)>InpScenMaxDistAtr*a)                               { ev.failAt=6; ev.why=StringFormat("price %.1f ATR away",MathAbs(dz)/a); return; }
   double opp=0.0;
   if(OpposingEdge(q,opp))
   {
      double room=(q.dir>0)?(opp-q.top):(q.bot-opp);
      double risk=(q.top-q.bot)+0.2*a;
      if(risk>0.0 && room/risk<InpMinRR)                             { ev.failAt=7; ev.why=StringFormat("room %.1fR < %.1fR",room/risk,InpMinRR); return; }
   }
}
int ConfStateOf(const int scnState,const SEvidence &ev)
{
   if(scnState==SCN_BUY || scnState==SCN_SELL) return CF_CONFIRMED;
   if(ev.failAt<0 || ev.failAt>=5) return CF_SETUP;   // only the trigger/price/room is missing
   if(ev.failAt>=2)                return CF_WATCH;   // strength/score still missing
   return CF_NONE;                                    // blocked by context or a dead zone
}
void ComputeScenario(const double bid)
{
   ScenInit(g_sc);
   g_confState=0; g_confPos=0; g_confNeg=0;
   g_confWhy=""; g_confPosTxt=""; g_confNegTxt="";
   int i=g_eng[0].n-1;
   if(i<10 || g_nRank==0) return;
   double a=g_eng[0].atr[i];
   if(a<=0.0) return;
   int bd=-1,bs=-1;
   for(int k=0;k<g_nRank;k++)
   {
      int zi=g_rank[k];
      if(g_eng[0].z[zi].dead || g_eng[0].z[zi].state==ZS_MITIGATED) continue;
      if(g_eng[0].z[zi].tech<InpMinTechScore) continue;
      if(g_eng[0].z[zi].overall<InpWatchMinScore) continue;
      double dz=(g_eng[0].z[zi].dir>0)?(bid-g_eng[0].z[zi].top):(g_eng[0].z[zi].bot-bid);
      if(dz>InpScenMaxDistAtr*a) continue;
      if(dz<-((g_eng[0].z[zi].top-g_eng[0].z[zi].bot)+0.5*a)) continue;
      if(g_eng[0].z[zi].dir>0 && bd<0) bd=zi;
      if(g_eng[0].z[zi].dir<0 && bs<0) bs=zi;
      if(bd>=0 && bs>=0) break;
   }
   if(bd<0 && bs<0) return;
   bool okD=false, okS=false;
   double oppD=0.0, oppS=0.0, rrD=0.0, rrS=0.0;
   bool knownD=false, knownS=false;
   for(int side=0;side<2;side++)
   {
      int zi=(side==0)?bd:bs;
      if(zi<0) continue;
      double opp=0.0, rr=0.0;
      bool known=OpposingEdge(g_eng[0].z[zi],opp);
      if(known)
      {
         double room=(g_eng[0].z[zi].dir>0)?(opp-g_eng[0].z[zi].top):(g_eng[0].z[zi].bot-opp);
         double risk=(g_eng[0].z[zi].top-g_eng[0].z[zi].bot)+0.2*a;
         rr=room/risk;
      }
      bool inGate;
      if(g_eng[0].z[zi].dir>0)
         inGate=(bid>=g_eng[0].z[zi].bot-0.25*a && bid<=g_eng[0].z[zi].top+InpMaxDistAtr*a);
      else
         inGate=(bid<=g_eng[0].z[zi].top+0.25*a && bid>=g_eng[0].z[zi].bot-InpMaxDistAtr*a);
      bool rrOK=(!known || rr>=InpMinRR);
      bool ok=(g_eng[0].z[zi].overall>=InpScenMinScore &&
               IsConfirmed(g_eng[0].z[zi],i) && inGate && rrOK &&
               g_eng[0].z[zi].conf>=1 && !(InpBlockNews && g_newsWindow));
      if(side==0) { okD=ok; oppD=opp; rrD=rr; knownD=known; }
      else        { okS=ok; oppS=opp; rrS=rr; knownS=known; }
   }
   int pick=-1;
   int state=SCN_WATCH;
   string note="";
   if(okD && okS) { note="BUY and SELL both qualify: conflict"; pick=(g_eng[0].z[bd].overall>=g_eng[0].z[bs].overall)?bd:bs; }
   else if(okD)   { state=SCN_BUY;  pick=bd; }
   else if(okS)   { state=SCN_SELL; pick=bs; }
   else
   {
      if(bd>=0 && bs>=0) pick=(g_eng[0].z[bd].overall>=g_eng[0].z[bs].overall)?bd:bs;
      else pick=(bd>=0)?bd:bs;
   }
   if(pick<0) return;
   bool useD=(pick==bd);
   double opp=useD?oppD:oppS, rr=useD?rrD:rrS;
   bool known=useD?knownD:knownS;
   g_sc.state=state;
   g_sc.dir=g_eng[0].z[pick].dir;
   g_sc.zoneId=g_eng[0].z[pick].id;
   g_sc.originTime=g_eng[0].z[pick].originTime;
   g_sc.touches=g_eng[0].z[pick].touches;
   g_sc.top=g_eng[0].z[pick].top;
   g_sc.bot=g_eng[0].z[pick].bot;
   g_sc.score=g_eng[0].z[pick].overall;
   g_sc.tech=g_eng[0].z[pick].tech;
   g_sc.conf=g_eng[0].z[pick].conf;
   g_sc.dq=g_eng[0].z[pick].dq;
   g_sc.zoneState=g_eng[0].z[pick].state;
   g_sc.kind=TypeName(g_eng[0].z[pick].type);
   g_sc.confirmed=IsConfirmed(g_eng[0].z[pick],i);
   g_sc.inval=(g_sc.dir>0)?(g_sc.bot-0.2*a):(g_sc.top+0.2*a);
   g_sc.opposing=known?opp:0.0;
   g_sc.rr=known?rr:0.0;
   double dist=(g_sc.dir>0)?(bid-g_sc.top):(g_sc.bot-bid);
   g_sc.distAtr=dist/a;
   BuildEvidence(g_eng[0].z[pick],g_sc.pros,g_sc.cons);
   g_sc.note=note;
   // v7 phase 4: the same zone, judged once more by the central evidence layer.
   // Off by default; it labels the state and names the missing gate, it never
   // turns a WATCH into a signal and never suppresses an existing one.
   SEvidence ev;
   ConfBuild(ev,g_eng[0].z[pick],i,bid);
   g_confPos=ev.pos; g_confNeg=ev.neg;
   g_confWhy=ev.why; g_confPosTxt=ev.posTxt; g_confNegTxt=ev.negTxt;
   g_confState=InpConfEngine?ConfStateOf(state,ev):0;
   if(state==SCN_WATCH)
   {
      string need="";
      if(!g_sc.confirmed) need+=(g_sc.dir>0)?"needs reaction >= 1 ATR above zone or confirmed sweep; "
                                           :"needs reaction >= 1 ATR below zone or confirmed sweep; ";
      if(g_sc.score<InpScenMinScore) need+=StringFormat("score %.0f < %.0f; ",g_sc.score,InpScenMinScore);
      if(g_sc.conf<1) need+="confidence too low; ";
      if(known && rr<InpMinRR) need+=StringFormat("room %.1fR < %.1fR; ",rr,InpMinRR);
      if(InpBlockNews && g_newsWindow) need+="wait for USD news window to end; ";
      if(MathAbs(g_sc.distAtr)>InpMaxDistAtr && g_sc.distAtr>0.0) need+="price not yet at zone; ";
      g_sc.need=need;
   }
   else g_sc.need="confirmed";
}
//+------------------------------------------------------------------+
//| Buffers                                                          |
//+------------------------------------------------------------------+
void ClearSlot(const int i)
{
   b_state[i]=EMPTY_VALUE; b_top[i]=EMPTY_VALUE; b_bot[i]=EMPTY_VALUE; b_score[i]=EMPTY_VALUE;
   b_inval[i]=EMPTY_VALUE; b_opp[i]=EMPTY_VALUE; b_rr[i]=EMPTY_VALUE; b_regime[i]=EMPTY_VALUE;
   b_conf[i]=EMPTY_VALUE;  b_dq[i]=EMPTY_VALUE;
   b_dTop[i]=EMPTY_VALUE;  b_dBot[i]=EMPTY_VALUE; b_dScore[i]=EMPTY_VALUE;
   b_sTop[i]=EMPTY_VALUE;  b_sBot[i]=EMPTY_VALUE; b_sScore[i]=EMPTY_VALUE;
}
void ClearAllBuffers()
{
   ArrayInitialize(b_state,EMPTY_VALUE); ArrayInitialize(b_top,EMPTY_VALUE);
   ArrayInitialize(b_bot,EMPTY_VALUE);   ArrayInitialize(b_score,EMPTY_VALUE);
   ArrayInitialize(b_inval,EMPTY_VALUE); ArrayInitialize(b_opp,EMPTY_VALUE);
   ArrayInitialize(b_rr,EMPTY_VALUE);    ArrayInitialize(b_regime,EMPTY_VALUE);
   ArrayInitialize(b_conf,EMPTY_VALUE);  ArrayInitialize(b_dq,EMPTY_VALUE);
   ArrayInitialize(b_dTop,EMPTY_VALUE);  ArrayInitialize(b_dBot,EMPTY_VALUE);
   ArrayInitialize(b_dScore,EMPTY_VALUE);ArrayInitialize(b_sTop,EMPTY_VALUE);
   ArrayInitialize(b_sBot,EMPTY_VALUE);  ArrayInitialize(b_sScore,EMPTY_VALUE);
}
void PublishSlotFrom(const int i,const SScen &sc)
{
   ClearSlot(i);
   b_state[i]=(double)sc.state;
   if(sc.state!=SCN_NONE)
   {
      b_top[i]=sc.top; b_bot[i]=sc.bot; b_score[i]=sc.score;
      b_inval[i]=sc.inval; b_conf[i]=(double)sc.conf; b_dq[i]=(double)sc.dq;
      if(sc.opposing>0.0) { b_opp[i]=sc.opposing; b_rr[i]=sc.rr; }
   }
   b_regime[i]=(double)((g_newsWindow)?RG_NEWS:g_eng[0].regime);
   bool d=false,s=false;
   for(int k=0;k<g_nMap;k++)
   {
      if(g_map[k].dir>0 && !d)
      { b_dTop[i]=g_map[k].top; b_dBot[i]=g_map[k].bot; b_dScore[i]=g_map[k].score; d=true; }
      else if(g_map[k].dir<0 && !s)
      { b_sTop[i]=g_map[k].top; b_sBot[i]=g_map[k].bot; b_sScore[i]=g_map[k].score; s=true; }
      if(d && s) break;
   }
}
//+------------------------------------------------------------------+
//| Drawing: objects are updated in place, never mass-recreated       |
//+------------------------------------------------------------------+
void PutRect(const string name,const datetime t1,const double p1,const datetime t2,
             const double p2,const color clr,const bool fill,const int width,const string tip)
{
   if(ObjectFind(0,name)<0)
   {
      if(!ObjectCreate(0,name,OBJ_RECTANGLE,0,t1,p1,t2,p2)) return;
      ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,name,OBJPROP_BACK,true);
   }
   ObjectSetInteger(0,name,OBJPROP_TIME,0,t1);
   ObjectSetDouble(0,name,OBJPROP_PRICE,0,p1);
   ObjectSetInteger(0,name,OBJPROP_TIME,1,t2);
   ObjectSetDouble(0,name,OBJPROP_PRICE,1,p2);
   ObjectSetInteger(0,name,OBJPROP_COLOR,clr);
   ObjectSetInteger(0,name,OBJPROP_FILL,fill);
   ObjectSetInteger(0,name,OBJPROP_WIDTH,width);
   ObjectSetString(0,name,OBJPROP_TOOLTIP,tip);
}
void PutText(const string name,const datetime t,const double p,const string text,
             const color clr,const int anchor)
{
   if(ObjectFind(0,name)<0)
   {
      if(!ObjectCreate(0,name,OBJ_TEXT,0,t,p)) return;
      ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
   }
   ObjectSetInteger(0,name,OBJPROP_ANCHOR,anchor);
   ObjectSetInteger(0,name,OBJPROP_TIME,0,t);
   ObjectSetDouble(0,name,OBJPROP_PRICE,0,p);
   ObjectSetString(0,name,OBJPROP_TEXT,text);
   ObjectSetInteger(0,name,OBJPROP_COLOR,clr);
   ObjectSetInteger(0,name,OBJPROP_FONTSIZE,InpFontSize);
}
void PutLine(const string name,const datetime t1,const datetime t2,const double p,
             const color clr,const ENUM_LINE_STYLE style,const int width)
{
   if(ObjectFind(0,name)<0)
   {
      if(!ObjectCreate(0,name,OBJ_TREND,0,t1,p,t2,p)) return;
      ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,name,OBJPROP_RAY_LEFT,false);
      ObjectSetInteger(0,name,OBJPROP_RAY_RIGHT,false);
   }
   ObjectSetInteger(0,name,OBJPROP_TIME,0,t1);
   ObjectSetDouble(0,name,OBJPROP_PRICE,0,p);
   ObjectSetInteger(0,name,OBJPROP_TIME,1,t2);
   ObjectSetDouble(0,name,OBJPROP_PRICE,1,p);
   ObjectSetInteger(0,name,OBJPROP_COLOR,clr);
   ObjectSetInteger(0,name,OBJPROP_STYLE,style);
   ObjectSetInteger(0,name,OBJPROP_WIDTH,width);
}
void DeleteSlots(const string stem,const int from,const int to)
{
   for(int k=from;k<to;k++)
   {
      ObjectDelete(0,g_prefix+stem+IntegerToString(k));
      ObjectDelete(0,g_prefix+stem+IntegerToString(k)+"T");
   }
}
string MapTip(const SMapItem &it)
{
   if(it.eng==0)
   {
      string pros="",cons="";
      BuildEvidence(g_eng[0].z[it.k],pros,cons);
      return StringFormat("%s %s %s | strength %.0f | %s | T%d R%d mit %.0f%%\n+ %s\n- %s",
                          TfName(g_eng[0].tf),(it.dir>0)?"DEMAND":"SUPPLY",TypeName(it.type),it.score,
                          StateName(it.state),it.touches,it.reactions,it.mit*100.0,pros,cons);
   }
   return StringFormat("%s %s %s | strength %.0f | %s | T%d R%d mit %.0f%%",
                       TfName(g_eng[it.eng].tf),(it.dir>0)?"DEMAND":"SUPPLY",TypeName(it.type),it.score,
                       StateName(it.state),it.touches,it.reactions,it.mit*100.0);
}
void RenderStatic()
{
   if(InpCleanLayer) return;
   ulong t0=GetMicrosecondCount();
   int n=g_eng[0].n;
   if(n<2) return;
   datetime last=g_eng[0].r[n-1].time+g_eng[0].ps;
   datetime end=(datetime)((long)last+(long)g_eng[0].ps*InpExtendBars);
   double a0=g_eng[0].atr[n-1];
   int slot=0;
   if(InpShowZones && g_nMap>0)
   {
      int ord[];
      ArrayResize(ord,g_nMap);
      for(int q=0;q<g_nMap;q++) ord[q]=q;
      for(int a1=1;a1<g_nMap;a1++)
      {
         int tmp=ord[a1];
         double mt=(g_map[tmp].top+g_map[tmp].bot)*0.5;
         int b1=a1-1;
         while(b1>=0 && (g_map[ord[b1]].top+g_map[ord[b1]].bot)*0.5>mt) { ord[b1+1]=ord[b1]; b1--; }
         ord[b1+1]=tmp;
      }
      double lastLab=-1.0e18;
      for(int oi=0;oi<g_nMap;oi++)
      {
         SMapItem it=g_map[ord[oi]];
         color base=(it.dir>0)?InpDemandClr:InpSupplyClr;
         color clr=it.strong?base:Mix(base,C'24,24,32',0.55);
         bool isScen=(g_sc.state!=SCN_NONE && it.eng==0 && g_sc.zoneId==it.id);
         if(isScen) clr=(g_sc.state==SCN_BUY)?InpBuyClr:((g_sc.state==SCN_SELL)?InpSellClr:InpWatchClr);
         string nm=g_prefix+"Z"+IntegerToString(slot);
         bool fill=(it.strong || isScen);
         datetime t1=(it.t0>0)?it.t0:g_eng[0].r[0].time;
         PutRect(nm,t1,it.top,end,it.bot,clr,fill,(it.strong?2:1),MapTip(it));
         string label=StringFormat("%s %s %s %.0f%s | %s",TfName(g_eng[it.eng].tf),
                                   (it.dir>0)?"DEMAND":"SUPPLY",TypeName(it.type),it.score,
                                   it.strong?" STRONG":"",StateName(it.state));
         double ly=(it.top+it.bot)*0.5;
         if(a0>0.0 && ly<lastLab+0.5*a0) ly=lastLab+0.5*a0;
         lastLab=ly;
         PutText(nm+"T",last,ly,label,(it.strong?clr:Mix(clr,clrWhite,0.35)),ANCHOR_LEFT);
         slot++;
      }
   }
   if(slot<g_drawnZones) DeleteSlots("Z",slot,g_drawnZones);
   g_drawnZones=slot;
   int ss=0;
   if(InpShowStructure)
   {
      int shown=0;
      for(int k=g_eng[0].nev-1;k>=0 && shown<InpMaxStructEvents;k--)
      {
         if(g_eng[0].ev[k].major==0 && !InpShowInternal) continue;
         int eb=g_eng[0].ev[k].bar, fb=g_eng[0].ev[k].fromBar;
         if(eb>=n || fb<0 || fb>=n) continue;
         datetime t1=g_eng[0].r[fb].time, t2=g_eng[0].r[eb].time;
         bool choch=(g_eng[0].ev[k].kind==2);
         bool up=(g_eng[0].ev[k].dir>0);
         color clr=choch?clrMagenta:(up?clrDeepSkyBlue:clrOrange);
         bool mj=(g_eng[0].ev[k].major==1);
         string nm=g_prefix+"S"+IntegerToString(ss);
         PutLine(nm,t1,t2,g_eng[0].ev[k].price,clr,mj?STYLE_SOLID:STYLE_DOT,mj?2:1);
         datetime tm=(datetime)(((long)t1+(long)t2)/2);
         PutText(nm+"T",tm,g_eng[0].ev[k].price,EvtName(g_eng[0].ev[k]),clr,up?ANCHOR_LOWER:ANCHOR_UPPER);
         ss++; shown++;
      }
   }
   if(ss<g_drawnStruct) DeleteSlots("S",ss,g_drawnStruct);
   g_drawnStruct=ss;
   int ls=0;
   if(InpShowLevels)
   {
      datetime left=(datetime)((long)last-(long)g_eng[0].ps*60);
      for(int k2=0;k2<g_eng[0].nlv;k2++)
      {
         if(!g_eng[0].lv[k2].active) continue;
         int code=g_eng[0].lv[k2].code;
         if((code==LV_BSL || code==LV_SSL) && g_eng[0].lv[k2].state>=2) continue;
         color clr=(g_eng[0].lv[k2].dir<0)?clrOrange:clrDodgerBlue;
         string nm=g_prefix+"L"+IntegerToString(ls);
         PutLine(nm,left,end,g_eng[0].lv[k2].price,clr,(g_eng[0].lv[k2].state>=1)?STYLE_DOT:STYLE_DASH,1);
         PutText(nm+"T",last,g_eng[0].lv[k2].price,LevelName(code)+LevelStateName(g_eng[0].lv[k2].state),clr,ANCHOR_RIGHT);
         ls++;
      }
      if(g_eng[0].hasProf)
      {
         string nm2=g_prefix+"L"+IntegerToString(ls);
         PutLine(nm2,left,end,g_eng[0].poc,clrGold,STYLE_SOLID,1);
         PutText(nm2+"T",last,g_eng[0].poc,"POC [tick-vol, class C]",clrGold,ANCHOR_RIGHT);
         ls++;
      }
   }
   if(ls<g_drawnLevels) DeleteSlots("L",ls,g_drawnLevels);
   g_drawnLevels=ls;
   g_usRender=GetMicrosecondCount()-t0;
}
// Arrow objects used to accumulate for the whole session (one per signal,
// forever). Keep the newest `keep` per prefix and delete the rest: the chart
// stays bounded and nothing analytical depends on those objects.
void PruneArrows(const string stem,const int keep)
{
   int total=ObjectsTotal(0,-1,-1);
   if(total<=0) return;
   string pre=g_prefix+stem;
   string names[];
   datetime times[];
   int n=0;
   for(int i=0;i<total;i++)
   {
      string nm=ObjectName(0,i,-1,-1);
      if(StringLen(nm)<StringLen(pre)) continue;
      if(StringFind(nm,pre,0)!=0) continue;
      ArrayResize(names,n+1,64);
      ArrayResize(times,n+1,64);
      names[n]=nm;
      times[n]=(datetime)ObjectGetInteger(0,nm,OBJPROP_TIME,0);
      n++;
   }
   if(n<=keep) return;
   for(int a=1;a<n;a++)                       // insertion sort, oldest first
   {
      string sn=names[a]; datetime st=times[a];
      int b=a-1;
      while(b>=0 && times[b]>st) { times[b+1]=times[b]; names[b+1]=names[b]; b--; }
      times[b+1]=st; names[b+1]=sn;
   }
   for(int k=0;k<n-keep;k++) ObjectDelete(0,names[k]);
}
void RenderAsiaSweep()
{
   if(!InpAsEnable || !InpAsDraw || !g_as.loaded || g_eng[0].n<2) return;
   datetime last=g_eng[0].r[g_eng[0].n-1].time+g_eng[0].ps;
   datetime end=(datetime)((long)last+(long)g_eng[0].ps*InpExtendBars);
   if(g_as.asiaBuilt && g_as.asiaStartTime>0)
   {
      PutLine(g_prefix+"AS_HI",g_as.asiaStartTime,end,g_as.asiaHi,clrGold,STYLE_DASHDOT,1);
      PutLine(g_prefix+"AS_LO",g_as.asiaStartTime,end,g_as.asiaLo,clrGold,STYLE_DASHDOT,1);
   }
   if(g_as.dispState==AS_MSS || g_as.dispState==AS_ENTRY)
   {
      PutLine(g_prefix+"AS_ENT",last,end,g_as.dispEntry,clrAqua,STYLE_SOLID,2);
      PutLine(g_prefix+"AS_SL",last,end,g_as.dispSl,clrTomato,STYLE_DOT,1);
      PutLine(g_prefix+"AS_TP",last,end,g_as.dispTp,clrLimeGreen,STYLE_DOT,1);
   }
   else
   {
      ObjectDelete(0,g_prefix+"AS_ENT");
      ObjectDelete(0,g_prefix+"AS_SL");
      ObjectDelete(0,g_prefix+"AS_TP");
   }
   int startIdx=IMax(0,g_as.nTrades-25);
   for(int t=startIdx;t<g_as.nTrades;t++)
   {
      string nm=g_prefix+"AS_SIG_"+IntegerToString(g_as.trades[t].id);
      if(ObjectFind(0,nm)>=0) continue;
      bool buy=(g_as.trades[t].dir>0);
      if(!ObjectCreate(0,nm,OBJ_ARROW,0,g_as.trades[t].time,g_as.trades[t].entry)) continue;
      ObjectSetInteger(0,nm,OBJPROP_ARROWCODE,buy?233:234);
      ObjectSetInteger(0,nm,OBJPROP_COLOR,buy?clrLime:clrOrangeRed);
      ObjectSetInteger(0,nm,OBJPROP_WIDTH,2);
      ObjectSetInteger(0,nm,OBJPROP_ANCHOR,buy?ANCHOR_TOP:ANCHOR_BOTTOM);
      ObjectSetInteger(0,nm,OBJPROP_SELECTABLE,false);
      ObjectSetString(0,nm,OBJPROP_TOOLTIP,StringFormat("AsiaSweep #%d %s | Ent %s SL %s TP %s RR %.2f",
                      g_as.trades[t].id,buy?"BUY":"SELL",Px(g_as.trades[t].entry),
                      Px(g_as.trades[t].sl),Px(g_as.trades[t].tp),g_as.trades[t].rr));
   }
   PruneArrows("AS_SIG_",200);
}
void MarkSignal()
{
   if(!InpShowSignals) return;
   if(g_scClosed.state!=SCN_BUY && g_scClosed.state!=SCN_SELL) return;
   int n=g_eng[0].n;
   if(n<2) return;
   string nm=StringFormat("%sSIG_%I64d_%d_%d",g_prefix,(long)g_scClosed.originTime,g_scClosed.touches,g_scClosed.state);
   if(ObjectFind(0,nm)>=0) return;
   double a=g_eng[0].atr[n-1];
   datetime t=g_eng[0].r[n-1].time;
   bool buy=(g_scClosed.state==SCN_BUY);
   double p=buy?(g_eng[0].r[n-1].low-0.3*a):(g_eng[0].r[n-1].high+0.3*a);
   if(!ObjectCreate(0,nm,OBJ_ARROW,0,t,p)) return;
   ObjectSetInteger(0,nm,OBJPROP_ARROWCODE,buy?233:234);
   ObjectSetInteger(0,nm,OBJPROP_COLOR,buy?InpBuyClr:InpSellClr);
   ObjectSetInteger(0,nm,OBJPROP_WIDTH,3);
   ObjectSetInteger(0,nm,OBJPROP_ANCHOR,buy?ANCHOR_TOP:ANCHOR_BOTTOM);
   ObjectSetInteger(0,nm,OBJPROP_SELECTABLE,false);
   ObjectSetString(0,nm,OBJPROP_TOOLTIP,StringFormat("%s %s [%s-%s] score %.0f conf %d | invalidation %s",
                   buy?"BUY":"SELL",g_scClosed.kind,Px(g_scClosed.bot),Px(g_scClosed.top),
                   g_scClosed.score,g_scClosed.conf,Px(g_scClosed.inval)));
   PruneArrows("SIG_",200);
}
//--- dashboard -----------------------------------------------------------
void DashInitMetrics()
{
   g_charW=0.0;
   if(InpDashCharW>0.0) { g_charW=InpDashCharW; return; }
   if(TextSetFont("Consolas",-10*InpFontSize,0,0))
   {
      uint w=0,h=0;
      if(TextGetSize("MMMMMMMMMMMMMMMMMMMM",w,h) && w>0) g_charW=(double)w/20.0;
   }
   if(g_charW<=0.0) g_charW=(double)InpFontSize*0.75;
}
void DashEnsureBG()
{
   string bg=g_prefix+"DBG";
   if(ObjectFind(0,bg)>=0) return;
   if(!ObjectCreate(0,bg,OBJ_RECTANGLE_LABEL,0,0,0)) return;
   ObjectSetInteger(0,bg,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,bg,OBJPROP_XDISTANCE,InpDashX);
   ObjectSetInteger(0,bg,OBJPROP_YDISTANCE,InpDashY);
   ObjectSetInteger(0,bg,OBJPROP_XSIZE,InpFontSize*60);
   ObjectSetInteger(0,bg,OBJPROP_YSIZE,InpFontSize*24);
   ObjectSetInteger(0,bg,OBJPROP_BGCOLOR,C'18,18,24');
   ObjectSetInteger(0,bg,OBJPROP_BORDER_TYPE,BORDER_FLAT);
   ObjectSetInteger(0,bg,OBJPROP_COLOR,clrDimGray);
   ObjectSetInteger(0,bg,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,bg,OBJPROP_BACK,false);
   ObjectSetInteger(0,bg,OBJPROP_ZORDER,0);
}
void DashPut(const string nm,const int x,const int y,const string text,const color clr)
{
   if(ObjectFind(0,nm)<0)
   {
      if(!ObjectCreate(0,nm,OBJ_LABEL,0,0,0)) return;
      ObjectSetInteger(0,nm,OBJPROP_CORNER,CORNER_LEFT_UPPER);
      ObjectSetInteger(0,nm,OBJPROP_ANCHOR,ANCHOR_LEFT_UPPER);
      ObjectSetInteger(0,nm,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,nm,OBJPROP_ZORDER,1);
      ObjectSetString(0,nm,OBJPROP_FONT,"Consolas");
      ObjectSetInteger(0,nm,OBJPROP_FONTSIZE,InpFontSize);
   }
   ObjectSetInteger(0,nm,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,nm,OBJPROP_YDISTANCE,y);
   ObjectSetString(0,nm,OBJPROP_TEXT,(StringLen(text)==0)?" ":text);
   ObjectSetInteger(0,nm,OBJPROP_COLOR,clr);
}
void DashSet(const int idx,const string text,const color clr)
{
   if(idx<0 || idx>=GP_DASH_LINES) return;
   string nm=g_prefix+"D"+IntegerToString(idx);
   if(g_dashCache[idx]==text && g_dashClr[idx]==clr && ObjectFind(0,nm)>=0) return;
   string t=text;
   if(StringLen(t)>2*GP_DASH_CHUNK) t=StringSubstr(t,0,2*GP_DASH_CHUNK-3)+"...";
   int x=InpDashX+6;
   int y=InpDashY+4+idx*(InpFontSize+6);
   string a=t, b="";
   if(StringLen(t)>GP_DASH_CHUNK)
   {
      a=StringSubstr(t,0,GP_DASH_CHUNK);
      b=StringSubstr(t,GP_DASH_CHUNK);
   }
   DashPut(nm,x,y,a,clr);
   string nm2=nm+"b";
   if(StringLen(b)>0) DashPut(nm2,x+(int)MathRound((double)GP_DASH_CHUNK*g_charW),y,b,clr);
   else               ObjectDelete(0,nm2);
   g_dashCache[idx]=text;
   g_dashClr[idx]=clr;
}
string Clip(const string s,const int maxLen)
{
   return (StringLen(s)<=maxLen)?s:StringSubstr(s,0,maxLen-3)+"...";
}
string LastEvtText(const int major)
{
   for(int k=g_eng[0].nev-1;k>=0;k--)
   {
      if(g_eng[0].ev[k].major!=major) continue;
      return StringFormat("%s %s @ %s",EvtName(g_eng[0].ev[k]),(g_eng[0].ev[k].dir>0)?"UP":"DOWN",
                          Px(g_eng[0].ev[k].price));
   }
   return "none yet";
}
void RenderDashboard()
{
   if(InpCleanLayer) return;
   if(!InpDashboard || g_eng[0].n<10) return;
   if(g_charW<=0.0) DashInitMetrics();
   DashEnsureBG();
   int i=g_eng[0].n-1;
   int ln=0;
   int sess=SessionId(TimeTradeServer());
   int rg=g_newsWindow?RG_NEWS:g_eng[0].regime;
   DashSet(ln++,StringFormat("GOLD POI v5.13 | %s %s | %s | %s | ATR %s spread %d",
           _Symbol,TfName(g_eng[0].tf),RegimeName(rg),SessionName(sess),
           Px(g_eng[0].atr[i]),(int)SymbolInfoInteger(_Symbol,SYMBOL_SPREAD)),clrWhite);
   string sname="NONE";
   color sclr=clrSilver;
   if(g_sc.state==SCN_BUY)   { sname="BUY";   sclr=InpBuyClr; }
   if(g_sc.state==SCN_SELL)  { sname="SELL";  sclr=InpSellClr; }
   if(g_sc.state==SCN_WATCH) { sname="WATCH"; sclr=InpWatchClr; }
   string confTxt=(g_sc.conf>=2)?"HIGH":((g_sc.conf==1)?"MED":"LOW");
   if(g_sc.state==SCN_NONE)
      DashSet(ln++,"SCENARIO: NONE - no nearby zone passes the technical minimum",sclr);
   else
   {
      DashSet(ln++,StringFormat("SCENARIO: %s %s [%s-%s] score %.0f tech %.0f | conf %s | data %s",
              sname,g_sc.kind,Px(g_sc.bot),Px(g_sc.top),g_sc.score,g_sc.tech,confTxt,DqName(g_sc.dq)),sclr);
      DashSet(ln++,StringFormat("  zone %s | dist %+.1f ATR | invalidation %s | %s",
              StateName(g_sc.zoneState),g_sc.distAtr,Px(g_sc.inval),
              (g_sc.opposing>0.0)?StringFormat("opposing %s (%.1fR)",Px(g_sc.opposing),g_sc.rr):"no opposing structure"),clrSilver);
      DashSet(ln++,"  + "+Clip(g_sc.pros,115),clrLimeGreen);
      DashSet(ln++,"  - "+Clip(g_sc.cons,115),clrTomato);
      DashSet(ln++,"  > "+Clip((g_sc.note!="")?g_sc.note+"; "+g_sc.need:g_sc.need,115),clrSilver);
   }
   while(ln<6) DashSet(ln++,"",clrSilver);
   // Dashboard wait list is deliberately restricted to the two primary H1 zones:
   // strongest H1 demand + strongest H1 supply. The chart map still draws all enabled TFs.
   DashSet(ln++,"--- H1 WAIT ZONES: primary demand + supply only ---",clrAqua);
   int h1Demand=-1, h1Supply=-1;
   for(int k2=0;k2<g_nMap;k2++)
   {
      if(g_eng[g_map[k2].eng].ps!=3600) continue;
      if(g_map[k2].dir>0 && h1Demand<0) h1Demand=k2;
      if(g_map[k2].dir<0 && h1Supply<0) h1Supply=k2;
      if(h1Demand>=0 && h1Supply>=0) break;
   }
   if(h1Demand>=0)
   {
      SMapItem z=g_map[h1Demand];
      string behavior=(z.state==ZS_TOUCHED)?"RETEST/TOUCHED":
                      ((z.state==ZS_REACTING)?"REJECTION/REACTING":StateName(z.state));
      DashSet(ln++,StringFormat(" DEMAND H1 [%s-%s] score %.0f | %s | tests %d reactions %d",
              Px(z.bot),Px(z.top),z.score,behavior,z.touches,z.reactions),clrMediumSeaGreen);
   }
   else DashSet(ln++," DEMAND H1: no qualified active zone",clrSilver);
   if(h1Supply>=0)
   {
      SMapItem z=g_map[h1Supply];
      string behavior=(z.state==ZS_TOUCHED)?"RETEST/TOUCHED":
                      ((z.state==ZS_REACTING)?"REJECTION/REACTING":StateName(z.state));
      DashSet(ln++,StringFormat(" SUPPLY H1 [%s-%s] score %.0f | %s | tests %d reactions %d",
              Px(z.bot),Px(z.top),z.score,behavior,z.touches,z.reactions),clrIndianRed);
   }
   else DashSet(ln++," SUPPLY H1: no qualified active zone",clrSilver);
   while(ln<11) DashSet(ln++,"",clrSilver);
   DashSet(ln++,"STRUCT: internal "+TrendName(g_eng[0].trend)+" | major "+TrendName(g_eng[0].mjTrend),clrWhite);
   DashSet(ln++,"        last major: "+LastEvtText(1)+" | last internal: "+LastEvtText(0),clrSilver);
   DashSet(ln++,"MTF : "+g_mtfTxt,clrSilver);
   DashSet(ln++,"MACRO: "+g_fundTxt+(g_fundAvail?StringFormat(" | gold bias %+.2f",g_fundBias):" | not used in ranking"),clrSilver);
   string flowTxt;
   if(g_eng[0].flowClassNow==DQ_B)      flowTxt="B real aggressor flags (broker feed)";
   else if(g_eng[0].flowClassNow==DQ_D) flowTxt="D tick-rule estimate (NOT real order flow)";
   else                                 flowTxt="E no tick flow; C tick-volume proxy only";
   DashSet(ln++,"FLOW : "+flowTxt,(g_eng[0].flowClassNow==DQ_B)?clrLimeGreen:clrSilver);
   DashSet(ln++,"DATA : price A | tick-vol C | flow "+DqName(g_eng[0].flowClassNow)+" | macro "+(g_fundAvail?"B":"E"),clrDimGray);
   if(InpAsEnable && g_as.loaded)
   {
      color aClr=(g_as.dispState==AS_ENTRY)?clrLime:((g_as.dispState==AS_MSS)?clrAqua:clrGold);
      string dirStr=(g_as.dispDir>0)?"BUY":((g_as.dispDir<0)?"SELL":"-");
      DashSet(ln++,StringFormat("ASIA SWEEP: %s %s | H1 %s | Asia [%s-%s] | Ent %s SL %s TP %s RR %.2f",
              g_as.StateStr(),dirStr,TrendName(g_as.h1Trend),
              g_as.asiaBuilt?Px(g_as.asiaLo):"-",g_as.asiaBuilt?Px(g_as.asiaHi):"-",
              (g_as.dispEntry>0.0)?Px(g_as.dispEntry):"-",(g_as.dispSl>0.0)?Px(g_as.dispSl):"-",
              (g_as.dispTp>0.0)?Px(g_as.dispTp):"-",g_as.dispRr),aClr);
      DashSet(ln++,StringFormat("  Reject: %s | IS(n=%d W=%.0f%% Exp=%.2fR) | OOS(n=%d W=%.0f%% Exp=%.2fR)",
              Clip(g_as.lastRejectReason,32),g_as.stIS.closed,g_as.stIS.winRate,g_as.stIS.expectancy,
              g_as.stOOS.closed,g_as.stOOS.winRate,g_as.stOOS.expectancy),clrSilver);
   }
   int tN=0,tOK=0,hN=0,hOK=0,lN=0,lOK=0;
   for(int b=0;b<10;b++)
   {
      tN+=g_eng[0].stN[b]; tOK+=g_eng[0].stOK[b];
      if(b>=7) { hN+=g_eng[0].stN[b]; hOK+=g_eng[0].stOK[b]; }
      if(b<5)  { lN+=g_eng[0].stN[b]; lOK+=g_eng[0].stOK[b]; }
   }
   DashSet(ln++,StringFormat("HIST : %d tests, reaction %.0f%% | tech>=70: %.0f%% (n=%d) | tech<50: %.0f%% (n=%d)",
           tN,(tN>0)?100.0*tOK/tN:0.0,(hN>0)?100.0*hOK/hN:0.0,hN,(lN>0)?100.0*lOK/lN:0.0,lN),clrDimGray);
   DashSet(ln++,StringFormat("PERF : init %.0f ms | new bar %.1f ms (rank %.1f, draw %.1f) | engine bar %.2f ms",
           (double)g_usInit/1000.0,(double)g_usBar/1000.0,(double)g_usRank/1000.0,(double)g_usRender/1000.0,
           (double)g_eng[0].usBar/1000.0),clrDimGray);
   DashSet(ln++,"Score = ranking, not probability. Reaction = >=1 ATR away within 6 bars (not P&L).",clrDimGray);
   int maxLen=40;
   for(int k4=0;k4<ln;k4++) maxLen=IMax(maxLen,IMin(2*GP_DASH_CHUNK,StringLen(g_dashCache[k4])));
   int bgW=(int)(maxLen*g_charW)+20;
   int bgH=ln*(InpFontSize+6)+10;
   if(bgW!=g_dashBgW || bgH!=g_dashBgH)
   {
      string bgn=g_prefix+"DBG";
      ObjectSetInteger(0,bgn,OBJPROP_XSIZE,bgW);
      ObjectSetInteger(0,bgn,OBJPROP_YSIZE,bgH);
      g_dashBgW=bgW; g_dashBgH=bgH;
   }
   for(int k3=ln;k3<g_dashShown;k3++)
   {
      ObjectDelete(0,g_prefix+"D"+IntegerToString(k3));
      ObjectDelete(0,g_prefix+"D"+IntegerToString(k3)+"b");
      g_dashCache[k3]="";
   }
   g_dashShown=ln;
}
//+------------------------------------------------------------------+
//| Trend entry drawing: H1 / M15 zones, plan lines, signal arrows   |
//+------------------------------------------------------------------+
void TrDrawZones(CEngine &e,const string tag,const int width,const bool fill,const datetime end)
{
   if(e.n<2) return;
   double px=g_tr.m5.r[g_tr.m5.n-1].close;
   for(int side=-1;side<=1;side+=2)
   {
      int picked[];
      int np=0;
      for(int s=0;s<InpTrZonesPerSide;s++)
      {
         int best=-1;
         double bd=DBL_MAX;
         for(int k=0;k<e.nz;k++)
         {
            if(e.z[k].dead || e.z[k].dir!=side || e.z[k].state==ZS_MITIGATED) continue;
            double dist=(side>0)?(px-e.z[k].top):(e.z[k].bot-px);
            if(dist<-(e.z[k].top-e.z[k].bot)) continue;
            bool overlap=false;
            for(int p=0;p<np;p++)
               if(e.z[k].bot<=e.z[picked[p]].top && e.z[k].top>=e.z[picked[p]].bot) overlap=true;
            if(!overlap && MathAbs(dist)<bd) { bd=MathAbs(dist); best=k; }
         }
         if(best<0) break;
         ArrayResize(picked,np+1,8);
         picked[np++]=best;
         color base=(side>0)?InpDemandClr:InpSupplyClr;
         bool withTrend=(side==g_tr.dir);
         color clr=withTrend?base:Mix(base,C'40,40,48',0.6);
         string nm=g_prefix+"TR_Z_"+tag+IntegerToString(side)+"_"+IntegerToString(s);
         PutRect(nm,e.z[best].originTime,e.z[best].top,end,e.z[best].bot,clr,fill && withTrend,width,
                 tag+" "+TypeName(e.z[best].type)+" "+StateName(e.z[best].state));
         PutText(nm+"T",end,(e.z[best].top+e.z[best].bot)*0.5,
                 tag+((side>0)?" DEMAND ":" SUPPLY ")+TypeName(e.z[best].type),clr,ANCHOR_LEFT);
      }
   }
}
void RenderTrend()
{
   if(InpCleanLayer) return;
   if(!InpTrEnable || !g_tr.loaded || g_tr.m5.n<2) return;
   ObjectsDeleteAll(0,g_prefix+"TR_",0,-1);
   datetime last=g_tr.m5.r[g_tr.m5.n-1].time+300;
   datetime end=(datetime)((long)last+(long)PeriodSeconds(_Period)*InpExtendBars);
   // The main zone map owns chart zone rendering when enabled.
   if(!InpShowZones)
   {
      TrDrawZones(g_tr.h1,"H1",2,InpTrFillZones,end);
      TrDrawZones(g_tr.m15,"M15",1,false,end);
   }
   for(int t=IMax(0,g_tr.nTr-30);t<g_tr.nTr;t++)
   {
      bool buy=(g_tr.tr[t].dir>0);
      string nm=g_prefix+"TR_A_"+IntegerToString(t);
      if(ObjectCreate(0,nm,OBJ_ARROW,0,g_tr.tr[t].time,g_tr.tr[t].entry))
      {
         ObjectSetInteger(0,nm,OBJPROP_ARROWCODE,buy?233:234);
         ObjectSetInteger(0,nm,OBJPROP_ANCHOR,buy?ANCHOR_TOP:ANCHOR_BOTTOM);
         ObjectSetInteger(0,nm,OBJPROP_COLOR,buy?InpBuyClr:InpSellClr);
         ObjectSetInteger(0,nm,OBJPROP_WIDTH,3);
         ObjectSetString(0,nm,OBJPROP_TOOLTIP,StringFormat("%s %s + %s score %.0f | SL %s TP %s",
                         buy?"BUY":"SELL",g_tr.tr[t].zoneTf,g_tr.tr[t].pattern,g_tr.tr[t].score,
                         Px(g_tr.tr[t].sl),Px(g_tr.tr[t].tp)));
      }
      if(!g_tr.tr[t].closed)
      {
         PutLine(g_prefix+"TR_ENT",g_tr.tr[t].time,end,g_tr.tr[t].entry,clrAqua,STYLE_SOLID,2);
         PutLine(g_prefix+"TR_SL",g_tr.tr[t].time,end,g_tr.tr[t].sl,clrTomato,STYLE_DASH,1);
         PutLine(g_prefix+"TR_TP",g_tr.tr[t].time,end,g_tr.tr[t].tp,clrLimeGreen,STYLE_DASH,1);
      }
   }
}
//+------------------------------------------------------------------+
//| CCanvas dashboard                                                |
//+------------------------------------------------------------------+
CCanvas g_cv;
bool    g_cvOn=false;
#define TRD_W 480
#define TRD_H 560
void TrText(const int x,const int y,const string s,const color c)
{
   g_cv.TextOut(x,y,s,ColorToARGB(c,255));
}
void TrRect(const int x,const int y,const int w,const int h,const color c)
{
   g_cv.FillRectangle(x,y,x+w-1,y+h-1,ColorToARGB(c,255));
}
string TrStatLine(const string tag,const STrStats &s)
{
   if(s.n==0) return tag+"  no closed signals";
   return StringFormat("%s  n=%d  win %.0f%%  exp %+.2fR  total %+.1fR  maxDD %.1fR",
                       tag,s.n,100.0*s.wins/s.n,s.sumR/s.n,s.sumR,s.maxDD);
}
void TrNearest(CEngine &e,const string tag,const int y)
{
   if(g_tr.m5.n<=0 || e.n<=0)
   {
      TrText(14,y,tag+"  waiting for synchronized history",clrGray);
      return;
   }
   int best=-1;
   double bd=DBL_MAX, px=g_tr.m5.r[g_tr.m5.n-1].close;
   for(int k=0;k<e.nz;k++)
   {
      if(e.z[k].dead || e.z[k].dir!=g_tr.dir || e.z[k].state==ZS_MITIGATED) continue;
      double dist=(g_tr.dir>0)?(px-e.z[k].top):(e.z[k].bot-px);
      if(dist<-(e.z[k].top-e.z[k].bot)) continue;
      if(MathAbs(dist)<bd) { bd=MathAbs(dist); best=k; }
   }
   if(best<0) { TrText(14,y,tag+"  no zone with the trend",clrGray); return; }
   TrText(14,y,StringFormat("%-4s %s - %s  %s  dist %s",tag,Px(e.z[best].bot),Px(e.z[best].top),
          TypeName(e.z[best].type),Px(bd)),clrGainsboro);
}
// Dashboard waiting map: exactly one nearest valid H1 Demand and one Supply.
// M5 is used only as the live reference price; zone selection remains H1-only.
void TrWaitZoneH1(const int direction,const int y)
{
   if(g_tr.m5.n<=0 || g_tr.h1.n<=0)
   {
      TrText(14,y,(direction>0?"DEMAND H1":"SUPPLY H1")+"  waiting for synchronized H1/M5 data",clrGray);
      return;
   }
   int best=-1;
   double bd=DBL_MAX;
   double px=g_tr.m5.r[g_tr.m5.n-1].close;
   for(int k=0;k<g_tr.h1.nz;k++)
   {
      if(g_tr.h1.z[k].dead || g_tr.h1.z[k].dir!=direction ||
         g_tr.h1.z[k].state==ZS_MITIGATED || g_tr.h1.z[k].touches>InpTrMaxTouches) continue;
      double dist=(direction>0)?(px-g_tr.h1.z[k].top):(g_tr.h1.z[k].bot-px);
      if(dist<0.0)
      {
         if(dist>=-(g_tr.h1.z[k].top-g_tr.h1.z[k].bot)) dist=0.0; // price is inside the zone
         else continue; // zone is beyond price, not a waiting zone in this direction
      }
      if(dist<bd) { bd=dist; best=k; }
   }
   string label=(direction>0)?"DEMAND H1":"SUPPLY H1";
   color c=(direction>0)?InpDemandClr:InpSupplyClr;
   if(best<0)
   {
      TrText(14,y,label+"  no valid waiting zone",clrGray);
      return;
   }
   TrText(14,y,StringFormat("%-10s %s - %s | %s | %s | dist %s",label,
          Px(g_tr.h1.z[best].bot),Px(g_tr.h1.z[best].top),
          TypeName(g_tr.h1.z[best].type),StateName(g_tr.h1.z[best].state),Px(bd)),c);
}
//+------------------------------------------------------------------+
//| Previous-day zones + "who is in control / where to wait"         |
//| Closed bars only. A reading of the market, not a trade signal.   |
//+------------------------------------------------------------------+
#define PD_NONE     0
#define PD_TESTING  1
#define PD_REJECTED 2
#define PD_BROKEN   3
struct SPrevDay
{
   bool     ok;
   datetime day;
   double   hi;
   double   lo;
   double   depth;
   int      hiState;
   int      loState;
};
struct SGuide
{
   bool     ok;
   int      side;       // +1 buyers, -1 sellers, 0 balanced
   int      net;        // -100..+100
   string   why;
   bool     hasZone;
   double   top;
   double   bot;
   string   src;
   double   inval;
   bool     hasTarget;
   double   target;
   double   rr;
   datetime key;        // identifies the zone for one-time alerts
};
SPrevDay g_pd;
SGuide   g_gd;

void GuideReset()
{
   g_pd.ok=false; g_pd.day=0; g_pd.hi=0.0; g_pd.lo=0.0; g_pd.depth=0.0;
   g_pd.hiState=PD_NONE; g_pd.loState=PD_NONE;
   g_gd.ok=false; g_gd.side=0; g_gd.net=0; g_gd.why=""; g_gd.hasZone=false;
   g_gd.top=0.0; g_gd.bot=0.0; g_gd.src=""; g_gd.inval=0.0; g_gd.hasTarget=false;
   g_gd.target=0.0; g_gd.rr=0.0; g_gd.key=0;
}
// dir=+1 studies the previous high, dir=-1 the previous low.
// The latest event wins: acceptance beyond (InpAcceptBars closes) or rejection back inside.
int PdState(const MqlRates &a[],const int n,const double level,const int dir,const double depth)
{
   int beyond=0;
   bool pierced=false,touched=false,broken=false;
   for(int k=0;k<n;k++)
   {
      double ext=(dir>0)?a[k].high:a[k].low;
      if(dir*(ext-(level-dir*depth))>=0.0) touched=true;
      if(dir*(ext-level)>0.0) pierced=true;
      if(dir*(a[k].close-level)>0.0) beyond++;
      else beyond=0;
      if(beyond>=InpAcceptBars) broken=true;
      // a broken level is only given back after a close past the whole zone
      if(broken && dir*(a[k].close-(level-dir*depth))<0.0) broken=false;
   }
   if(broken) return PD_BROKEN;
   if(pierced && n>0 && dir*(a[n-1].close-level)<=0.0) return PD_REJECTED;
   if(touched) return PD_TESTING;
   return PD_NONE;
}
string PdStateName(const int s)
{
   if(s==PD_TESTING)  return "testing";
   if(s==PD_REJECTED) return "swept & rejected";
   if(s==PD_BROKEN)   return "broken";
   return "untouched";
}
void UpdatePrevDay()
{
   g_pd.ok=false;
   MqlRates d[];
   ArraySetAsSeries(d,false);
   int nd=CopyRates(_Symbol,PERIOD_D1,1,10,d);
   if(nd<1 || g_tr.h1.n<1) return;
   int pick=-1;
   for(int k=nd-1;k>=0;k--)
   {
      MqlDateTime t;
      TimeToStruct(d[k].time,t);
      if(t.day_of_week!=0 && t.day_of_week!=6) { pick=k; break; }   // skip weekend stubs
   }
   if(pick<0) return;
   datetime today=iTime(_Symbol,PERIOD_D1,0);
   datetime form=iTime(_Symbol,PERIOD_M5,0);
   if(today<=0 || form<=0) return;
   g_pd.day=d[pick].time;
   g_pd.hi=d[pick].high;
   g_pd.lo=d[pick].low;
   double range=g_pd.hi-g_pd.lo;
   g_pd.depth=MathMin(InpPdZoneAtr*g_tr.h1.atr[g_tr.h1.n-1],0.25*range);
   if(g_pd.depth<=0.0) return;
   MqlRates a[];
   ArraySetAsSeries(a,false);
   int n=(form>today)?CopyRates(_Symbol,PERIOD_M5,today,form-1,a):0;
   if(n<0) n=0;
   g_pd.hiState=PdState(a,n,g_pd.hi,+1,g_pd.depth);
   g_pd.loState=PdState(a,n,g_pd.lo,-1,g_pd.depth);
   g_pd.ok=true;
}
void GuideVote(const int v,const int weight,const string name)
{
   if(v==0) return;
   g_gd.net+=(v>0)?weight:-weight;
   g_gd.why+=name+((v>0)?"+ ":"- ");
}
// Keep the zone nearest to price on the waiting side (below for buyers, above for sellers).
void GuideOffer(const double top,const double bot,const string src,const datetime key,const double px)
{
   int d=g_gd.side;
   double nearEdge=(d>0)?top:bot, farEdge=(d>0)?bot:top;
   if(d*(px-farEdge)<0.0) return;                      // price already through it
   double dist=MathMax(0.0,d*(px-nearEdge));
   if(g_gd.hasZone)
   {
      double cur=MathMax(0.0,d*(px-((d>0)?g_gd.top:g_gd.bot)));
      if(dist>=cur) return;
   }
   g_gd.hasZone=true; g_gd.top=top; g_gd.bot=bot; g_gd.src=src; g_gd.key=key;
}
void GuideTarget(const double edge,const double entry)
{
   int d=g_gd.side;
   if(d*(edge-entry)<=0.0) return;
   if(g_gd.hasTarget && d*(edge-g_gd.target)>=0.0) return;
   g_gd.hasTarget=true; g_gd.target=edge;
}
void UpdateGuide()
{
   if(!InpTrEnable || !g_tr.loaded || g_tr.m5.n<30 || g_tr.h1.n<1 || g_tr.m15.n<1) return;
   if(InpPdShow || InpGuide) UpdatePrevDay();
   if(!InpGuide) return;
   int i=g_tr.m5.n-1;
   double px=g_tr.m5.r[i].close, a=g_tr.m5.atr[i];
   g_gd.ok=false; g_gd.side=0; g_gd.net=0; g_gd.why=""; g_gd.hasZone=false;
   g_gd.hasTarget=false; g_gd.target=0.0; g_gd.rr=0.0; g_gd.inval=0.0; g_gd.src=""; g_gd.key=0;
   if(a<=0.0) return;
   // --- who is in control: weights add up to 100
   GuideVote(g_tr.h1.trend,25,"H1struct");
   GuideVote(g_tr.h1.mjTrend,15,"H1major");
   GuideVote((g_tr.emaF>g_tr.emaS)?1:((g_tr.emaF<g_tr.emaS)?-1:0),15,"H1ema");
   GuideVote(g_tr.m15.trend,15,"M15struct");
   int pdv=0;
   if(g_pd.ok)
   {
      if(g_pd.hiState==PD_BROKEN || g_pd.loState==PD_REJECTED) pdv=1;
      if(g_pd.loState==PD_BROKEN || g_pd.hiState==PD_REJECTED) pdv=(pdv>0)?0:-1;
   }
   GuideVote(pdv,15,"PrevDay");
   // tick-volume weighted candle pressure over 2 hours (a proxy, NOT order flow)
   double num=0.0,den=0.0;
   for(int k=i-23;k<=i;k++)
   {
      double rg=g_tr.m5.r[k].high-g_tr.m5.r[k].low;
      if(rg<=0.0) continue;
      double v=(double)g_tr.m5.r[k].tick_volume;
      num+=v*(g_tr.m5.r[k].close-g_tr.m5.r[k].open)/rg;
      den+=v;
   }
   double pr=(den>0.0)?num/den:0.0;
   GuideVote((pr>0.10)?1:((pr<-0.10)?-1:0),15,"Pressure");
   g_gd.ok=true;
   if(g_gd.net>=InpGuideMin)       g_gd.side=1;
   else if(g_gd.net<=-InpGuideMin) g_gd.side=-1;
   else return;
   int d=g_gd.side;
   // --- where to wait: nearest H1/M15 zone or previous-day level on that side
   for(int k=0;k<g_tr.h1.nz;k++)
   {
      if(g_tr.h1.z[k].dead || g_tr.h1.z[k].dir!=d || g_tr.h1.z[k].state==ZS_MITIGATED) continue;
      if(g_tr.h1.z[k].touches>InpTrMaxTouches) continue;
      GuideOffer(g_tr.h1.z[k].top,g_tr.h1.z[k].bot,"H1 "+TypeName(g_tr.h1.z[k].type),g_tr.h1.z[k].originTime,px);
   }
   for(int k=0;k<g_tr.m15.nz;k++)
   {
      if(g_tr.m15.z[k].dead || g_tr.m15.z[k].dir!=d || g_tr.m15.z[k].state==ZS_MITIGATED) continue;
      if(g_tr.m15.z[k].touches>InpTrMaxTouches) continue;
      GuideOffer(g_tr.m15.z[k].top,g_tr.m15.z[k].bot,"M15 "+TypeName(g_tr.m15.z[k].type),g_tr.m15.z[k].originTime,px);
   }
   if(g_pd.ok)
   {
      // buyers wait at yesterday's low, or at yesterday's high once it has broken (retest)
      if(d>0)
      {
         if(g_pd.loState!=PD_BROKEN) GuideOffer(g_pd.lo+g_pd.depth,g_pd.lo,"prev-day LOW",g_pd.day+1,px);
         if(g_pd.hiState==PD_BROKEN) GuideOffer(g_pd.hi,g_pd.hi-g_pd.depth,"prev-day HIGH retest",g_pd.day+2,px);
      }
      else
      {
         if(g_pd.hiState!=PD_BROKEN) GuideOffer(g_pd.hi,g_pd.hi-g_pd.depth,"prev-day HIGH",g_pd.day+3,px);
         if(g_pd.loState==PD_BROKEN) GuideOffer(g_pd.lo+g_pd.depth,g_pd.lo,"prev-day LOW retest",g_pd.day+4,px);
      }
   }
   if(!g_gd.hasZone) return;
   double entry=(d>0)?g_gd.top:g_gd.bot;
   g_gd.inval=(d>0)?(g_gd.bot-InpTrSlBufAtr*a):(g_gd.top+InpTrSlBufAtr*a);
   // --- first obstacle: opposing zone, H1 swing or previous-day level
   for(int k=0;k<g_tr.h1.nz;k++)
      if(!g_tr.h1.z[k].dead && g_tr.h1.z[k].dir==-d && g_tr.h1.z[k].state!=ZS_MITIGATED)
         GuideTarget((d>0)?g_tr.h1.z[k].bot:g_tr.h1.z[k].top,entry);
   for(int k=0;k<g_tr.m15.nz;k++)
      if(!g_tr.m15.z[k].dead && g_tr.m15.z[k].dir==-d && g_tr.m15.z[k].state!=ZS_MITIGATED)
         GuideTarget((d>0)?g_tr.m15.z[k].bot:g_tr.m15.z[k].top,entry);
   double sw=(d>0)?g_tr.h1.swHi:g_tr.h1.swLo;
   if(sw>0.0) GuideTarget(sw,entry);
   if(g_pd.ok) GuideTarget((d>0)?g_pd.hi:g_pd.lo,entry);
   double risk=MathAbs(entry-g_gd.inval);
   if(g_gd.hasTarget && risk>0.0) g_gd.rr=MathAbs(g_gd.target-entry)/risk;
}
void RenderGuide()
{
   if(InpCleanLayer) return;
   ObjectsDeleteAll(0,g_prefix+"GD_",0,-1);
   if(!InpTrEnable || !g_tr.loaded || g_tr.m5.n<2) return;
   datetime last=g_tr.m5.r[g_tr.m5.n-1].time+300;
   datetime end=(datetime)((long)last+(long)PeriodSeconds(_Period)*InpExtendBars);
   datetime today=iTime(_Symbol,PERIOD_D1,0);
   if(InpPdShow && g_pd.ok && today>0)
   {
      PutRect(g_prefix+"GD_PDH",today,g_pd.hi,end,g_pd.hi-g_pd.depth,C'150,90,30',false,2,
              "Previous day HIGH zone: "+PdStateName(g_pd.hiState));
      PutRect(g_prefix+"GD_PDL",today,g_pd.lo+g_pd.depth,end,g_pd.lo,C'30,100,160',false,2,
              "Previous day LOW zone: "+PdStateName(g_pd.loState));
      PutText(g_prefix+"GD_PDHT",today,g_pd.hi,"PREV HIGH "+Px(g_pd.hi)+" | "+PdStateName(g_pd.hiState),
              clrOrange,ANCHOR_LEFT_LOWER);
      PutText(g_prefix+"GD_PDLT",today,g_pd.lo,"PREV LOW "+Px(g_pd.lo)+" | "+PdStateName(g_pd.loState),
              clrDodgerBlue,ANCHOR_LEFT_UPPER);
   }
   if(InpGuide && g_gd.ok && g_gd.hasZone)
   {
      color c=(g_gd.side>0)?InpBuyClr:InpSellClr;
      PutRect(g_prefix+"GD_WAIT",last,g_gd.top,end,g_gd.bot,c,false,3,"Waiting zone: "+g_gd.src);
      PutText(g_prefix+"GD_WAITT",end,(g_gd.top+g_gd.bot)*0.5,
              ((g_gd.side>0)?"WAIT BUY ":"WAIT SELL ")+g_gd.src,c,ANCHOR_LEFT);
      PutLine(g_prefix+"GD_INV",last,end,g_gd.inval,clrTomato,STYLE_DOT,1);
   }
}
void GuidePanel(const int y)
{
   TrRect(12,y,TRD_W-24,1,C'60,64,80');
   if(!InpGuide) return;
   TrText(14,y+8,"WHO IS IN CONTROL (closed bars, not a signal)",clrGold);
   if(!g_gd.ok) { TrText(14,y+24,"waiting for data",clrGray); return; }
   color c=(g_gd.side>0)?InpBuyClr:((g_gd.side<0)?InpSellClr:clrSilver);
   TrText(14,y+24,StringFormat("%s   net %+d / 100",(g_gd.side>0)?"BUYERS":((g_gd.side<0)?"SELLERS":"BALANCED"),g_gd.net),c);
   TrText(14,y+40,g_gd.why,clrGray);
   if(g_pd.ok)
      TrText(14,y+58,StringFormat("prev H %s (%s)  L %s (%s)",Px(g_pd.hi),PdStateName(g_pd.hiState),
             Px(g_pd.lo),PdStateName(g_pd.loState)),clrSilver);
   if(g_gd.side==0) { TrText(14,y+80,"no side: stand aside",clrSilver); return; }
   if(!g_gd.hasZone) { TrText(14,y+80,"no usable zone on that side: do not chase",clrSilver); return; }
   TrText(14,y+80,StringFormat("WAIT %s at %s - %s  (%s)",(g_gd.side>0)?"BUY":"SELL",Px(g_gd.bot),Px(g_gd.top),g_gd.src),c);
   TrText(14,y+96,"invalid beyond "+Px(g_gd.inval)+(g_gd.hasTarget?
          StringFormat("   first target %s (%.1fR)",Px(g_gd.target),g_gd.rr):"   no obstacle found"),clrSilver);
   if(g_gd.hasTarget && g_gd.rr<InpTrMinRR)
      TrText(14,y+112,StringFormat("room is under %.1fR: poor location",InpTrMinRR),clrOrange);
   else
      TrText(14,y+112,"then need M5 trigger: break + engulf / pin / displacement",clrSilver);
}
void RenderTrendDash()
{
   if(InpCleanLayer) return;
   if(!InpTrEnable || !InpTrDash) return;
   if(!g_cvOn)
   {
      if(!g_cv.CreateBitmapLabel(0,0,g_prefix+"CV",InpDashX+(InpDashboard?TRD_W+12:0),InpDashY,TRD_W,TRD_H,
                                 COLOR_FORMAT_ARGB_NORMALIZE)) return;
      g_cvOn=true;
   }
   g_cv.Erase(ColorToARGB(C'16,18,26',240));
   g_cv.FontSet("Consolas",14);
   TrRect(0,0,TRD_W,26,C'30,34,48');
   TrText(12,6,"GoldPOI "+_Symbol+"  |  HTF CONTEXT > H1 WAIT > LTF CONFIRM",clrGold);
   if(!g_tr.loaded)
   {
      TrText(14,40,"loading M5 / M15 / H1 history...",clrSilver);
      g_cv.Update();
      return;
   }
   color tc=(g_tr.dir>0)?C'24,120,80':((g_tr.dir<0)?C'150,45,45':C'80,80,90');
   TrRect(12,34,150,30,tc);
   TrText(22,42,(g_tr.dir>0)?"H1: BULLISH":((g_tr.dir<0)?"H1: BEARISH":"H1: NO TREND"),clrWhite);
   TrText(174,35,StringFormat("ADX %.0f (min %.0f)",g_tr.adx,InpTrAdxMin),clrSilver);
   TrText(174,50,StringFormat("EMA%d %s EMA%d | structure %s",InpTrEmaFast,
          (g_tr.emaF>g_tr.emaS)?">":"<",InpTrEmaSlow,TrendName(g_tr.h1.trend)),clrSilver);
   // HTF context: the configured H4 and D1 engines are read from closed-bar state.
   string h4Text=(g_eng[3].loaded && g_eng[3].n>0)?TrendName(g_eng[3].trend):"DATA WAIT";
   string d1Text=(g_eng[4].loaded && g_eng[4].n>0)?TrendName(g_eng[4].trend):"DATA WAIT";
   TrText(14,74,"HTF BIAS  |  "+TfName(g_eng[4].tf)+" "+d1Text+"  /  "+TfName(g_eng[3].tf)+" "+h4Text,clrAqua);
   TrText(14,90,"H1 FILTER | "+TrendName(g_tr.h1.trend)+"  |  EMA/ADX "+((g_tr.dir>0)?"BULLISH":((g_tr.dir<0)?"BEARISH":"NOT ALIGNED")),clrSilver);
   TrText(14,108,"LTF CONFIRMATION  |  M15 "+TrendName(g_tr.m15.trend)+"  /  M5 "+TrendName(g_tr.m5.trend),clrAqua);
   TrText(14,124,"STATE: "+g_tr.phase+"  |  last reject: "+g_tr.reject,clrGray);
   TrText(14,148,"MAIN WAITING ZONES  |  H1 ONLY",clrGold);
   TrWaitZoneH1(1,166);   // one primary Demand zone
   TrWaitZoneH1(-1,184);  // one primary Supply zone
   TrText(14,204,"LAST SIGNAL",clrGold);
   if(g_tr.nTr==0) TrText(14,220,"none on loaded history",clrGray);
   else
   {
      int t=g_tr.nTr-1;
      color sc=(g_tr.tr[t].dir>0)?InpBuyClr:InpSellClr;
      TrText(14,220,StringFormat("%s  %s  %s+%s  %s",(g_tr.tr[t].dir>0)?"BUY":"SELL",
             TimeToString(g_tr.tr[t].time,TIME_DATE|TIME_MINUTES),g_tr.tr[t].zoneTf,g_tr.tr[t].pattern,
             g_tr.tr[t].closed?((g_tr.tr[t].rResult>0)?"WIN":"LOSS"):"OPEN"),sc);
      TrText(14,236,StringFormat("entry %s  SL %s  TP %s  RR %.1f",Px(g_tr.tr[t].entry),
             Px(g_tr.tr[t].sl),Px(g_tr.tr[t].tp),g_tr.tr[t].rr),clrGainsboro);
      TrRect(14,254,200,8,C'50,50,60');
      TrRect(14,254,(int)(2.0*Bound(g_tr.tr[t].score,0.0,100.0)),8,sc);
      TrText(224,250,StringFormat("score %.0f/100",g_tr.tr[t].score),clrSilver);
   }
   TrText(14,274,"HISTORY TEST (spread in, no slippage)",clrGold);
   TrText(14,290,TrStatLine("IS ",g_tr.stIS),clrSilver);
   TrText(14,306,TrStatLine("OOS",g_tr.stOOS),clrWhite);
   if(g_tr.stOOS.n<30) TrText(14,322,"sample too small to trust (OOS < 30)",clrOrange);
   TrRect(12,342,TRD_W-24,1,C'60,64,80');
   string sc0=(g_sc.state==SCN_BUY)?"BUY":((g_sc.state==SCN_SELL)?"SELL":((g_sc.state==SCN_WATCH)?"WATCH":"NONE"));
   TrText(14,350,"Zone engine: "+sc0+((g_sc.state!=SCN_NONE)?StringFormat("  score %.0f",g_sc.score):""),clrSilver);
   TrText(14,366,"Asia sweep: "+((InpAsEnable && g_as.loaded)?g_as.StateStr():"off"),clrSilver);
   TrText(14,382,g_newsWindow?"USD NEWS WINDOW - no new signals":((MacroEnabled() && g_usdOK)?"news filter: clear":"news filter: NOT AVAILABLE - check the calendar yourself"),
          g_newsWindow?clrOrange:clrGray);
   GuidePanel(402);
   g_cv.Update();
}
//+------------------------------------------------------------------+
//| Alerts (notification only)                                        |
//+------------------------------------------------------------------+
bool AlreadySent(const string key)
{
   int n=ArraySize(g_alertKeys);
   for(int i=0;i<n;i++) if(g_alertKeys[i]==key) return true;
   if(n<GP_ALERT_KEYS)
   {
      if(ArrayResize(g_alertKeys,n+1,32)>=0) g_alertKeys[n]=key;
   }
   else
   {
      g_alertKeys[g_alertHead]=key;
      g_alertHead=(g_alertHead+1)%GP_ALERT_KEYS;
   }
   return false;
}
void SendAlert(const string msg)
{
   Alert(msg);
   if(InpPush) SendNotification(msg);
}
void GuideAlert(const double bid)
{
   if(!InpGuide || !InpGuideAlerts || !g_gd.ok || !g_gd.hasZone) return;
   if(InpPauseAlertsNews && g_newsWindow) return;
   if(bid<g_gd.bot || bid>g_gd.top) return;
   // M15 zones are too frequent to alert on; H1 zones and previous-day levels only
   if(StringSubstr(g_gd.src,0,3)=="M15" || (g_gd.hasTarget && g_gd.rr<InpTrMinRR)) return;
   static datetime lastSent=0;
   datetime now=TimeTradeServer();
   if(lastSent>0 && now>=lastSent && now-lastSent<3600) return;
   string key=StringFormat("GD|%d|%I64d",g_gd.side,(long)g_gd.key);
   if(AlreadySent(key)) return;
   lastSent=now;
   SendAlert(StringFormat("%s price in %s waiting zone (%s) %s-%s | wait for M5 trigger | invalid %s",
             _Symbol,(g_gd.side>0)?"BUY":"SELL",g_gd.src,Px(g_gd.bot),Px(g_gd.top),Px(g_gd.inval)));
}
// A scenario can only be announced while the market data that produced it is
// still current. After a weekend, a holiday or a long disconnect the newest
// closed bar is old, but the zone/confirmation logic measures freshness in
// bars; without this gate the first check after the gap would announce a
// scenario that belongs to Friday.
bool AlertDataFresh()
{
   int i=g_eng[0].n-1;
   if(i<1) return false;
   int ps=g_eng[0].ps;
   if(ps<=0) return true;
   datetime now=TimeTradeServer();
   datetime lastBar=g_eng[0].r[i].time;
   if(now<=0 || lastBar<=0) return true;
   if(now<lastBar) return true;                    // server clock slightly behind
   return (now-lastBar)<=(datetime)(2*ps+60);
}
void CheckAlerts(const double bid)
{
   if(!g_ready) return;
   if(g_as.pendingAlert)
   {
      if(InpAsAlerts && !(InpPauseAlertsNews && g_newsWindow))
      {
         if(!AlreadySent(g_as.pendingAlertKey)) SendAlert(g_as.pendingAlertMsg);
      }
      g_as.pendingAlert=false;
   }
   if(g_tr.pendingAlert)
   {
      if(!(InpPauseAlertsNews && g_newsWindow) && !AlreadySent(g_tr.alertKey)) SendAlert(g_tr.alertMsg);
      g_tr.pendingAlert=false;
   }
   GuideAlert(bid);
   if(!InpAlerts) return;
   if(InpPauseAlertsNews && g_newsWindow) return;
   if(!AlertDataFresh()) return;                   // no catch-up announcements
   int i=g_eng[0].n-1;
   if(i<10) return;
   if(g_sc.state==SCN_BUY || g_sc.state==SCN_SELL)
   {
      string key=StringFormat("S|%d|%I64d|%s|%d",g_sc.state,(long)g_sc.originTime,g_sc.kind,g_sc.touches);
      if(!AlreadySent(key))
         SendAlert(StringFormat("%s %s scenario [%s-%s] score %.0f conf %d data %s | invalidation %s",
                   _Symbol,(g_sc.state==SCN_BUY)?"BUY":"SELL",Px(g_sc.bot),Px(g_sc.top),
                   g_sc.score,g_sc.conf,DqName(g_sc.dq),Px(g_sc.inval)));
   }
   for(int k=0;k<g_nMap;k++)
   {
      if(g_map[k].score<InpZoneAlertScore) continue;
      if(bid<g_map[k].bot || bid>g_map[k].top) continue;
      string key2=StringFormat("Z|%d|%I64d|%d|%d|%d",g_map[k].eng,(long)g_map[k].t0,g_map[k].type,g_map[k].dir,g_map[k].touches);
      if(AlreadySent(key2)) continue;
      SendAlert(StringFormat("%s price inside %s %s %s [%s-%s] strength %.0f state %s",
                _Symbol,TfName(g_eng[g_map[k].eng].tf),(g_map[k].dir>0)?"DEMAND":"SUPPLY",
                TypeName(g_map[k].type),Px(g_map[k].bot),Px(g_map[k].top),g_map[k].score,
                StateName(g_map[k].state)));
   }
}
//+------------------------------------------------------------------+
//| Statistics printout (Experts journal)                             |
//+------------------------------------------------------------------+
void PrintStats()
{
   Print("GoldPOI v5 | zone-touch outcomes on loaded history (reaction = >=",DoubleToString(InpReactAtr,1),
         " ATR within ",InpReactWindow," bars; not trade P&L; spread/slippage not modelled)");
   Print("tech-bucket | tests | reaction% | avg MFE(ATR) | avg MAE(ATR) | avg bars-to-react");
   for(int b=0;b<10;b++)
   {
      int nn=g_eng[0].stN[b];
      if(nn==0) continue;
      Print(StringFormat("%3d-%3d      | %5d | %8.1f | %12.2f | %12.2f | %8.1f",b*10,b*10+9,nn,
            100.0*g_eng[0].stOK[b]/nn,g_eng[0].stMFE[b]/nn,g_eng[0].stMAE[b]/nn,
            (g_eng[0].stOK[b]>0)?g_eng[0].stTTR[b]/g_eng[0].stOK[b]:0.0));
   }
   for(int r=1;r<9;r++)
      if(g_eng[0].rgN[r]>0)
         Print(StringFormat("regime %-12s | %5d tests | reaction %.1f%%",RegimeName(r),g_eng[0].rgN[r],
               100.0*g_eng[0].rgOK[r]/g_eng[0].rgN[r]));
   for(int s=0;s<4;s++)
      if(g_eng[0].ssN[s]>0)
         Print(StringFormat("session %-9s | %5d tests | reaction %.1f%%",SessionName(s),g_eng[0].ssN[s],
               100.0*g_eng[0].ssOK[s]/g_eng[0].ssN[s]));
   // v7 phase 5: the same outcome, split the three ways that were missing
   int tyTot=0,tyOK=0;
   for(int t=0;t<8;t++) { tyTot+=g_eng[0].stTyN[t]; tyOK+=g_eng[0].stTyOK[t]; }
   if(tyTot>0)
   {
      Print("setup type     | tests | continuation%");
      for(int t2=0;t2<8;t2++)
         if(g_eng[0].stTyN[t2]>0)
            Print(StringFormat("  %-12s | %5d | %8.1f",SetupTypeName(t2),g_eng[0].stTyN[t2],
                  100.0*g_eng[0].stTyOK[t2]/(double)g_eng[0].stTyN[t2]));
   }
   Print("timeframe | tests | continuation%");
   for(int e3=0;e3<GP_ENG;e3++)
   {
      if(!g_eng[e3].on) continue;
      int nT=0,nO=0;
      for(int b2=0;b2<10;b2++) { nT+=g_eng[e3].stN[b2]; nO+=g_eng[e3].stOK[b2]; }
      if(nT>0)
         Print(StringFormat("  %-4s    | %5d | %8.1f",TfName(g_eng[e3].tf),nT,100.0*nO/(double)nT));
   }
   {
      int iN=0,iOK=0,oN=0,oOK=0;
      for(int b3=0;b3<10;b3++)
      {
         int o=g_eng[0].stOiN[b3];
         oN+=o; oOK+=g_eng[0].stOiOK[b3];
         iN+=g_eng[0].stN[b3]-o; iOK+=g_eng[0].stOK[b3]-g_eng[0].stOiOK[b3];
      }
      Print(StringFormat("sample | in-sample %d tests %.1f%% | out-of-sample %d tests %.1f%% (cutoff %s)",
            iN,(iN>0)?100.0*iOK/(double)iN:0.0,oN,(oN>0)?100.0*oOK/(double)oN:0.0,
            (g_eng[0].oosT>0)?TimeToString(g_eng[0].oosT,TIME_DATE|TIME_MINUTES):"n/a"));
   }
   for(int e=0;e<GP_ENG;e++)
      Print(StringFormat("engine %d %s | on=%s loaded=%s bars=%d zones=%d events=%d",e,TfName(g_eng[e].tf),
            g_eng[e].on?"yes":"no",g_eng[e].loaded?"yes":"no",g_eng[e].n,g_eng[e].nz,g_eng[e].nev));
   if(InpAsEnable && g_as.loaded) g_as.PrintReport();
}
//+------------------------------------------------------------------+
//| ============== v6 CLEAN LAYER: TOP-2 PER TIMEFRAME ============== |
//| Presentation contract (fixes the v5 clutter):                    |
//|   * at most InpPickPerTf zones per timeframe, ranked by P         |
//|   * borders only, no filled rectangles over the candles           |
//|   * one pixel column per timeframe on the right ("rail"); chip    |
//|     positions are resolved in PIXEL space, so two labels can      |
//|     never land on top of each other                               |
//|   * one compact panel: top-2 per TF + one actionable plan         |
//| Nothing here changes the analysis engines; it only decides what   |
//| deserves to be on the chart and how it is placed.                 |
//+------------------------------------------------------------------+
const color CP_BG     = C'16,18,24';    // panel background
const color CP_CHIP   = C'24,27,38';    // rail chip background
const color CP_BORDER = C'56,64,84';
const color CP_TXT    = C'201,209,217';
const color CP_DIM    = C'139,148,158';
const color CP_DEM    = C'46,204,113';
const color CP_SUP    = C'235,87,87';
const color CP_GOLD   = C'240,192,0';
const color CP_CYA    = C'88,196,221';
#define CP_ROWS    24
#define CP_SLOTS   3

struct SPick
{
   int      eng;
   int      k;
   int      dir;
   int      type;
   int      state;
   int      rank;
   double   top;
   double   bot;
   double   prob;      // P: confluence weight 0..100 (heuristic, see docs)
   double   q;         // ordering key = P with a distance penalty
   double   distAtr;   // distance from price to the near edge, in TF ATR
   double   sl;
   double   tp;
   double   rr;
   int      touches;
   int      reactions;
   int      conf;
   int      mergedCnt;
   bool     valid;
   datetime t0;
   long     id;
};

SPick    g_pick[];
int      g_pickCount[GP_ENG];
int      g_focusEng=-1;
double   g_biasVal=0.0;
int      g_drawnPicks=0;
int      g_drawnSk=0;
int      g_drawnLv=0;
int      g_railChips=0;
int      g_railNeedPx=0;          // widest chip measured on the previous frame
int      g_cpPanelRight=0;        // right edge of the clean panel (rail stays clear)
int      g_railLeftDrawn=0;       // leftmost x actually used by the rail (0 = none)
string   g_cpCache[CP_ROWS];      // what is actually drawn (fitted to the budget)
string   g_cpRaw[CP_ROWS];        // the logical row, before fitting
string   g_cpDrawn[CP_ROWS];      // last text pushed into the OBJ_LABEL (skip identical)
int      g_cpWpx[CP_ROWS];        // measured pixel width of g_cpCache
color    g_cpClr[CP_ROWS];
int      g_cpShown=0;
int      g_cpBudget=0;            // available pixels for one row
double   g_cpCharW=0.0;
ulong    g_usPick=0;

string Pz(const double v) { return DoubleToString(v,1); }
string SideTag(const int dir) { return (dir>0)?"D":"S"; }
string PadR(const string s,const int n)
{
   string r=s;
   while(StringLen(r)<n) r+=" ";
   return r;
}
string StateShort(const int s)
{
   if(s==ZS_DETECTED)    return "NEW";
   if(s==ZS_ACTIVE)      return "ACT";
   if(s==ZS_APPROACHING) return "NEAR";
   if(s==ZS_TOUCHED)     return "TEST";
   if(s==ZS_REACTING)    return "REACT";
   return "-";
}
// OBJ_LABEL takes OBJPROP_FONTSIZE in points, so the measuring font must use
// the same convention (positive = 1/10 point). With the pixel convention the
// estimate came out ~25% narrow on a scaled display, which is how a fitted row
// could still be cut by the panel edge. InpCleanCharW remains as a manual
// calibration for setups where the terminal font differs from the measured one.
void CleanMetrics()
{
   g_cpCharW=0.0;
   if(InpCleanCharW>0.0)
   {
      g_cpCharW=Bound(InpCleanCharW,2.0,40.0);
      return;
   }
   // OBJ_LABEL draws FONTSIZE in points; Consolas advances ~0.55 em, which is
   // ~0.73 x the size in device pixels at 96 dpi. TextGetSize() would be exact
   // but its result depends on the TextSetFont unit convention (1/10 point vs
   // pixel), and a wrong convention made the measured advance ~7x too wide:
   // the panel then thought it had 25 characters when it had 150. The measured
   // value is only accepted inside a sane band, otherwise the estimate is used.
   double est=Bound(0.78*(double)InpCleanFont,3.0,26.0);
   if(TextSetFont("Consolas",10*InpCleanFont,0,0))
   {
      uint w=0,h=0;
      if(TextGetSize("MMMMMMMMMMMMMMMMMMMM",w,h) && w>0)
      {
         double m=(double)w/20.0;
         if(m>=0.5*est && m<=2.0*est) { g_cpCharW=m; return; }
      }
   }
   g_cpCharW=est;
}
//--- text measurement and fitting ------------------------------------+
// OBJ_LABEL does not wrap: a row wider than the panel is cut by the
// terminal, which is exactly what the v6.00 panel did on a scaled
// display. Rows are therefore measured with the same font that is drawn
// and shortened to the available pixel budget before they are stored.
int CleanTextPx(const string s)
{
   // one convention for panel rows, rail chips and the background: the char
   // advance calibrated in CleanMetrics(), never a second font measurement
   return (int)MathRound((double)StringLen(s)*g_cpCharW);
}
string CleanFit(const string s,const int maxPx)
{
   if(maxPx<=24 || StringLen(s)==0) return s;
   if(CleanTextPx(s)<=maxPx) return s;
   int lo=0,hi=StringLen(s);
   while(lo<hi)
   {
      int mid=(lo+hi+1)/2;
      if(CleanTextPx(StringSubstr(s,0,mid)+"..")<=maxPx) lo=mid; else hi=mid-1;
   }
   int n=lo;
   for(int k=n;k>(n*2)/3 && k>0;k--)
      if(StringGetCharacter(s,k-1)==' ') { n=k; break; }
   return StringSubstr(s,0,n)+"..";
}
//--- empirical calibration: own zone-touch history per tech bucket ----+
// Returns -1 when the bucket sample is too small to be used.
double PickHistRate(CEngine &e,const double tech)
{
   int b=IMin(9,IMax(0,(int)(Bound(tech,0.0,99.9)/10.0)));
   int n=e.stN[b];
   if(n<InpHistMinN) return -1.0;
   return 100.0*(double)e.stOK[b]/(double)n;
}
int PickHistN(CEngine &e,const double tech)
{
   int b=IMin(9,IMax(0,(int)(Bound(tech,0.0,99.9)/10.0)));
   return e.stN[b];
}
// P = weighted confluence of the intrinsic groups + HTF alignment +
// freshness, penalised by mitigation and by failed tests, then blended
// with the engine's own observed reaction rate when the sample allows.
double ZoneProb(CEngine &e,const SZone &z)
{
   double ts=(z.g[GP_G_STRUCT]>=0.0)?z.g[GP_G_STRUCT]:0.50;
   double tb=(z.g[GP_G_BEHAV]>=0.0)?z.g[GP_G_BEHAV]:0.50;
   double tl=(z.g[GP_G_LIQ]>=0.0)?z.g[GP_G_LIQ]:0.50;
   double tm=ScoreMTF(z);
   if(tm<0.0) tm=0.50;
   int i=e.n-1;
   double tf=1.0-Bound((double)(i-z.bornBar)/(double)MathMax(1,e.lifeBars),0.0,1.0);
   double raw=0.40*ts+0.27*tb+0.13*tl+0.12*tm+0.08*tf;
   if(z.mit>0.0) raw*=(1.0-0.55*Bound(z.mit,0.0,1.0));
   int tests=z.touches+z.failed;
   if(tests>0) raw*=(1.0-0.20*Bound((double)z.failed/(double)tests,0.0,1.0));
   double p=Bound(100.0*(raw-0.18)/0.62,1.0,99.0);
   double hr=PickHistRate(e,z.tech);
   if(hr>=0.0 && InpHistBlend>0.0) p=Bound((1.0-InpHistBlend)*p+InpHistBlend*hr,1.0,99.0);
   return p;
}
// Nearest opposite edge above/below a zone = the room to the first
// structure that can stop the trade. Used for the RR column only.
bool RoomTarget(const int dir,const double from,double &tgt)
{
   tgt=0.0;
   bool found=false;
   double best=0.0;
   for(int e=0;e<GP_ENG;e++)
   {
      for(int r=0;r<g_pickCount[e];r++)
      {
         int idx=e*CP_SLOTS+r;
         if(!g_pick[idx].valid) continue;
         if(g_pick[idx].dir==dir) continue;
         double edge=(dir>0)?g_pick[idx].bot:g_pick[idx].top;
         double d=(dir>0)?(edge-from):(from-edge);
         if(d<=0.0) continue;
         if(!found || d<best) { best=d; tgt=edge; found=true; }
      }
   }
   return found;
}
// One place that decides whether a timeframe participates in the ranking.
// The panel and the rail both use it, so the dashboard can never show a
// row for a timeframe the ranking skipped.
bool PickEnabled(const int e)
{
   if(e<0 || e>=GP_ENG) return false;
   if(!g_eng[e].on || g_eng[e].n<80) return false;
   if(e>0 && !InpShowHtfZones) return false;
   return true;
}
int FocusEngine()
{
   int ps=PeriodSeconds(InpPickFocusTf);
   for(int e=0;e<GP_ENG;e++)
      if(g_eng[e].on && g_eng[e].ps==ps && g_pickCount[e]>0) return e;
   for(int e=0;e<GP_ENG;e++)
      if(g_eng[e].on && g_eng[e].ps==ps) return e;
   for(int e=GP_ENG-1;e>=0;e--)
      if(g_pickCount[e]>0) return e;
   return -1;
}
//------------------------------------------------------------------+
//| Rank every timeframe, keep the best N, merge overlapping twins.  |
//| Complexity: O(zones * N) per engine per new bar, no per-tick work.|
//------------------------------------------------------------------+
void BuildPicks()
{
   ulong t0=GetMicrosecondCount();
   for(int e=0;e<GP_ENG;e++) g_pickCount[e]=0;
   g_focusEng=-1;
   g_biasVal=0.0;
   g_usPick=0;
   if(!InpCleanLayer || !InpPickEnable) { g_usPick=GetMicrosecondCount()-t0; return; }
   if(ArraySize(g_pick)<GP_ENG*CP_SLOTS) ArrayResize(g_pick,GP_ENG*CP_SLOTS);
   double px0=SymbolInfoDouble(_Symbol,SYMBOL_BID);
   if(px0<=0.0 && g_eng[0].n>1) px0=g_eng[0].r[g_eng[0].n-1].close;
   BuildBuckets(px0);
   int want=IMin(CP_SLOTS,IMax(1,InpPickPerTf));
   for(int e=0;e<GP_ENG;e++)
   {
      if(!PickEnabled(e)) continue;           // also honours InpShowHtfZones
      int i=g_eng[e].n-1;
      double px=g_eng[e].r[i].close;
      double a=g_eng[e].atr[i];
      if(a<=0.0) continue;
      SPick cand[];
      int nc=0;
      for(int k=0;k<g_eng[e].nz;k++)
      {
         SZone q=g_eng[e].z[k];
         if(q.dead) continue;
         if(q.state==ZS_MITIGATED || q.state==ZS_INVALIDATED || q.state==ZS_EXPIRED) continue;
         if(q.top<=q.bot) continue;
         if(i-q.bornBar>InpPickMaxAgeBars) continue;
         double dist=(q.dir>0)?(px-q.top):(q.bot-px);
         if(dist>InpPickMaxDistAtr*a) continue;
         if(q.dir>0 && px<q.bot-1.0*a) continue;   // price already left the demand far behind
         if(q.dir<0 && px>q.top+1.0*a) continue;   // price already left the supply far behind
         double p=ZoneProb(g_eng[e],q);
         if(p<InpPickMinProb) continue;
         double dA=MathMax(0.0,dist)/a;
         ArrayResize(cand,nc+1,32);
         // every SPick field is written below, so no ZeroMemory is needed
         cand[nc].eng=e;            cand[nc].k=k;
         cand[nc].dir=q.dir;        cand[nc].type=q.type;
         cand[nc].state=q.state;    cand[nc].rank=0;
         cand[nc].top=q.top;        cand[nc].bot=q.bot;
         cand[nc].prob=p;           cand[nc].distAtr=dA;
         cand[nc].q=p*(1.0-0.30*Bound(dA/6.0,0.0,1.0));
         cand[nc].sl=0.0;           cand[nc].tp=0.0;  cand[nc].rr=0.0;
         cand[nc].touches=q.touches; cand[nc].reactions=q.reactions;
         cand[nc].conf=q.conf;       cand[nc].mergedCnt=0;
         cand[nc].valid=true;        cand[nc].t0=q.originTime; cand[nc].id=q.id;
         nc++;
      }
      if(nc<=0) { g_pickCount[e]=0; continue; }
      // insertion sort by ordering key, descending (nc is small in practice)
      for(int a1=1;a1<nc;a1++)
      {
         SPick tmp=cand[a1];
         int b1=a1-1;
         while(b1>=0 && cand[b1].q<tmp.q) { cand[b1+1]=cand[b1]; b1--; }
         cand[b1+1]=tmp;
      }
      // merge same-direction twins (same trade, slightly different box)
      for(int x=0;x<nc;x++)
      {
         if(!cand[x].valid) continue;
         for(int y=x+1;y<nc;y++)
         {
            if(!cand[y].valid || cand[y].dir!=cand[x].dir) continue;
            double hx=cand[x].top-cand[x].bot, hy=cand[y].top-cand[y].bot;
            double small=MathMin(hx,hy);
            if(small<=0.0) continue;
            double ov=MathMin(cand[x].top,cand[y].top)-MathMax(cand[x].bot,cand[y].bot);
            if(ov<=0.0) continue;
            if(ov/small<InpPickMergeOv) continue;
            cand[y].valid=false;
            cand[x].mergedCnt+=1+cand[y].mergedCnt;
         }
      }
      // selection
      int sel[CP_SLOTS];
      int ns=0;
      if(InpPickMode==PICK_ONE_PER_SIDE)
      {
         for(int c=0;c<nc && ns==0;c++)
            if(cand[c].valid) sel[ns++]=c;
         if(ns>0)
         {
            int d0=cand[sel[0]].dir;
            double need=InpPickRelMin*cand[sel[0]].prob;
            if(need<InpPickMinProb) need=InpPickMinProb;
            int opp=-1;
            // the balanced second pick is the best *qualifying* zone on the
            // other side, not simply the highest-ranked one
            for(int c2=0;c2<nc;c2++)
            {
               if(!cand[c2].valid || cand[c2].dir==d0) continue;
               if(cand[c2].prob<need) continue;
               if(opp<0 || cand[c2].q>cand[opp].q) opp=c2;
            }
            if(opp>=0 && ns<want) sel[ns++]=opp;
         }
      }
      for(int c3=0;c3<nc && ns<want;c3++)
      {
         if(!cand[c3].valid) continue;
         bool dup=false;
         for(int s0=0;s0<ns;s0++) if(sel[s0]==c3) dup=true;
         if(dup) continue;
         sel[ns++]=c3;
      }
      for(int s1=0;s1<ns;s1++)
      {
         int idx=e*CP_SLOTS+s1;
         g_pick[idx]=cand[sel[s1]];
         g_pick[idx].rank=s1+1;
      }
      g_pickCount[e]=ns;
   }
   // second pass: SL / TP / RR need every engine's picks in place
   for(int e=0;e<GP_ENG;e++)
   {
      if(g_pickCount[e]<=0) continue;
      int i=g_eng[e].n-1;
      double a=g_eng[e].atr[i];
      if(a<=0.0) a=_Point;
      for(int r=0;r<g_pickCount[e];r++)
      {
         int idx=e*CP_SLOTS+r;
         double entry=(g_pick[idx].dir>0)?g_pick[idx].top:g_pick[idx].bot;
         double sl=(g_pick[idx].dir>0)?(g_pick[idx].bot-0.25*a):(g_pick[idx].top+0.25*a);
         double tgt=0.0;
         g_pick[idx].sl=sl;
         if(RoomTarget(g_pick[idx].dir,entry,tgt))
         {
            double risk=MathAbs(entry-sl);
            g_pick[idx].tp=tgt;
            g_pick[idx].rr=(risk>0.0)?MathAbs(tgt-entry)/risk:0.0;
         }
         else { g_pick[idx].tp=0.0; g_pick[idx].rr=0.0; }
      }
   }
   g_focusEng=FocusEngine();
   // multi-timeframe bias: heavier timeframes count more
   double num=0.0,den=0.0;
   for(int e=0;e<GP_ENG;e++)
   {
      if(g_pickCount[e]<=0) continue;
      double w=MathSqrt((double)g_eng[e].ps/3600.0);
      double p=g_pick[e*CP_SLOTS].prob;
      num+=w*p*((g_pick[e*CP_SLOTS].dir>0)?1.0:-1.0);
      den+=w*p;
   }
   g_biasVal=(den>0.0)?num/den:0.0;
   g_usPick=GetMicrosecondCount()-t0;
}
//------------------------------------------------------------------+
//| Pixel-space label packing: the actual de-overlap algorithm.      |
//------------------------------------------------------------------+
void PackPairs(int &ys[],int &ord[],const int n,const int minY,const int maxY,const int gap)
{
   if(n<=0) return;
   for(int a=1;a<n;a++)
   {
      int yv=ys[a],ov=ord[a],b=a-1;
      while(b>=0 && ys[b]>yv) { ys[b+1]=ys[b]; ord[b+1]=ord[b]; b--; }
      ys[b+1]=yv; ord[b+1]=ov;
   }
   for(int i=0;i<n;i++)
   {
      if(ys[i]<minY) ys[i]=minY;
      if(i>0 && ys[i]<ys[i-1]+gap) ys[i]=ys[i-1]+gap;
   }
   int over=ys[n-1]-maxY;
   if(over>0)
   {
      for(int i2=0;i2<n;i2++) ys[i2]-=over;
      for(int i3=0;i3<n;i3++)
      {
         if(ys[i3]<minY) ys[i3]=minY;
         if(i3>0 && ys[i3]<ys[i3-1]+gap) ys[i3]=ys[i3-1]+gap;
      }
   }
}
int PriceToY(const double price)
{
   int n=g_eng[0].n;
   if(n<1) return -1;
   int x=0,y=0;
   if(!ChartTimePriceToXY(0,0,g_eng[0].r[n-1].time,price,x,y)) return -1;
   return y;
}
// Most recent closed bar that traded inside the picked zone, and its pattern.
// This is what the panel shows as evidence: the pattern is the same one that
// RejectionQ() blends into the behaviour score, so what you read is what the
// engine used.
string PickPattern(const SPick &p,double &rejNow,double &rejAvg,bool &sideOK)
{
   rejNow=0.0; rejAvg=0.0; sideOK=false;
   if(p.eng<0 || p.eng>=GP_ENG) return "";
   if(p.k<0 || p.k>=g_eng[p.eng].nz) return "";
   SZone z=g_eng[p.eng].z[p.k];            // copy: no local object references
   if(z.rejCnt>0) rejAvg=z.rejSum/(double)z.rejCnt;
   int n=g_eng[p.eng].n;
   for(int i=n-1;i>=0 && (n-i)<=60;i--)
   {
      if(g_eng[p.eng].r[i].low<=z.top && g_eng[p.eng].r[i].high>=z.bot)
      {
         rejNow=g_eng[p.eng].RejectionQ(z,i);
         double edge=(z.dir>0)?z.top:z.bot;
         sideOK=(z.dir>0)?(g_eng[p.eng].r[i].close>edge):(g_eng[p.eng].r[i].close<edge);
         string nm=g_eng[p.eng].PatternName(z,i);
         return (StringLen(nm)>0)?nm:"none";
      }
   }
   return "";
}
// What the engine is still waiting for, in the engine's own terms: the
// confirmation rule is IsConfirmed() (a favourable move of InpReactAtr x ATR
// from the far edge inside InpReactWindow bars, or a confirmed sweep), and the
// entry rule is the trend engine's closed-bar trigger. Nothing new is added
// here - the line only says which of those already exists and which is missing.
string PickNeed(const SPick &p)
{
   if(p.eng<0 || p.eng>=GP_ENG) return "";
   if(p.k<0 || p.k>=g_eng[p.eng].nz) return "";
   SZone z=g_eng[p.eng].z[p.k];
   int i=g_eng[p.eng].n-1;
   double a=g_eng[p.eng].atr[i];
   if(a<=0.0) a=_Point;
   bool conf=IsConfirmed(z,i);              // global helper, not a member
   double edge=(z.dir>0)?z.top:z.bot;
   double inval=(z.dir>0)?(z.bot-0.2*a):(z.top+0.2*a);
   if(!conf)
      return StringFormat("wait: %s %s by %.1f ATR within %d bars, or a confirmed sweep | invalid %s",
                          (z.dir>0)?"close above":"close below",Pz(edge),InpReactAtr,InpReactWindow,Pz(inval));
   if(p.state==ZS_TOUCHED || p.state==ZS_APPROACHING)
      return StringFormat("confirmed: wait for a closed M5 trigger (break + engulf/pin) | invalid %s",Pz(inval));
   return StringFormat("confirmed - watch the trigger | invalid %s",Pz(inval));
}
// v7 phase 1: momentum change and failed continuation of the picked zone.
// Empty string when the chart timeframe cannot measure flow (DQ_E), so the row
// never claims evidence it does not have.
// v7 phase 2: one line that answers "where is the liquidity and which kind".
// Counts only pools that are alive and not yet taken, inside InpMapRangeAtr.
string LiquidityLine()
{
   int n0=g_eng[0].n;
   if(n0<2) return "";
   int i=n0-1;
   double a=g_eng[0].atr[i];
   if(a<=0.0) a=_Point;
   double px=SymbolInfoDouble(_Symbol,SYMBOL_BID);
   if(px<=0.0) px=g_eng[0].r[i].close;
   double rng=InpMapRangeAtr*a;
   int extC=0,intC=0;
   double up=0.0,dn=0.0;
   for(int k=0;k<g_eng[0].nlv;k++)
   {
      if(!g_eng[0].lv[k].active || g_eng[0].lv[k].state!=0) continue;
      double p=g_eng[0].lv[k].price;
      if(MathAbs(p-px)>rng) continue;
      if(g_eng[0].lv[k].scope==1) intC++; else extC++;
      if(p>px && (up<=0.0 || p<up)) up=p;
      if(p<px && (dn<=0.0 || p>dn)) dn=p;
   }
   string s=StringFormat("LIQ ext %d int %d | next above %s below %s",
                         extC,intC,(up>0.0)?Pz(up):"-",(dn>0.0)?Pz(dn):"-");
   if(g_focusEng>=0 && g_pickCount[g_focusEng]>0)
   {
      SPick p=g_pick[g_focusEng*CP_SLOTS];
      if(p.k>=0 && p.k<g_eng[p.eng].nz)
      {
         SZone z=g_eng[p.eng].z[p.k];
         if(z.induce)  s+=StringFormat(" | induce %s",Pz(z.inducePx));
         if(z.stopRun) s+=" | stop-run";
      }
   }
   return s;
}
string PickMomentum(const SPick &p)
{
   if(p.eng<0 || p.eng>=GP_ENG) return "";
   if(p.k<0 || p.k>=g_eng[p.eng].nz) return "";
   SZone z=g_eng[p.eng].z[p.k];
   string s="";
   if(z.momD>-1.0) s+=StringFormat("mom %+.2f",z.momD);
   if(z.failCont)  s+=(StringLen(s)>0)?" FAILCONT":"FAILCONT";
   return s;
}
string PickTip(const SPick &p)
{
   double rn=0.0,ra=0.0; bool ok=false;
   string pat=PickPattern(p,rn,ra,ok);
   string mom=PickMomentum(p);
   if(p.eng>=0 && p.eng<GP_ENG && p.k>=0 && p.k<g_eng[p.eng].nz)
   {
      SZone zq=g_eng[p.eng].z[p.k];
      if(zq.induce)  mom+=(StringLen(mom)>0)?" induce":"induce";
      if(zq.stopRun) mom+=(StringLen(mom)>0)?" stop-run":"stop-run";
   }
   return StringFormat("%s %s #%d | %s-%s | P %.0f | %s | touches %d continuation %d | dist %.1f ATR | twins %d | pattern %s rej %.2f%s",
                       TfName(g_eng[p.eng].tf),(p.dir>0)?"DEMAND":"SUPPLY",p.rank,
                       Pz(p.bot),Pz(p.top),p.prob,StateShort(p.state),p.touches,p.reactions,
                       p.distAtr,p.mergedCnt,(StringLen(pat)>0)?pat:"-",rn,
                       (StringLen(mom)>0)?" | "+mom:"");
}
// Two picks that cover the same price from different timeframes are only
// suppressed when they are the same size (a true duplicate). A small zone
// nested inside a big one is kept: that is the precise entry box.
bool PickDup(const int e,const int r)
{
   SPick p=g_pick[e*CP_SLOTS+r];
   double h=p.top-p.bot;
   if(h<=0.0) return false;
   for(int e2=0;e2<GP_ENG;e2++)
   {
      if(e2==e) continue;
      for(int r2=0;r2<g_pickCount[e2];r2++)
      {
         SPick q=g_pick[e2*CP_SLOTS+r2];
         if(q.dir!=p.dir) continue;
         double hq=q.top-q.bot;
         if(hq<=0.0) continue;
         double small=MathMin(h,hq), big=MathMax(h,hq);
         if(small/big<0.60) continue;                 // nested, not a duplicate
         double ov=MathMin(p.top,q.top)-MathMax(p.bot,q.bot);
         if(ov<=0.0) continue;
         if(ov/small<InpPickDupOv) continue;
         bool qWins=(g_eng[e2].ps>g_eng[e].ps) || (g_eng[e2].ps==g_eng[e].ps && r2<r);
         if(qWins) return true;
      }
   }
   return false;
}
void PutChip(const int slot,const int x,const int y,const string text,const color clr,
             const int fs,const int hPx,const string tip)
{
   if(x<0 || y<0) return;
   int wPx=CleanTextPx(text)+10;
   if(wPx<30) wPx=30;
   string bg=g_prefix+"PTB"+IntegerToString(slot);
   if(ObjectFind(0,bg)<0)
   {
      if(!ObjectCreate(0,bg,OBJ_RECTANGLE_LABEL,0,0,0)) return;
      ObjectSetInteger(0,bg,OBJPROP_CORNER,CORNER_LEFT_UPPER);
      ObjectSetInteger(0,bg,OBJPROP_BORDER_TYPE,BORDER_FLAT);
      ObjectSetInteger(0,bg,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,bg,OBJPROP_HIDDEN,true);
      ObjectSetInteger(0,bg,OBJPROP_BACK,false);
   }
   ObjectSetInteger(0,bg,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,bg,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,bg,OBJPROP_XSIZE,wPx);
   ObjectSetInteger(0,bg,OBJPROP_YSIZE,hPx);
   ObjectSetInteger(0,bg,OBJPROP_BGCOLOR,CP_CHIP);
   ObjectSetInteger(0,bg,OBJPROP_COLOR,clr);
   ObjectSetString(0,bg,OBJPROP_TOOLTIP,tip);
   string tx=g_prefix+"PTT"+IntegerToString(slot);
   if(ObjectFind(0,tx)<0)
   {
      if(!ObjectCreate(0,tx,OBJ_LABEL,0,0,0)) return;
      ObjectSetInteger(0,tx,OBJPROP_CORNER,CORNER_LEFT_UPPER);
      ObjectSetInteger(0,tx,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,tx,OBJPROP_HIDDEN,true);
      ObjectSetString(0,tx,OBJPROP_FONT,"Consolas");
   }
   ObjectSetInteger(0,tx,OBJPROP_FONTSIZE,fs);
   ObjectSetInteger(0,tx,OBJPROP_XDISTANCE,x+5);
   ObjectSetInteger(0,tx,OBJPROP_YDISTANCE,y+1);
   ObjectSetString(0,tx,OBJPROP_TEXT,text);
   ObjectSetInteger(0,tx,OBJPROP_COLOR,clr);
}
void CpLabel(const int idx,const int x,const int y,const string text,const color clr,const int fs)
{
   string nm=g_prefix+"CP"+IntegerToString(idx);
   if(ObjectFind(0,nm)<0)
   {
      if(!ObjectCreate(0,nm,OBJ_LABEL,0,0,0)) return;
      ObjectSetInteger(0,nm,OBJPROP_CORNER,CORNER_LEFT_UPPER);
      ObjectSetInteger(0,nm,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,nm,OBJPROP_HIDDEN,true);
      ObjectSetString(0,nm,OBJPROP_FONT,"Consolas");
      g_cpDrawn[idx]="";
   }
   ObjectSetInteger(0,nm,OBJPROP_FONTSIZE,fs);
   ObjectSetInteger(0,nm,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,nm,OBJPROP_YDISTANCE,y);
   if(g_cpDrawn[idx]!=text)                 // no spurious object writes on every tick
   {
      ObjectSetString(0,nm,OBJPROP_TEXT,text);
      g_cpDrawn[idx]=text;
   }
   ObjectSetInteger(0,nm,OBJPROP_COLOR,clr);
}
//--- shared panel/rail geometry ---------------------------------------+
// Both the rail and the panel size themselves from the same three numbers,
// so neither can be drawn on top of the other at any chart width.
int RailColWidth()
{
   int w=(g_railNeedPx>InpRailColW)?g_railNeedPx:InpRailColW;
   return IMin(w,220);                     // a bad measurement can never eat the chart
}
int RailCols()
{
   int nCol=0;
   for(int e=0;e<GP_ENG;e++) if(g_pickCount[e]>0) nCol++;
   return nCol;
}
int RailLeftEdge()
{
   int W=(int)ChartGetInteger(0,CHART_WIDTH_IN_PIXELS,0);
   if(W<=0) return 0;
   int cols=RailCols();
   if(cols<=0) return W-8;
   return W-8-RailColWidth()*cols;
}
void RenderPicks()
{
   if(!InpCleanLayer || !InpPickEnable) return;
   int n=g_eng[0].n;
   if(n<2) return;
   int W=(int)ChartGetInteger(0,CHART_WIDTH_IN_PIXELS,0);
   int H=(int)ChartGetInteger(0,CHART_HEIGHT_IN_PIXELS,0);
   if(W<220 || H<160) return;
   if(g_cpCharW<=0.0) CleanMetrics();
   TextSetFont("Consolas",10*InpCleanFont,0,0);    // same font as the chips
   datetime last=g_eng[0].r[n-1].time+g_eng[0].ps;
   datetime end=(datetime)((long)last+(long)g_eng[0].ps*InpExtendBars);
   //--- 1) zone boxes: borders only, rank 1 solid, rank 2 dotted
   int rn=0;
   for(int e=0;e<GP_ENG;e++)
   {
      for(int r=0;r<g_pickCount[e];r++)
      {
         int idx=e*CP_SLOTS+r;
         if(!g_pick[idx].valid) continue;
         if(PickDup(e,r)) continue;
         SPick p=g_pick[idx];
         color clr=(p.dir>0)?InpDemandClr:InpSupplyClr;
         if(r>0) clr=Mix(clr,C'36,40,50',0.40);
         string nm=g_prefix+"PK"+IntegerToString(rn);
         PutRect(nm,(p.t0>0)?p.t0:g_eng[0].r[0].time,p.top,end,p.bot,clr,false,(r==0)?2:1,PickTip(p));
         ObjectSetInteger(0,nm,OBJPROP_STYLE,(r==0)?STYLE_SOLID:STYLE_DOT);
         rn++;
      }
   }
   for(int k=rn;k<g_drawnPicks;k++) ObjectDelete(0,g_prefix+"PK"+IntegerToString(k));
   g_drawnPicks=rn;
   //--- 2) the rail: one pixel column per timeframe, packed labels
   int fs=InpCleanFont;
   int chH=fs+9;
   if(chH<14) chH=14;
   int minY=(InpRailHeader)?(22+chH+4):24;
   int chip=0;
   int col=0;
   g_railLeftDrawn=0;
   int colW=RailColWidth();                        // fits the widest chip
   int widest=0;
   for(int e=0;e<GP_ENG;e++)
   {
      if(g_pickCount[e]<=0) continue;
      int xcol=W-8-colW*(col+1);
      if(xcol<70) break;
      if(g_cpPanelRight>0 && xcol<g_cpPanelRight+8) break;   // never under the panel
      if(g_railLeftDrawn==0 || xcol<g_railLeftDrawn) g_railLeftDrawn=xcol;
      if(InpRailHeader)
      {
         string hd=TfName(g_eng[e].tf)+((e==g_focusEng)?"*":"");
         PutChip(chip,xcol,22,hd,CP_GOLD,fs,chH,hd+" column: top-"+IntegerToString(g_pickCount[e])+" zones");
         chip++;
      }
      int ys[CP_SLOTS];
      int ord[CP_SLOTS];
      int ns=0;
      for(int r2=0;r2<g_pickCount[e] && ns<CP_SLOTS;r2++)
      {
         double mid=(g_pick[e*CP_SLOTS+r2].top+g_pick[e*CP_SLOTS+r2].bot)*0.5;
         int y=PriceToY(mid);
         if(y<0 || y>H-4) continue;
         ys[ns]=y; ord[ns]=r2; ns++;
      }
      PackPairs(ys,ord,ns,minY,H-4,chH+2);
      for(int s2=0;s2<ns;s2++)
      {
         int r3=ord[s2];
         if(r3<0 || r3>=g_pickCount[e]) continue;
         SPick p=g_pick[e*CP_SLOTS+r3];
         string txt=StringFormat("%d%s %.0f",r3+1,SideTag(p.dir),p.prob);
         widest=IMax(widest,CleanTextPx(txt));
         PutChip(chip,xcol,ys[s2],txt,(p.dir>0)?CP_DEM:CP_SUP,fs,chH,PickTip(p));
         chip++;
      }
      col++;
   }
   for(int k2=chip;k2<g_railChips;k2++)
   {
      ObjectDelete(0,g_prefix+"PTB"+IntegerToString(k2));
      ObjectDelete(0,g_prefix+"PTT"+IntegerToString(k2));
   }
   g_railChips=chip;
   g_railNeedPx=(widest>0)?(widest+16):0;      // used by the next frame
   //--- 3) optional context: last major structure events (lines, no text)
   int sn=0;
   if(InpCleanStruct>0)
   {
      int shown=0;
      for(int k3=g_eng[0].nev-1;k3>=0 && shown<InpCleanStruct;k3--)
      {
         if(g_eng[0].ev[k3].major==0) continue;
         int eb=g_eng[0].ev[k3].bar, fb=g_eng[0].ev[k3].fromBar;
         if(eb<0 || eb>=n || fb<0 || fb>=n) continue;
         string nm2=g_prefix+"SK"+IntegerToString(sn);
         PutLine(nm2,g_eng[0].r[fb].time,g_eng[0].r[eb].time,g_eng[0].ev[k3].price,
                 (g_eng[0].ev[k3].kind==2)?clrMagenta:((g_eng[0].ev[k3].dir>0)?clrDeepSkyBlue:clrOrange),
                 STYLE_DOT,1);
         ObjectSetString(0,nm2,OBJPROP_TOOLTIP,EvtName(g_eng[0].ev[k3]));
         sn++; shown++;
      }
   }
   for(int k4=sn;k4<g_drawnSk;k4++) ObjectDelete(0,g_prefix+"SK"+IntegerToString(k4));
   g_drawnSk=sn;
   //--- 4) optional context: previous day high / low only
   int lv=0;
   if(InpCleanPrevDay)
   {
      datetime left=(datetime)((long)last-(long)g_eng[0].ps*120);
      for(int k5=0;k5<g_eng[0].nlv && lv<2;k5++)
      {
         if(!g_eng[0].lv[k5].active) continue;
         int code=g_eng[0].lv[k5].code;
         if(code!=LV_PDH && code!=LV_PDL) continue;
         string nm3=g_prefix+"LV"+IntegerToString(lv);
         PutLine(nm3,left,end,g_eng[0].lv[k5].price,
                 (code==LV_PDH)?clrSalmon:clrLightSkyBlue,STYLE_DASH,1);
         ObjectSetString(0,nm3,OBJPROP_TOOLTIP,LevelName(code));
         lv++;
      }
   }
   for(int k6=lv;k6<g_drawnLv;k6++) ObjectDelete(0,g_prefix+"LV"+IntegerToString(k6));
   g_drawnLv=lv;
}
//------------------------------------------------------------------+
//| The panel: one block, max CP_ROWS lines, nothing overlaps.       |
//------------------------------------------------------------------+
// v7 phase 6: "latest structure event" was only in the CCanvas dashboard. The
// clean panel now names it with its age so the reader can judge freshness.
string LastStructureText()
{
   int n=g_eng[0].nev, i=g_eng[0].n-1;
   if(n<=0 || i<0) return "";
   int best=-1;
   for(int k=0;k<n;k++)
   {
      if(g_eng[0].ev[k].bar>i || g_eng[0].ev[k].bar<0) continue;
      if(best<0) { best=k; continue; }
      if(g_eng[0].ev[k].bar>g_eng[0].ev[best].bar) best=k;
      else if(g_eng[0].ev[k].bar==g_eng[0].ev[best].bar &&
              g_eng[0].ev[k].major>g_eng[0].ev[best].major) best=k;
   }
   if(best<0) return "";
   int age=i-g_eng[0].ev[best].bar;
   return StringFormat("STRUCT %s %s | %d bars ago",
                       EvtName(g_eng[0].ev[best]),
                       (g_eng[0].ev[best].dir>0)?"UP":"DOWN",age);
}
color CF_DIMCLR()
{
   if(g_confState==CF_CONFIRMED) return CP_GOLD;
   if(g_confState==CF_SETUP)     return CP_TXT;
   return CP_DIM;
}
void CleanRow(int &ln,const string s,const color c)
{
   if(ln<0 || ln>=CP_ROWS) return;
   if(g_cpRaw[ln]!=s)
   {
      g_cpRaw[ln]=s;
      g_cpCache[ln]=CleanFit(s,g_cpBudget);
      g_cpWpx[ln]=CleanTextPx(g_cpCache[ln]);
   }
   g_cpClr[ln]=c;
   ln++;
}
// level 0 = full detail, 1 = no distance/RR, 2 = prices only.
// The panel picks the first level that fits the available width.
string PickCompact(const SPick &p,const int rank,const int level)
{
   if(level>=2) return StringFormat("#%d %s %s-%s",rank,SideTag(p.dir),Pz(p.bot),Pz(p.top));
   string s=StringFormat("#%d %s %s-%s P%.0f",rank,SideTag(p.dir),Pz(p.bot),Pz(p.top),p.prob);
   if(level==0)
   {
      s+=StringFormat(" %s d%.1f",StateShort(p.state),p.distAtr);
      if(p.rr>0.0) s+=StringFormat(" R%.1f",p.rr);
   }
   return s;
}
string PickRow(const int e,const int level)
{
   string line=PadR(TfName(g_eng[e].tf),4)+" ";
   for(int r=0;r<g_pickCount[e];r++)
   {
      if(r>0) line+=(level>=1)?" | ":"  |  ";
      line+=PickCompact(g_pick[e*CP_SLOTS+r],r+1,level);
   }
   return line;
}
string PlanState(const SPick &p,const double px,const double a)
{
   double at=(a>0.0)?a:_Point;
   if(px>=p.bot && px<=p.top) return "IN ZONE - manage, do not chase";
   if(p.dir>0)
   {
      if(px>p.top) return StringFormat("WAIT pullback %.1f ATR",(px-p.top)/at);
      return "BELOW ZONE - invalidated, stand aside";
   }
   if(px<p.bot) return StringFormat("WAIT pullback %.1f ATR",(p.bot-px)/at);
   return "ABOVE ZONE - invalidated, stand aside";
}
void RenderCleanPanel()
{
   if(!InpCleanLayer) return;
   if(g_eng[0].n<10) return;
   if(g_cpCharW<=0.0) CleanMetrics();
   // measure with the very font/size the labels are drawn with
   TextSetFont("Consolas",10*InpCleanFont,0,0);
   int W=(int)ChartGetInteger(0,CHART_WIDTH_IN_PIXELS,0);
   // text budget = from the panel's left inset to the rail, minus the panel
   // padding (2*8) and the 12 px gap that keeps the two apart
   int avail=(W>0)?(RailLeftEdge()-InpCleanX-12-22):900;
   int capW=(W>0)?(int)((double)W*0.62):900;
   if(avail>capW) avail=capW;
   int floorPx=(W>0)?(int)((double)W*0.55):300;
   if(floorPx>520) floorPx=520;
   if(avail<floorPx) avail=floorPx;
   if(avail!=g_cpBudget)                       // chart resized: refit every row
   {
      g_cpBudget=avail;
      for(int k0=0;k0<CP_ROWS;k0++) { g_cpRaw[k0]=""; g_cpWpx[k0]=0; }
   }
   int i=g_eng[0].n-1;
   double a=g_eng[0].atr[i];
   double px=SymbolInfoDouble(_Symbol,SYMBOL_BID);   // display only, never a decision input
   if(px<=0.0) px=g_eng[0].r[i].close;
   int sess=SessionId(TimeTradeServer());
   int ln=0;
   CleanRow(ln,StringFormat("GOLD POI v7 | %s %s | %s | ATR %s | spread %d (%.2f)",
            _Symbol,TfName(g_eng[0].tf),SessionName(sess),Pz(a),
            (int)SymbolInfoInteger(_Symbol,SYMBOL_SPREAD),SpreadPrice()),CP_TXT);
   CleanRow(ln,"TOP-2 PER TIMEFRAME  P = confluence weight 0-100 (heuristic, not a hit rate)  D=demand S=supply",CP_DIM);
   for(int e=0;e<GP_ENG;e++)
   {
      if(!PickEnabled(e)) continue;            // same gate as the ranking
      color rc=CP_TXT;
      string line;
      if(g_pickCount[e]<=0)
      {
         line=PadR(TfName(g_eng[e].tf),4)+" -- no zone above P"+DoubleToString(InpPickMinProb,0)+
              " inside "+DoubleToString(InpPickMaxDistAtr,0)+" ATR --";
         rc=CP_DIM;
      }
      else
      {
         // keep the richest row that still fits the available width
         line=PickRow(e,0);
         if(CleanTextPx(line)>g_cpBudget)
         {
            line=PickRow(e,1);
            if(CleanTextPx(line)>g_cpBudget) line=PickRow(e,2);
         }
         int nD=0,nS=0;
         for(int r=0;r<g_pickCount[e];r++)
         { if(g_pick[e*CP_SLOTS+r].dir>0) nD++; else nS++; }
         rc=(nD>0 && nS>0)?CP_TXT:((nD>0)?CP_DEM:CP_SUP);
      }
      if(e==g_focusEng) rc=(rc==CP_TXT)?CP_GOLD:rc;
      CleanRow(ln,line,rc);
   }
   CleanRow(ln,"--------------------------------------------------------------------------",CP_BORDER);
   bool havePlan=false,planLong=false;
   if(g_focusEng>=0 && g_pickCount[g_focusEng]>0)
   {
      SPick p=g_pick[g_focusEng*CP_SLOTS];
      double fa=g_eng[g_focusEng].atr[g_eng[g_focusEng].n-1];
      string tpTxt=(p.tp>0.0)?Pz(p.tp):"2R";
      havePlan=true; planLong=(p.dir>0);
      CleanRow(ln,StringFormat("PLAN %s %s %s-%s | SL %s | TP %s | RR %.1f | %s",
               planLong?"BUY ":"SELL",TfName(g_eng[g_focusEng].tf),Pz(p.bot),Pz(p.top),
               Pz(p.sl),tpTxt,p.rr,PlanState(p,px,fa)),
               planLong?CP_DEM:CP_SUP);
      if(g_pickCount[g_focusEng]>1)
      {
         SPick q2=g_pick[g_focusEng*CP_SLOTS+1];
         if(q2.dir!=p.dir)
         {
            double gap=(p.dir>0)?(q2.bot-p.top):(p.bot-q2.top);
            if(gap>0.0 && fa>0.0 && gap<1.5*fa)
               CleanRow(ln,StringFormat("RISK both edges only %.1f ATR apart - wait for a sweep, never trade the middle",gap/fa),CP_GOLD);
            else if(gap<=0.0)
               CleanRow(ln,"RISK demand and supply overlap - range, fade the edges only",CP_GOLD);
         }
      }
   }
   else CleanRow(ln,"PLAN stand aside - the focus timeframe has no qualified zone",CP_DIM);
   // candle evidence for the plan's zone: pattern, close side, rejection quality
   if(havePlan)
   {
      SPick pp=g_pick[g_focusEng*CP_SLOTS];
      double rn=0.0,ra=0.0; bool sideOK=false;
      string pat=PickPattern(pp,rn,ra,sideOK);
      string sideTxt=(StringLen(pat)==0)?"zone not tested yet":(sideOK?"close on the right side":"close still inside the zone");
      string momTxt=PickMomentum(pp);
      CleanRow(ln,StringFormat("CANDLE %s %s | %s | rej %.2f avg %.2f%s",
               TfName(g_eng[g_focusEng].tf),(StringLen(pat)>0)?pat:"-",sideTxt,
               rn,ra,(StringLen(momTxt)>0)?" | "+momTxt:""),sideOK?CP_TXT:CP_DIM);
   }
   if(havePlan)
   {
      string need=PickNeed(g_pick[g_focusEng*CP_SLOTS]);
      if(StringLen(need)>0) CleanRow(ln,"WAIT "+need,CP_DIM);
   }
   if(InpConfEngine && g_confState>0)
   {
      color sc=CF_DIMCLR();
      CleanRow(ln,StringFormat("STATE %-9s | EV %d+/%d- | %s",
               ConfName(g_confState),g_confPos,g_confNeg,g_confPosTxt),sc);
      if(StringLen(g_confWhy)>0)
         CleanRow(ln,"REJECT "+g_confWhy,CP_GOLD);
      else if(StringLen(g_confNegTxt)>0)
         CleanRow(ln,"AGAINST "+g_confNegTxt,CP_GOLD);
      string stTxt=LastStructureText();
      if(StringLen(stTxt)>0) CleanRow(ln,stTxt,CP_DIM);
   }
   // a plan can disagree with the multi-timeframe bias: say it, never hide it
   if(havePlan && MathAbs(g_biasVal)>0.15 && ((g_biasVal>0.0)!=planLong))
      CleanRow(ln,StringFormat("CONFLICT plan is %s while the multi-timeframe bias is %+.2f - counter-trend, size down",
               planLong?"LONG":"SHORT",g_biasVal),CP_GOLD);
   string bias="NEUTRAL";
   if(g_biasVal>0.15) bias="LONG";
   if(g_biasVal<-0.15) bias="SHORT";
   CleanRow(ln,StringFormat("BIAS %s %+.2f | regime %s(%s) | flow %s | macro %s | news %s",
            PadR(bias,7),g_biasVal,RegimeName(g_eng[0].regime),
            (StringLen(g_regDetail)>0)?g_regDetail:"-",DqName(g_eng[0].flowClassNow),
            g_fundAvail?"B":"-",g_newsWindow?"BLOCK":"clear"),CP_TXT);
   string liqTxt=LiquidityLine();
   if(StringLen(liqTxt)>0) CleanRow(ln,liqTxt,CP_DIM);
   if(g_focusEng>=0)
   {
      int fe=g_focusEng;
      int tN=0,tOK=0;
      for(int b=0;b<10;b++) { tN+=g_eng[fe].stN[b]; tOK+=g_eng[fe].stOK[b]; }
      // "reaction" here means: price moved InpReactAtr x ATR beyond the far edge
      // within InpReactWindow bars after a touch. That is a continuation rate,
      // measured after the move, not a hit probability.
      int oN2=0,oOK2=0;
      for(int b4=0;b4<10;b4++) { oN2+=g_eng[fe].stOiN[b4]; oOK2+=g_eng[fe].stOiOK[b4]; }
      int iN2=tN-oN2, iOK2=tOK-oOK2;
      CleanRow(ln,StringFormat("HIST %s n=%d cont %.0f%% | IS %d/%d %.0f%% OOS %d/%d %.0f%% | blend %.0f%% | %.0f ms",
               TfName(g_eng[fe].tf),tN,(tN>0)?100.0*tOK/tN:0.0,
               iN2,iOK2,(iN2>0)?100.0*iOK2/iN2:0.0,
               oN2,oOK2,(oN2>0)?100.0*oOK2/oN2:0.0,
               InpHistBlend*100.0,(double)g_usPick/1000.0),CP_DIM);
   }
   CleanRow(ln,"NOTE P ranks confluence; size the risk on the zone, never on P alone.",CP_DIM);
   //--- background: sized from the measured rows, never narrower than them
   int maxPx=120;
   for(int k=0;k<ln;k++) maxPx=IMax(maxPx,g_cpWpx[k]);
   int rowH=InpCleanFont+6;
   if(rowH<12) rowH=12;
   int bgW=maxPx+22;
   if(bgW<260) bgW=260;
   int bgH=ln*rowH+10;
   string bg=g_prefix+"CPBG";
   if(ObjectFind(0,bg)<0)
   {
      if(ObjectCreate(0,bg,OBJ_RECTANGLE_LABEL,0,0,0))
      {
         ObjectSetInteger(0,bg,OBJPROP_CORNER,CORNER_LEFT_UPPER);
         ObjectSetInteger(0,bg,OBJPROP_BORDER_TYPE,BORDER_FLAT);
         ObjectSetInteger(0,bg,OBJPROP_BACK,false);
         ObjectSetInteger(0,bg,OBJPROP_SELECTABLE,false);
         ObjectSetInteger(0,bg,OBJPROP_HIDDEN,true);
      }
   }
   ObjectSetInteger(0,bg,OBJPROP_XDISTANCE,InpCleanX);
   ObjectSetInteger(0,bg,OBJPROP_YDISTANCE,InpCleanY);
   ObjectSetInteger(0,bg,OBJPROP_XSIZE,bgW);
   ObjectSetInteger(0,bg,OBJPROP_YSIZE,bgH);
   ObjectSetInteger(0,bg,OBJPROP_BGCOLOR,CP_BG);
   ObjectSetInteger(0,bg,OBJPROP_COLOR,CP_BORDER);
   for(int k7=0;k7<ln;k7++)
      CpLabel(k7,InpCleanX+8,InpCleanY+5+k7*rowH,g_cpCache[k7],g_cpClr[k7],InpCleanFont);
   for(int k8=ln;k8<g_cpShown;k8++)
   {
      ObjectDelete(0,g_prefix+"CP"+IntegerToString(k8));
      g_cpDrawn[k8]="";
   }
   g_cpShown=ln;
   g_cpPanelRight=InpCleanX+bgW;
}
// full=true rebuilds the picks (new bar); full=false only refreshes the panel
void RenderCleanAll(const bool full)
{
   if(!InpCleanLayer) return;
   if(full) { BuildPicks(); RenderPicks(); }
   RenderCleanPanel();
}

void LiveUpdate()
{
   if(!g_ready) return;
   double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
   if(bid<=0.0) bid=g_eng[0].r[g_eng[0].n-1].close;
   if(g_lastBid>0.0 && MathAbs(bid-g_lastBid)<_Point*0.1 && g_newsWindow==g_lastNewsWin) return;
   g_lastBid=bid;
   g_lastNewsWin=g_newsWindow;
   ComputeScenario(bid);
   RenderDashboard();
   RenderTrendDash();
   CheckAlerts(bid);
   RenderCleanAll(false);
}
//+------------------------------------------------------------------+
//| Initialisation and new-bar processing                             |
//+------------------------------------------------------------------+
bool InitEngines()
{
   ulong t0=GetMicrosecondCount();
   g_gmtOff=DetectGmtOffset();
   int chartPs=PeriodSeconds(_Period);
   g_eng[0].Setup(_Period,0);
   g_eng[1].Setup(InpTf1,1);
   g_eng[2].Setup(InpTf2,2);
   g_eng[3].Setup(InpTf3,3);
   g_eng[4].Setup(InpTf4,4);
   g_needRetry=false;
   for(int e=1;e<GP_ENG;e++)
   {
      bool dup=(g_eng[e].ps<=0 || g_eng[e].ps==chartPs);
      for(int p=1;p<e && !dup;p++)
         if(g_eng[p].on && g_eng[p].ps==g_eng[e].ps) dup=true;
      if(dup) { g_eng[e].on=false; g_eng[e].loaded=true; }
   }
   for(int k=0;k<GP_ENG;k++)
   {
      if(!g_eng[k].on) continue;
      if(!g_eng[k].LoadInitial(InpHistoryBars))
      {
         if(k==0) return false;
         g_eng[k].on=false;
         g_needRetry=true;
      }
   }
   if(InpAsEnable && !g_as.LoadInitial()) g_needRetry=true;
   if(InpTrEnable && !g_tr.Load()) g_needRetry=true;
   datetime now=TimeTradeServer();
   RefreshUSD(now);
   UpdateFundamentals(now);
   g_newsWindow=USDNewsWindow(now);
   g_lastNewsWin=g_newsWindow;
   ScenInit(g_sc);
   ScenInit(g_scClosed);
   RankAll();
   double lastClose=g_eng[0].r[g_eng[0].n-1].close;
   ComputeScenario(lastClose);
   g_scClosed=g_sc;
   g_lastBid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
   ComputeScenario(g_lastBid>0.0?g_lastBid:lastClose);
   g_usInit=GetMicrosecondCount()-t0;
   RenderStatic();
   RenderAsiaSweep();
   RenderDashboard();
   UpdateGuide();
   RenderTrend();
   RenderGuide();
   RenderTrendDash();
   if(InpPrintStatsEvery>=0) PrintStats();
   RenderCleanAll(true);
   return true;
}
void RetryEngines()
{
   bool any=false,changed=false;
   int chartPs=g_eng[0].ps;
   for(int e=1;e<GP_ENG;e++)
   {
      if(g_eng[e].loaded || g_eng[e].ps<=0 || g_eng[e].ps==chartPs) continue;
      g_eng[e].on=true;
      if(g_eng[e].LoadInitial(InpHistoryBars)) changed=true;
      else { g_eng[e].on=false; any=true; }
   }
   if(InpAsEnable && !g_as.loaded)
   {
      if(g_as.LoadInitial()) changed=true;
      else any=true;
   }
   if(InpTrEnable && !g_tr.loaded)
   {
      if(g_tr.Load()) changed=true;
      else any=true;
   }
   g_needRetry=any;
   if(changed)
   {
      RankAll();
      double bid=(g_lastBid>0.0)?g_lastBid:g_eng[0].r[g_eng[0].n-1].close;
      ComputeScenario(bid);
      RenderStatic();
      RenderAsiaSweep();
      RenderDashboard();
      UpdateGuide();
      RenderTrend();
      RenderGuide();
      RenderTrendDash();
      RenderCleanAll(true);
   }
}
void ProcessNewBar()
{
   ulong t0=GetMicrosecondCount();
   for(int k=0;k<GP_ENG;k++)
      if(g_eng[k].on) g_eng[k].SyncNew();
   if(InpAsEnable && g_as.loaded) g_as.SyncNew(true);
   g_gmtOff=DetectGmtOffset();
   RankAll();
   double lastClose=g_eng[0].r[g_eng[0].n-1].close;
   ComputeScenario(lastClose);
   g_scClosed=g_sc;
   MarkSignal();
   double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
   if(bid<=0.0) bid=lastClose;
   g_lastBid=bid;
   g_lastNewsWin=g_newsWindow;
   ComputeScenario(bid);
   RenderStatic();
   RenderAsiaSweep();
   RenderDashboard();
   CheckAlerts(bid);
   RenderCleanAll(true);
   g_usBar=GetMicrosecondCount()-t0;
   g_barsSincePrint++;
   if(InpPrintStatsEvery>0 && g_barsSincePrint>=InpPrintStatsEvery)
   { PrintStats(); g_barsSincePrint=0; }
}
//+------------------------------------------------------------------+
//| Indicator lifecycle                                              |
//+------------------------------------------------------------------+
bool BindBuf(const int idx,double &buf[])
{
   if(!SetIndexBuffer(idx,buf,INDICATOR_DATA)) return false;
   ArraySetAsSeries(buf,false);
   PlotIndexSetDouble(idx,PLOT_EMPTY_VALUE,EMPTY_VALUE);
   return true;
}
bool ValidInputs()
{
   if(InpHistoryBars<300 || InpATRPeriod<1 || InpSwingLeft<1 || InpSwingRight<1) return false;
   if(InpMajorSwing<3 || InpMaxStructEvents<1 || InpMapRangeAtr<=0.0) return false;
   if(InpScenMaxDistAtr<=0.0 || InpDashCharW<0.0) return false;
   if(InpMinDispAtr<0.0 || InpMinFvgAtr<0.0 || InpMinZoneAtr<0.0 || InpMaxZoneAtr<=InpMinZoneAtr) return false;
   if(InpZoneLifeDays<=0.0 || InpApproachAtr<0.0 || InpApproachBars<2) return false;
   if(InpReactAtr<=0.0 || InpReactWindow<1 || InpAbsorbBars<2) return false;
   if(InpPatWeight<0.0 || InpPatWeight>2.0) return false;
   if(InpConfirmBars<1 || InpAcceptBars<1 || InpFlowDivBars<3 || InpFlowHistoryBars<0) return false;
   if(InpAsiaStart<0 || InpAsiaStart>23 || InpAsiaEnd<0 || InpAsiaEnd>24) return false;
   if(InpLondonStart<0 || InpLondonStart>23 || InpLondonEnd<0 || InpLondonEnd>24) return false;
   if(InpNYStart<0 || InpNYStart>23 || InpNYEnd<0 || InpNYEnd>24) return false;
   if(InpWStruct<0.0 || InpWBehav<0.0 || InpWLiq<0.0 || InpWFlow<0.0 ||
      InpWMtf<0.0 || InpWFund<0.0 || InpWExec<0.0) return false;
   if(InpWStruct+InpWBehav+InpWLiq+InpWFlow+InpWMtf+InpWFund+InpWExec<=0.0) return false;
   if(InpMaxShowZones<1 || InpFontSize<6) return false;
   if(InpAsServerGmtOffset!=99 && (InpAsServerGmtOffset<-12 || InpAsServerGmtOffset>14)) return false;
   if(InpAsAsiaStart<0 || InpAsAsiaStart>23 || InpAsAsiaEnd<0 || InpAsAsiaEnd>24) return false;
   if(InpAsLondonStart<0 || InpAsLondonStart>23 || InpAsLondonEnd<0 || InpAsLondonEnd>24) return false;
   if(InpAsNyStart<0 || InpAsNyStart>23 || InpAsNyEnd<0 || InpAsNyEnd>24) return false;
   if(InpAsHistoryBars<300 || InpAsH1Swing<1 || InpAsM5Swing<1 || InpAsAtrPeriod<1) return false;
   if(InpAsCloseBackBars<0 || InpAsMssBars<1 || InpAsExpiryBars<1 || InpAsNewsMin<0) return false;
   if(InpAsDispAtr<0.0 || InpAsMinFvgAtr<0.0 || InpAsSlBufAtr<0.0 || InpAsMinRR<0.5) return false;
   if(InpTrHistoryBars<1000 || InpTrEmaFast<2 || InpTrEmaSlow<=InpTrEmaFast || InpTrAdxPeriod<2) return false;
   if(InpTrWaitBars<1 || InpTrBreakBars<1 || InpTrMinRR<0.5 || InpTrTargetR<InpTrMinRR || InpTrZonesPerSide<1) return false;
   if(InpPdZoneAtr<=0.0 || InpGuideMin<1 || InpGuideMin>100) return false;
   if(InpTrAdxMin<0.0 || InpTrDispAtr<0.0 || InpTrSlBufAtr<0.0 || InpTrMinScore<0.0 || InpTrMinScore>100.0) return false;
   if(InpAsMinRR<0.5 || InpAsDispAtr<0.0 || InpAsMinFvgAtr<0.0 || InpAsSlBufAtr<0.0) return false;
   if(InpAsExpiryBars<1 || InpAsMssBars<1 || InpAsNewsMin<0 || InpAsCloseBackBars<0) return false;
   if(InpScenMinScore<0.0 || InpScenMinScore>100.0 || InpWatchMinScore<0.0 || InpWatchMinScore>100.0 ||
      InpMinTechScore<0.0 || InpMinTechScore>100.0 || InpMinRR<0.0) return false;
   if(InpMapMinScore<0.0 || InpMapMinScore>100.0 || InpStrongScore<0.0 || InpStrongScore>100.0 ||
      InpZoneAlertScore<0.0 || InpZoneAlertScore>100.0) return false;
   if(InpProfileHours<1 || InpProfileHours>168 || InpProfileBins<8 || InpProfileBins>512) return false;
   if(InpGmtOffsetOverride!=99 && (InpGmtOffsetOverride<-12 || InpGmtOffsetOverride>14)) return false;
   if(InpNewsLeadMin<0 || InpNewsLagMin<0 || InpConfirmFresh<1 || InpSweepRecency<1) return false;
   if(InpPickPerTf<1 || InpPickPerTf>CP_SLOTS) return false;
   if(InpPickMinProb<0.0 || InpPickMinProb>100.0 || InpPickRelMin<0.0 || InpPickRelMin>1.0) return false;
   if(InpPickMaxDistAtr<=0.0 || InpPickMaxAgeBars<10) return false;
   if(InpPickMergeOv<0.0 || InpPickMergeOv>1.0 || InpPickDupOv<0.0 || InpPickDupOv>1.0) return false;
   if(InpRailColW<40 || InpRailColW>240 || InpCleanX<0 || InpCleanY<0) return false;
   if(InpCleanFont<6 || InpCleanFont>16 || InpCleanStruct<0 || InpCleanStruct>12) return false;
   if(InpCleanCharW<0.0 || InpCleanCharW>40.0) return false;
   if(InpHistBlend<0.0 || InpHistBlend>1.0 || InpHistMinN<1) return false;
   if(InpMaxDistAtr<0.0 || InpApproachAtr<0.0 || InpImpulseVel<0.0 || InpImpulseEff<0.0 ||
      InpAbsorbVol<0.0 || InpAbsorbRange<0.0 || InpSweepMinWick<0.0 || InpSweepMinWick>1.0 ||
      InpSweepMinClose<0.0 || InpSweepMinClose>1.0) return false;
   return true;
}
int OnInit()
{
   if(!ValidInputs())
   {
      Print("GoldPOI v5: invalid input values.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(!BindBuf(0,b_state)  || !BindBuf(1,b_top)    || !BindBuf(2,b_bot)    || !BindBuf(3,b_score) ||
      !BindBuf(4,b_inval)  || !BindBuf(5,b_opp)    || !BindBuf(6,b_rr)     || !BindBuf(7,b_regime) ||
      !BindBuf(8,b_conf)   || !BindBuf(9,b_dq)     || !BindBuf(10,b_dTop)  || !BindBuf(11,b_dBot) ||
      !BindBuf(12,b_dScore)|| !BindBuf(13,b_sTop)  || !BindBuf(14,b_sBot)  || !BindBuf(15,b_sScore))
   {
      Print("GoldPOI v5: failed to bind indicator buffers.");
      return INIT_FAILED;
   }
   g_prefix="GPOI5_"+StringSubstr(InpInstanceID,0,16)+"_";
   IndicatorSetString(INDICATOR_SHORTNAME,"Gold POI v6 top2");
   IndicatorSetInteger(INDICATOR_DIGITS,_Digits);
   g_ready=false;
   g_needRetry=false;
   g_lastBarTime=0;
   g_lastBid=0.0;
   g_lastNewsWin=false;
   g_drawnZones=0; g_drawnLevels=0; g_drawnStruct=0; g_dashShown=0;
   g_dashBgW=0; g_dashBgH=0;
   g_nMap=0; ArrayResize(g_map,0);
   for(int k=0;k<GP_DASH_LINES;k++) { g_dashCache[k]=""; g_dashClr[k]=clrWhite; }
   DashInitMetrics();
   ArrayResize(g_alertKeys,0);
   g_alertHead=0;
   g_barsSincePrint=0;
   ScenInit(g_sc);
   ScenInit(g_scClosed);
   g_as.Reset();
   g_tr.Reset();
   GuideReset();
   g_cvOn=false;
   // v6 clean layer state
   if(ArraySize(g_pick)<GP_ENG*CP_SLOTS) ArrayResize(g_pick,GP_ENG*CP_SLOTS);
   for(int e0=0;e0<GP_ENG;e0++) g_pickCount[e0]=0;
   g_focusEng=-1; g_biasVal=0.0; g_usPick=0;
   g_drawnPicks=0; g_drawnSk=0; g_drawnLv=0; g_railChips=0; g_cpShown=0;
   g_railNeedPx=0; g_cpBudget=0; g_cpPanelRight=0; g_railLeftDrawn=0;
   for(int k0=0;k0<CP_ROWS;k0++)
   { g_cpCache[k0]=""; g_cpRaw[k0]=""; g_cpDrawn[k0]=""; g_cpWpx[k0]=0; g_cpClr[k0]=clrWhite; }
   CleanMetrics();
   EventSetMillisecondTimer(250);
   return INIT_SUCCEEDED;
}
void OnDeinit(const int reason)
{
   EventKillTimer();
   Comment("");
   if(g_cvOn) { g_cv.Destroy(); g_cvOn=false; }
   if(StringLen(g_prefix)>0) ObjectsDeleteAll(0,g_prefix,0,-1);
}
// The rail is pixel-anchored, so it must follow zoom/scroll/rescale.
// Throttled: heavy repaints during a drag would freeze the chart.
void OnChartEvent(const int id,const long &lparam,const double &dparam,const string &sparam)
{
   if(id!=CHARTEVENT_CHART_CHANGE) return;
   if(!g_ready || !InpCleanLayer) return;
   static uint lastMs=0;
   uint now=GetTickCount();
   if(lastMs!=0 && now-lastMs<180) return;
   lastMs=now;
   RenderPicks();
   RenderCleanPanel();
}
void OnTimer()
{
   if(!g_ready) return;
   static uint lastTk=0;
   uint tk=GetTickCount();
   if(lastTk==0 || tk-lastTk>=5000)
   {
      lastTk=tk;
      datetime now=TimeTradeServer();
      if(InpUsdMacro) RefreshUSD(now);
      UpdateFundamentals(now);
      g_newsWindow=USDNewsWindow(now);
      if(g_needRetry) RetryEngines();
      if(InpAsEnable && g_as.loaded && g_as.SyncNew(true)>0)
      {
         RenderAsiaSweep();
         RenderDashboard();
         double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
         if(bid>0.0) CheckAlerts(bid);
      }
   }
   if(InpTrEnable && g_tr.Sync())
   {
      UpdateGuide();
      RenderTrend();
      RenderGuide();
      RenderTrendDash();
      double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID);
      if(bid>0.0) CheckAlerts(bid);
   }
   LiveUpdate();
}
int OnCalculate(const int rates_total,const int prev_calculated,
                const datetime &time[],const double &open[],
                const double &high[],const double &low[],
                const double &close[],const long &tick_volume[],
                const long &volume[],const int &spread[])
{
   if(rates_total<200) return 0;
   ArraySetAsSeries(time,false);
   bool reset=(prev_calculated<=0 || prev_calculated>rates_total);
   datetime bt=time[rates_total-1];
   if(reset)
   {
      ClearAllBuffers();
      // A scroll back or a history download calls us with prev_calculated=0.
      // The analysis is still valid as long as no *new closed bar* appeared:
      // rebuilding four engines, the Asia model and the trend model for an
      // unchanged series only costs a freeze and re-creates every object.
      datetime lastClosed=(rates_total>=2)?time[rates_total-2]:0;
      bool sameSeries=(g_ready && g_eng[0].n>1 && g_eng[0].r[g_eng[0].n-1].time==lastClosed);
      if(!sameSeries) { g_ready=false; g_lastBarTime=0; }
      else            { g_lastBarTime=bt; }        // nothing new: no reload, no re-rank
   }
   else
   {
      for(int i=prev_calculated;i<rates_total;i++) ClearSlot(i);   // already-published slots stay
   }
   bool newBar=false;
   if(!g_ready)
   {
      if(InitEngines())
      {
         Comment("");
         g_ready=true;
         g_lastBarTime=bt;
         newBar=true;
         if(MQLInfoInteger(MQL_TESTER)!=0) LiveUpdate();
      }
      else
      {
         if(InpDashboard)
            Comment("GoldPOI v5: waiting for synchronized history on the chart timeframe...");
         return rates_total;
      }
   }
   else if(bt!=g_lastBarTime)
   {
      g_lastBarTime=bt;
      ProcessNewBar();
      newBar=true;
      if(MQLInfoInteger(MQL_TESTER)!=0 && InpTrEnable && g_tr.Sync()) { UpdateGuide(); RenderTrend(); RenderGuide(); RenderTrendDash(); }
      if(MQLInfoInteger(MQL_TESTER)!=0) LiveUpdate();
   }
   if(g_ready)
   {
      if(newBar && rates_total>=2) PublishSlotFrom(rates_total-2,g_scClosed);
      PublishSlotFrom(rates_total-1,g_sc);
   }
   return rates_total;
}
//+------------------------------------------------------------------+
