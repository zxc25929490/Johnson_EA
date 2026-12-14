//+------------------------------------------------------------------+
//|                                                MambaFx_SR_v9.mq5 |
//| MT5 EA port (backtestable) of the Pine v6 "MambaFx S/R v9".     |
//| v8 S/R boxes + manual trading keys + Day State / Day Risk.      |
//| No automatic entries. Use on a 5-minute US30 / NAS100 chart.     |
//+------------------------------------------------------------------+
#property copyright   "MambaFx S/R v9 (MT5 port)"
#property version     "9.39"
#property description "At the freeze time (default 06:25 Los Angeles) it looks back 24h, builds candidate zones from 15m (2-bar) and 5m (3-bar) swings,"
#property description "scores them with a logistic model and draws the best 2 above / 2 below price. Manual keys B/S/E/C and Day State / Day Risk panel."
#include <Trade\Trade.mqh>
#include "obtr_data_us30.mqh"
#include "obtr_data_nas.mqh"

enum ENUM_SRV_TZ
  {
   SRV_NY_PLUS7  = 0,   // Server = New York +7 (GMT+2/+3, follows US DST - most brokers)
   SRV_FIXED_GMT = 1    // Server = fixed GMT offset (no DST)
  };

enum ENUM_DAY_PROFILE
  {
   DAYP_AUTO  = 0,   // 依商品自動 (名稱含 NAS/USTEC/NDX/100 = NAS100, 否則 US30)
   DAYP_US30  = 1,   // US30 版 (已驗證的凍結規則)
   DAYP_NAS   = 2    // NAS100 版 (SHADOW / UNVALIDATED)
  };

enum ENUM_PLAN_SL_MODE
  {
   PLAN_SL_FILL_DISTANCE = 0, // 依實際成交價維持規劃停損距離
   PLAN_SL_ABSOLUTE      = 1  // 舊模式：使用規劃 SL 的固定價位
  };

input group "Risk 資金風險"
input double InpRiskMoney = 300.0; // 每筆資金風險金額（帳戶幣別，USD 帳戶即美元）
input bool   InpFixedRisk = true;  // B/S 使用上述風險金額，自動計算整數手數
input ENUM_PLAN_SL_MODE InpPlanSLMode = PLAN_SL_FILL_DISTANCE; // 規劃停損模式
input bool   InpSpreadStops = true; // SL/TP 以圖上 Bid 為準：多單不從 Ask 量，空單自動加點差

input group "Backtest 回測模式"
input bool InpBacktestMode = false; // ON：停用 P 與交易日記，使用下方固定手數（不套用 LOW/MID 比例）
input double InpBacktestLots = 1.0; // 回測模式每筆固定手數（須符合券商手數間距）

input group "Day Size 日狀態下單比例（HIGH = 100%）"
input double InpLowLotsPct = 50.0; // LOW 手數為一般 HIGH 的幾 %（0 < % <= 100）
input double InpMidLotsPct = 100.0; // MID 手數為一般 HIGH 的幾 %（0 < % <= 100）

input group "Version 版本 (US30 / NAS100)"
input ENUM_DAY_PROFILE InpDayProfile = DAYP_AUTO; // ★ 選擇版本：US30 或 NAS100

input group "Timing 時間"
input ENUM_SRV_TZ InpSrvTz    = SRV_NY_PLUS7; // 券商伺服器時區
input int         InpSrvGmt   = 2;            // 伺服器 GMT 偏移 (只在固定 GMT 模式使用)
input int         InpFrzH     = 6;            // 凍結 時 (洛杉磯時間)
input int         InpFrzM     = 25;           // 凍結 分
input bool        InpLiveMode = false;        // Live 模式：每根K重算 (以當下為準)
input bool        InpKeepHist = false;        // 保留前幾天的方框

input group "Rule 規則"
input int    InpNAbove  = 2;     // 價格上方方框數 (0-4)
input int    InpNBelow  = 2;     // 價格下方方框數 (0-4)
input double InpMaxDist = 8.0;   // 與價格最大距離 (x 15m 振幅中位數)
input double InpMinPts  = 0.0;   // 方框最小厚度 (價格單位, 0 = 依商品自動)
input double InpMaxPts  = 0.0;   // 方框最大厚度 (價格單位, 0 = 依商品自動)
input bool   InpShowAll = false; // 其他候選區也以淡色畫出
input bool   InpShowLbl = true;  // 顯示標籤

input group "Trading 下單"
input long   InpMagic   = 90909;         // Magic number (手動單用 Magic+1)

input group "Day State 日狀態 / Day Risk"
input bool   InpDayShow = true;          // 顯示 DAY / DAY RISK 面板
input int    InpDayLb   = 110;           // 往回抓幾個日曆天來湊 60 個交易日
input bool   InpLocalShow = true;        // 顯示 LOCAL (Local Activity, 美東 09:30-10:00)

input group "Tick Speed 逐筆速度"
input bool   InpSpeedShow  = true;   // 顯示 Tick pts/s 標籤
input double InpSpeedPoint = 1.0;    // Point Size (1 點 = 價格多少)
input double InpSpeedThr   = 10.0;   // 高亮閥值 (pts/s)
input int    InpSpeedOff   = 1;      // 標籤向右偏移 (根K)
input bool   InpSpeedShift = true;   // 自動把圖表右側留白 (避免標籤被價格軸切掉)

input group "Manual Keys 手動快捷鍵 (B買 S賣 E保本 C全平)"
input bool   InpKeys     = true;    // 啟用鍵盤手動下單 (圖表要先點一下取得焦點)
input double InpManLots  = 0.10;    // 手動手數
input double InpManSL    = 50.0;    // 手動 SL 距離 (價格單位, 0 = 不設)
input double InpManRR    = 3.0;     // 單一 TP = SL x 此倍數 (預設 3 = 盈虧比 1:3, 0 = 不設TP)；分批平倉關閉時使用
input bool   InpDragLines = true;   // 持倉的 SL / TP 畫成線，用鍵盤移動 (1=切換 SL/TP, W/X 或 ↑/↓ 上下移)
input double InpNudge     = 0.0;    // 每按一下移動多少 (價格單位, 0 = 自動: US30 5, NAS 2)

input group "Order Guard 下單保護"
input int    InpGuardN      = 3;     // 時間窗內最多幾張手動單 (超過就擋下並警告, 0 = 關)
input int    InpGuardMs     = 5000;  // 時間窗 (毫秒, 5000 = 5 秒)
input bool   InpIgnoreRepeat = true; // 忽略按住不放的自動連發 (只認第一下)
input int    InpManMaxPos   = 0;     // 手動單同時最多持倉 (0 = 不限)
input bool   InpChartSwitch = true;  // ← / → 切換到上一個 / 下一個掛著此 EA 的視窗 (取代 MT5 原本的方向鍵捲動)

input group "Auto Breakeven 自動保本"
input bool   InpBE       = true;   // 獲利達到 +R 時自動把 SL 移到進場價
input double InpBE_R     = 1.0;    // 觸發倍數 (R, 1R = 進場價到初始 SL 的距離)
input double InpBE_Off   = 0.0;    // 保本位移 (價格單位, 例 1 = 進場價再多鎖 1 點)
input bool   InpBE_All   = false;  // 也套用到非本 EA 下的單 (一鍵 / 手機下單)

input group "Partial Take Profit 分批平倉 (3 段)"
input bool   InpPTP      = false;  // 啟用分批平倉 (預設關閉：單一 TP 用 InpManRR，1R 由自動保本處理)
input double InpTP1_R    = 1.0;    // TP1 觸發 (R)
input double InpTP1_Frac = 0.5;    // TP1 平倉比例 (佔初始手數, 0.5 = 50%)
input double InpTP2_R    = 2.0;    // TP2 觸發 (R)
input double InpTP2_Frac = 0.1;    // TP2 平倉比例 (佔初始手數, 0.1 = 10%)
input double InpTP3_R    = 3.0;    // TP3 觸發 (R)：剩餘全部平倉

input group "Colors 顏色"
input color InpCol1     = C'0,200,140';    // 每側最佳
input int   InpTr1      = 62;              // 每側最佳 透明度 %
input color InpCol2     = C'41,182,246';   // 每側第二
input int   InpTr2      = 78;              // 每側第二 透明度 %
input color InpCol3     = C'255,193,7';    // 每側第三以後
input int   InpTr3      = 82;              // 每側第三以後 透明度 %
input color InpColFaint = C'176,190,197';  // 其他候選
input int   InpTrFaint  = 90;              // 其他候選 透明度 %
input int   InpFontSize = 8;               // 字體大小

// ---------- model (logistic, standardised features) ----------
double MU[11] = {0.284981, 0.313222, 2.078068, 0.481386, 1.138639, 0.458280, 0.051348, 0.206675, 2.747112, 3.414634, 0.101412};
double SD[11] = {0.451405, 0.463804, 0.879827, 0.499653, 1.207075, 0.498256, 0.220706, 0.404920, 1.472548, 1.846856, 0.301874};
double WT[11] = {0.651470, 0.527824, -0.256113, 0.406811, 0.059480, 0.284794, 0.222792, -0.127176, 0.180609, 0.166256, 0.229553};
const double BIAS = -2.238638;

#define PFX       "MambaV9_"
#define MAX_BOXES 100
#define FONT      "Microsoft YaHei"

// symbol-dependent settings
bool   g_isNas;
double g_minPts, g_maxPts;
int    g_tfSec, g_nAbove, g_nBelow;

CTrade g_trade;
MqlRates g_rt[];
datetime g_tt[]; double g_oo[], g_hh[], g_ll[], g_cc[]; long g_vv[];
datetime g_lastProcT = 0;

// stores of closed bars: chart bars (5m) + self-built 15m bars
datetime T5[];  double O5[],  H5[],  L5[],  C5[];
datetime T15[]; double O15[], H15[], L15[], C15[];

// candidate store
double   cTop[], cBot[];
double   g_planSeedTop[2], g_planSeedBot[2]; // primary lower support / upper resistance
string   g_entryBoxes="",g_entryBoxMode="";
datetime g_entryBoxAt=0;
datetime cT[];
int      cKind[], cSec[];

// drawing
string   g_all[], g_prov[];
long     g_objId = 0;
datetime g_rightT = 0;

// state
int      g_doneDay = -1;
int      g_lastProc = -1;
datetime g_lastBarTime = 0;
bool     g_live = false;
bool     g_kbCtrlWas = true;   // chart keyboard control before the EA took the arrow keys

//+------------------------------------------------------------------+
template<typename T>
void Push(T &a[], T v)
  {
   int n = ArraySize(a);
   ArrayResize(a, n + 1, 256);
   a[n] = v;
  }

bool Includes(const int &a[], int v)
  {
   for(int i = 0; i < ArraySize(a); i++)
      if(a[i] == v)
         return true;
   return false;
  }

double Median(const double &a[])
  {
   int n = ArraySize(a);
   double b[];
   ArrayCopy(b, a);
   ArraySort(b);
   return (n % 2 == 1) ? b[n / 2] : (b[n / 2 - 1] + b[n / 2]) / 2.0;
  }

// stable sort of indices by key, descending
void SortIdxDesc(const double &k[], int &idx[])
  {
   int n = ArraySize(k);
   ArrayResize(idx, n);
   for(int i = 0; i < n; i++)
      idx[i] = i;
   for(int i = 1; i < n; i++)
     {
      int v = idx[i];
      int j = i - 1;
      while(j >= 0 && k[idx[j]] < k[v])
        {
         idx[j + 1] = idx[j];
         j--;
        }
      idx[j + 1] = v;
     }
  }

// blend a colour with the chart background: transp 0 = opaque, 100 = invisible
color Blend(color c, int transp)
  {
   color bg = (color)ChartGetInteger(0, CHART_COLOR_BACKGROUND);
   double a = MathMax(0, MathMin(75, transp)) / 100.0;
   int ci = (int)c, bi = (int)bg;
   int r = (int)MathRound((ci & 0xFF) * (1 - a) + (bi & 0xFF) * a);
   int g = (int)MathRound(((ci >> 8) & 0xFF) * (1 - a) + ((bi >> 8) & 0xFF) * a);
   int b = (int)MathRound(((ci >> 16) & 0xFF) * (1 - a) + ((bi >> 16) & 0xFF) * a);
   return (color)(r | (g << 8) | (b << 16));
  }

// ---------- time zone: server <-> Los Angeles ----------
datetime NthSunday(int y, int mon, int n)
  {
   MqlDateTime d;
   ZeroMemory(d);
   d.year = y;
   d.mon = mon;
   d.day = 1;
   datetime t = StructToTime(d);
   MqlDateTime x;
   TimeToStruct(t, x);
   int add = (7 - x.day_of_week) % 7;
   return t + (add + 7 * (n - 1)) * 86400;
  }

bool IsUsDst(datetime local)
  {
   MqlDateTime d;
   TimeToStruct(local, d);
   datetime st = NthSunday(d.year, 3, 2) + 2 * 3600;
   datetime en = NthSunday(d.year, 11, 1) + 2 * 3600;
   return local >= st && local < en;
  }

datetime SrvToLA(datetime s)
  {
   if(InpSrvTz == SRV_NY_PLUS7)
      return s - 10 * 3600;
   datetime laStd = s - InpSrvGmt * 3600 - 8 * 3600;
   return IsUsDst(laStd) ? laStd + 3600 : laStd;
  }

datetime LAToSrv(datetime la)
  {
   if(InpSrvTz == SRV_NY_PLUS7)
      return la + 10 * 3600;
   datetime utc = la + 8 * 3600 - (IsUsDst(la) ? 3600 : 0);
   return utc + InpSrvGmt * 3600;
  }

int DayKey(datetime srv)
  {
   MqlDateTime d;
   TimeToStruct(SrvToLA(srv), d);
   return d.year * 10000 + d.mon * 100 + d.day;
  }

datetime FreezeTs(datetime srv)
  {
   long la = (long)SrvToLA(srv);
   datetime mid = (datetime)(la - la % 86400);
   return LAToSrv(mid + InpFrzH * 3600 + InpFrzM * 60);
  }

void DeleteList(string &list[])
  {
   for(int i = 0; i < ArraySize(list); i++)
      ObjectsDeleteAll(0, list[i]);
   ArrayResize(list, 0);
  }

void CapList(string &list[], int cap)
  {
   while(ArraySize(list) > cap)
     {
      ObjectsDeleteAll(0, list[0]);
      ArrayRemove(list, 0, 1);
     }
  }

void SetCommon(string nm)
  {
   ObjectSetInteger(0, nm, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, nm, OBJPROP_HIDDEN, true);
  }

void MakeText(string nm, datetime t, double p, string txt, color col, ENUM_ANCHOR_POINT anchor)
  {
   ObjectCreate(0, nm, OBJ_TEXT, 0, t, p);
   ObjectSetString(0, nm, OBJPROP_TEXT, txt);
   ObjectSetString(0, nm, OBJPROP_FONT, FONT);
   ObjectSetInteger(0, nm, OBJPROP_FONTSIZE, InpFontSize);
   ObjectSetInteger(0, nm, OBJPROP_COLOR, col);
   ObjectSetInteger(0, nm, OBJPROP_ANCHOR, anchor);
   SetCommon(nm);
  }

void MakeLine(string nm, datetime t1, datetime t2, double p, color col, ENUM_LINE_STYLE st)
  {
   ObjectCreate(0, nm, OBJ_TREND, 0, t1, p, t2, p);
   ObjectSetInteger(0, nm, OBJPROP_COLOR, col);
   ObjectSetInteger(0, nm, OBJPROP_STYLE, st);
   ObjectSetInteger(0, nm, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, nm, OBJPROP_RAY_LEFT, false);
   SetCommon(nm);
  }

// box extended to the right edge: filled rectangle (background) + border rectangle + right-aligned text
void DrawBox(datetime tLeft, double top, double bot, color col, int transp, string txt, bool prov, bool faint)
  {
   string base = PFX + "B" + IntegerToString(g_objId++) + "_";
   string f = base + "f", b = base + "b", t = base + "t";
   ObjectCreate(0, f, OBJ_RECTANGLE, 0, tLeft, top, g_rightT, bot);
   ObjectSetInteger(0, f, OBJPROP_FILL, true);
   ObjectSetInteger(0, f, OBJPROP_BACK, true);
   ObjectSetInteger(0, f, OBJPROP_COLOR, Blend(col, transp));
   SetCommon(f);
   ObjectCreate(0, b, OBJ_RECTANGLE, 0, tLeft, top, g_rightT, bot);
   ObjectSetInteger(0, b, OBJPROP_FILL, false);
   ObjectSetInteger(0, b, OBJPROP_BACK, false);
   ObjectSetInteger(0, b, OBJPROP_COLOR, Blend(col, faint ? 40 : 0));
   SetCommon(b);
   if(InpShowLbl && txt != "")
      MakeText(t, g_rightT, (top + bot) / 2.0, txt, col, ANCHOR_RIGHT);
   if(prov)
      Push(g_prov, base);
   else
     {
      Push(g_all, base);
      CapList(g_all, MAX_BOXES);
     }
  }

void ExtendList(const string &list[])
  {
   for(int i = 0; i < ArraySize(list); i++)
     {
      ObjectSetInteger(0, list[i] + "f", OBJPROP_TIME, 1, g_rightT);
      ObjectSetInteger(0, list[i] + "b", OBJPROP_TIME, 1, g_rightT);
      if(ObjectFind(0, list[i] + "t") >= 0)
         ObjectSetInteger(0, list[i] + "t", OBJPROP_TIME, 0, g_rightT);
     }
  }

// ---------- stores ----------
// 5m store = the last cap5 closed chart bars up to iConf.
// 15m store = the last 110 completed 15m buckets built from chart bars (the bucket holding iConf is still in progress, so excluded).
void BuildStores(const datetime &t[], const double &o[], const double &h[], const double &l[], const double &c[], int iConf)
  {
   int cap5 = (int)(24 * 3600 / MathMax(g_tfSec, 60)) + 60;
   int s5 = MathMax(0, iConf - cap5 + 1);
   int n5 = iConf - s5 + 1;
   ArrayResize(T5, n5);
   ArrayResize(O5, n5);
   ArrayResize(H5, n5);
   ArrayResize(L5, n5);
   ArrayResize(C5, n5);
   for(int k = 0; k < n5; k++)
     {
      T5[k] = t[s5 + k];
      O5[k] = o[s5 + k];
      H5[k] = h[s5 + k];
      L5[k] = l[s5 + k];
      C5[k] = c[s5 + k];
     }
   long tc = (long)t[iConf];
   datetime curB = (datetime)(tc - tc % 900);
   datetime bt[];
   double bo[], bh[], bl[], bc[];
   int nb = 0;
   for(int j = iConf; j >= 0; j--)
     {
      long tj = (long)t[j];
      datetime b = (datetime)(tj - tj % 900);
      if(b == curB)
         continue;
      if(nb == 0 || b != bt[nb - 1])
        {
         if(nb == 110)
            break;
         nb++;
         ArrayResize(bt, nb);
         ArrayResize(bo, nb);
         ArrayResize(bh, nb);
         ArrayResize(bl, nb);
         ArrayResize(bc, nb);
         bt[nb - 1] = b;
         bo[nb - 1] = o[j];
         bh[nb - 1] = h[j];
         bl[nb - 1] = l[j];
         bc[nb - 1] = c[j];
        }
      else
        {
         bo[nb - 1] = o[j];
         bh[nb - 1] = MathMax(bh[nb - 1], h[j]);
         bl[nb - 1] = MathMin(bl[nb - 1], l[j]);
        }
     }
   ArrayResize(T15, nb);
   ArrayResize(O15, nb);
   ArrayResize(H15, nb);
   ArrayResize(L15, nb);
   ArrayResize(C15, nb);
   for(int k = 0; k < nb; k++)
     {
      int s = nb - 1 - k;
      T15[k] = bt[s];
      O15[k] = bo[s];
      H15[k] = bh[s];
      L15[k] = bl[s];
      C15[k] = bc[s];
     }
  }

int FirstIdx(const datetime &arrT[], datetime tmin)
  {
   int n = ArraySize(arrT);
   for(int i = 0; i < n; i++)
      if(arrT[i] >= tmin)
         return i;
   return n;
  }

// zone of a swing: outer edge = 2nd most extreme 5m wick tip within -30min..+bar+30min, inner edge = median body edge of the bars near that tip
bool ZoneFor(datetime tb, int sec, int kind, double &top, double &bot)
  {
   double tips[];
   int n = ArraySize(T5);
   datetime a = tb - 1800, z = tb + sec + 1800;
   for(int i = 0; i < n; i++)
      if(T5[i] >= a && T5[i] < z)
         Push(tips, kind == 1 ? H5[i] : L5[i]);
   int m = ArraySize(tips);
   if(m == 0)
      return false;
   ArraySort(tips);
   double outer = (kind == 1) ? (m > 1 ? tips[m - 2] : tips[m - 1]) : (m > 1 ? tips[1] : tips[0]);
   double bodies[];
   for(int i = 0; i < n; i++)
      if(T5[i] >= a && T5[i] < z)
        {
         if(kind == 1 && H5[i] >= outer - g_maxPts)
            Push(bodies, MathMax(O5[i], C5[i]));
         if(kind == -1 && L5[i] <= outer + g_maxPts)
            Push(bodies, MathMin(O5[i], C5[i]));
        }
   if(kind == 1)
     {
      double inner = ArraySize(bodies) > 0 ? Median(bodies) : outer - g_minPts;
      inner = MathMax(MathMin(inner, outer - g_minPts), outer - g_maxPts);
      top = outer;
      bot = inner;
     }
   else
     {
      double inner = ArraySize(bodies) > 0 ? Median(bodies) : outer + g_minPts;
      inner = MathMin(MathMax(inner, outer + g_minPts), outer + g_maxPts);
      top = inner;
      bot = outer;
     }
   return true;
  }

void AddCand(double tp, double bt, datetime t, int kind, int sec)
  {
   Push(cTop, tp);
   Push(cBot, bt);
   Push(cT, t);
   Push(cKind, kind);
   Push(cSec, sec);
  }

void AddSwings(const datetime &aT[], const double &aH[], const double &aL[], int k, int sec, int i0)
  {
   int n = ArraySize(aT);
   if(n - i0 <= 3)
      return;
   for(int i = i0; i <= n - 2; i++)
     {
      int lo = MathMax(i0, i - k);
      int hi = MathMin(n - 1, i + k);
      bool isH = true, isL = true;
      for(int j = lo; j <= hi; j++)
        {
         if(aH[j] > aH[i])
            isH = false;
         if(aL[j] < aL[i])
            isL = false;
        }
      double tp, bt;
      if(isH && ZoneFor(aT[i], sec, 1, tp, bt))
         AddCand(tp, bt, aT[i], 1, sec);
      if(isL && ZoneFor(aT[i], sec, -1, tp, bt))
         AddCand(tp, bt, aT[i], -1, sec);
     }
  }

// ---------- compute + draw ----------
void Compute(bool prov, datetime nowT)
  {
   g_entryBoxes=""; g_entryBoxMode=prov ? "provisional" : "frozen"; g_entryBoxAt=TimeCurrent();
   int n5 = ArraySize(T5), n15 = ArraySize(T15);
   int i05 = FirstIdx(T5, nowT - 86400);
   int i15 = FirstIdx(T15, nowT - 86400);
   // median 15m range of the last 64 bars
   double rng[];
   for(int i = MathMax(0, n15 - 64); i < n15; i++)
      Push(rng, H15[i] - L15[i]);
   if(ArraySize(rng) == 0)
      return;
   double med = Median(rng);
   if(!(med > 0) || n5 - i05 <= 30)
      return;
   double last = C5[n5 - 1];
   ArrayResize(cTop, 0);
   ArrayResize(cBot, 0);
   ArrayResize(cT, 0);
   ArrayResize(cKind, 0);
   ArrayResize(cSec, 0);
   AddSwings(T15, H15, L15, 2, 900, i15);
   AddSwings(T5, H5, L5, 3, 300, i05);
   int nC = ArraySize(cT);

   // dedupe: newest first (15m before 5m on ties); an overlapping older zone is absorbed and counts as a stacked swing
   double keys[];
   ArrayResize(keys, nC);
   for(int i = 0; i < nC; i++)
      keys[i] = (double)cT[i] * 2.0 + (cSec[i] == 900 ? 1.0 : 0.0);
   int idx[];
   SortIdxDesc(keys, idx);
   double kT[], kB[];
   datetime kTime[];
   int kKind[], kSec[], kClS[], kClA[];
   for(int q = 0; q < nC; q++)
     {
      int i = idx[q];
      double tp = cTop[i], bt = cBot[i];
      int kd = cKind[i];
      bool absorbed = false;
      for(int z = 0; z < ArraySize(kT); z++)
         if(MathMin(tp, kT[z]) - MathMax(bt, kB[z]) > -1.0)
           {
            absorbed = true;
            kClA[z]++;
            if(kd == kKind[z])
               kClS[z]++;
           }
      if(!absorbed)
        {
         Push(kT, tp);
         Push(kB, bt);
         Push(kTime, cT[i]);
         Push(kKind, kd);
         Push(kSec, cSec[i]);
         Push(kClS, 1);
         Push(kClA, 1);
        }
     }
   int nk = ArraySize(kT);

   // 3h / 24h extremes of the 5m bars
   bool has3 = false;
   double hi3 = 0, lo3 = 0, hi24 = H5[i05], lo24 = L5[i05];
   for(int i = i05; i < n5; i++)
     {
      hi24 = MathMax(hi24, H5[i]);
      lo24 = MathMin(lo24, L5[i]);
      if(T5[i] >= nowT - 3 * 3600)
        {
         hi3 = has3 ? MathMax(hi3, H5[i]) : H5[i];
         lo3 = has3 ? MathMin(lo3, L5[i]) : L5[i];
         has3 = true;
        }
     }

   double dist[], score[];
   ArrayResize(dist, nk);
   ArrayResize(score, nk);
   double f[11];
   for(int z = 0; z < nk; z++)
     {
      double tp = kT[z], bt = kB[z];
      datetime tz0 = kTime[z];
      int kd = kKind[z];
      double d = ((tp + bt) / 2.0 - last) / med;
      dist[z] = d;
      double age = (double)(nowT - tz0) / 3600.0;
      double tol = 0.25 * (tp - bt);
      bool brk = false, prevTouch = false;
      double brkAge = 99.0;
      int ev = 0;
      for(int i = 0; i < n15; i++)
        {
         datetime t15 = T15[i];
         if(t15 > tz0 + 900)
           {
            double c15 = C15[i];
            if(!brk && (kd == 1 ? c15 > tp : c15 < bt))
              {
               brk = true;
               brkAge = (double)(nowT - t15 - 900) / 3600.0;
              }
            bool touch = H15[i] >= bt - tol && L15[i] <= tp + tol;
            if(touch && !prevTouch)
               ev++;
            prevTouch = touch;
           }
        }
      bool ext3 = has3 && (kd == 1 ? (tp >= hi3 - 0.000000001 || MathAbs(tp - hi3) <= 0.25 * med)
                                   : (bt <= lo3 + 0.000000001 || MathAbs(bt - lo3) <= 0.25 * med));
      bool ext24 = kd == 1 ? (tp >= hi24 - 0.000000001 || MathAbs(tp - hi24) <= 0.25 * med)
                           : (bt <= lo24 + 0.000000001 || MathAbs(bt - lo24) <= 0.25 * med);
      double ad = MathAbs(d);
      f[0]  = ad < 2 ? 1.0 : 0.0;
      f[1]  = (ad >= 2 && ad < 5) ? 1.0 : 0.0;
      f[2]  = MathLog(1 + age);
      f[3]  = brk ? 0.0 : 1.0;
      f[4]  = MathMin(ev, 4) * 1.0;
      f[5]  = ext3 ? 1.0 : 0.0;
      f[6]  = ext24 ? 1.0 : 0.0;
      f[7]  = kSec[z] == 900 ? 1.0 : 0.0;
      f[8]  = MathMin(kClS[z], 5) * 1.0;
      f[9]  = MathMin(kClA[z], 6) * 1.0;
      f[10] = (brk && brkAge < 2) ? 1.0 : 0.0;
      double s = BIAS;
      for(int m = 0; m < 11; m++)
         s += (f[m] - MU[m]) / SD[m] * WT[m];
      score[z] = 1.0 / (1.0 + MathExp(-s));
     }

   ArrayInitialize(g_planSeedTop,0); ArrayInitialize(g_planSeedBot,0);
   // pick the best nAbove boxes above price and the best nBelow boxes below price (within the distance limit)
   int picked[];
   for(int sd0 = 0; sd0 < 2; sd0++)
     {
      int kmax = sd0 == 0 ? g_nAbove : g_nBelow;
      for(int r = 1; r <= kmax; r++)
        {
         int bz = -1;
         double bs = -1.0;
         for(int z = 0; z < nk; z++)
           {
            bool isAbove = dist[z] > 0;
            if((sd0 == 0 ? isAbove : !isAbove) && MathAbs(dist[z]) < InpMaxDist && !Includes(picked, z) && score[z] > bs)
              {
               bs = score[z];
               bz = z;
              }
           }
         if(bz < 0)
            continue;
         Push(picked, bz);
         if(r==1)
           {
            int planSide=sd0; // BUY uses upper box; SELL uses lower box.
            g_planSeedTop[planSide]=kT[bz];
            g_planSeedBot[planSide]=kB[bz];
           }
         color col = r == 1 ? InpCol1 : r == 2 ? InpCol2 : InpCol3;
         int tr = r == 1 ? InpTr1 : r == 2 ? InpTr2 : InpTr3;
         string txt = (sd0 == 0 ? "上#" : "下#") + IntegerToString(r) + " " + DoubleToString(MathRound(bs * 100), 0) + "% "
                      + DoubleToString(kB[bz], _Digits) + "-" + DoubleToString(kT[bz], _Digits);
         if(g_entryBoxes!="") g_entryBoxes+=";";
         g_entryBoxes+=(sd0==0 ? "upper" : "lower")+IntegerToString(r)+","+DoubleToString(kB[bz],_Digits)+","+DoubleToString(kT[bz],_Digits)+","+DoubleToString(bs*100,2);
         DrawBox(kTime[bz], kT[bz], kB[bz], col, tr, txt, prov, false);
        }
     }

   if(InpShowAll)
      for(int z = 0; z < nk; z++)
         if(MathAbs(dist[z]) < InpMaxDist && !Includes(picked, z))
           {
            DrawBox(kTime[z], kT[z], kB[z], InpColFaint, InpTrFaint, DoubleToString(MathRound(score[z] * 100), 0) + "%", prov, true);
           }
  }

int CountOpen()
  {
   int n = 0;
   for(int k = PositionsTotal() - 1; k >= 0; k--)
     {
      if(PositionGetSymbol(k) != _Symbol)
         continue;
      long mg = PositionGetInteger(POSITION_MAGIC);
      if(mg == InpMagic || mg == InpMagic + 1)
         n++;
     }
   return n;
  }

// per closed bar: freeze the day's boxes at the freeze time
void ProcessBar(int i, const datetime &t[], const double &o[], const double &h[], const double &l[], const double &c[])
  {
   datetime closeT = t[i] + g_tfSec;
   int dk = DayKey(t[i]);
   datetime frz = FreezeTs(t[i]);

   if(!InpLiveMode && closeT >= frz && closeT - g_tfSec < frz && dk != g_doneDay)
     {
      if(!InpKeepHist)
         DeleteList(g_all);
      DeleteList(g_prov);
      BuildStores(t, o, h, l, c, i);
      Compute(false, closeT);
      g_doneDay = dk;
     }
  }

void ResetAll()
  {
   ObjectsDeleteAll(0, PFX);
   ArrayResize(g_all, 0);
   ArrayResize(g_prov, 0);
   g_doneDay = -1;
   g_lastProc = -1;
   g_lastBarTime = 0;
   g_lastProcT = 0;     // an EA keeps its globals when inputs change (F7): replay the bars so today's boxes are rebuilt
   g_live = false;
   ResetLateState();
  }

//+------------------------------------------------------------------+
#include "TradingPanel_MT5.mqh"
#include "DaySizing_MT5.mqh"
#include "PlanState_MT5.mqh"
#include "PositionDrag_MT5.mqh"
#include "DragRouter_MT5.mqh"
#include "PlanEntryInput_MT5.mqh"
#include "TickSpeedOverlay_MT5.mqh"
#include "SpeedCalibration_MT5.mqh"
#include "ManualExecution_MT5.mqh"
#include "ManualSend_MT5.mqh"
#include "SpreadStops_MT5.mqh"
#include "DailyLock_MT5.mqh"
#include "BreakoutSim_MT5.mqh"
#include "PriceTape_MT5.mqh"
#include "TVDrawings_MT5.mqh"

int OnInit()
  {
   if(!MathIsValidNumber(InpLowLotsPct) || InpLowLotsPct<=0 || InpLowLotsPct>100 ||
      !MathIsValidNumber(InpMidLotsPct) || InpMidLotsPct<=0 || InpMidLotsPct>100)
     { Print("LOW / MID 手數比例必須大於 0 且不超過 100"); return INIT_PARAMETERS_INCORRECT; }
   g_isNas = StringFind(_Symbol, "NAS") >= 0 || StringFind(_Symbol, "USTEC") >= 0 || StringFind(_Symbol, "NDX") >= 0 || StringFind(_Symbol, "100") >= 0;
   g_minPts = InpMinPts > 0 ? InpMinPts : (g_isNas ? 4.0 : 6.0);
   g_maxPts = InpMaxPts > 0 ? InpMaxPts : (g_isNas ? 12.0 : 14.0);
   g_nAbove = MathMax(0, MathMin(4, InpNAbove));
   g_nBelow = MathMax(0, MathMin(4, InpNBelow));
   g_tfSec  = PeriodSeconds();

   if(_Period != PERIOD_M5)
      Print("MambaFx S/R v9: built for a 5-minute chart; current timeframe is ", EnumToString(_Period));
   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetTypeFillingBySymbol(_Symbol);
   ResetAll();
   ArrayResize(g_manualExec,0);
   if(g_manualSend.account!=AccountInfoInteger(ACCOUNT_LOGIN))
     { ZeroMemory(g_manualSend); g_manualSendReadyAt=0; }
   DayLoadResearch(DayIsNas());
   LocalLoadResearch(DayIsNas());
   if(TN_Enable && !InpBacktestMode)
      TN_Init();
   else if(!MQLInfoInteger(MQL_TESTER))
      EventSetTimer(1);
   if((InpChartSwitch || InpFixedRisk || InpDragLines) && !MQLInfoInteger(MQL_TESTER))
     {
      g_kbCtrlWas = (bool)ChartGetInteger(0, CHART_KEYBOARD_CONTROL);
      ChartSetInteger(0, CHART_KEYBOARD_CONTROL, false);
     }
   SpeedOverlayInit();
   TVInit();
   SpeedCalClose();
   LiveDragInit();
   bool reopenPlan=false;
   PlanStateRestore(reopenPlan);
   if(!InpBacktestMode && InpFixedRisk && reopenPlan) PlanOpen(); else PlanRefresh();
   ShowRR();
   ManualSendStatus();
   DailyLockRefresh();
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   LocalDeinit();
   if(tvEnabled) ObjectsDeleteAll(0,"TN.import.");
   SpeedCalClose();
   PlanStateSave(reason);
   PlanCancel();
   LiveDragDeinit();
   SpeedOverlayDeinit();
   if((InpChartSwitch || InpFixedRisk || InpDragLines) && !MQLInfoInteger(MQL_TESTER))
      ChartSetInteger(0, CHART_KEYBOARD_CONTROL, g_kbCtrlWas);
   if(TN_Enable && !InpBacktestMode)
      TN_Deinit();
   else
      EventKillTimer();
   if(!MQLInfoInteger(MQL_TESTER))
      ObjectsDeleteAll(0, PFX);
   Comment("");
  }

// ---------- draggable SL / TP lines ----------
// Each open position gets solid SL (red) / TP (green) lines.
// PositionDrag_MT5 handles direct mouse preview; only mouse release submits a broker modification.
int g_selKind = 1;   // 1 = SL line selected, 2 = TP line selected
string g_lvN[];
double g_lvV[];   // last price synced with the position
double g_lvP[];   // pending dragged price seen on the previous tick

int LvIdx(const string n)
  {
   for(int i = 0; i < ArraySize(g_lvN); i++)
      if(g_lvN[i] == n)
         return i;
   return -1;
  }

void LvDrop(const string n)
  {
   ObjectDelete(0, n);
   int i = LvIdx(n);
   if(i >= 0)
     {
      ArrayRemove(g_lvN, i, 1);
      ArrayRemove(g_lvV, i, 1);
      ArrayRemove(g_lvP, i, 1);
     }
  }

void SyncLevel(const string name, ulong ticket, bool isBuy, bool isSL, double posSL, double posTP, color col)
  {
   if(g_liveDragging && name==g_liveDragName)
     { ObjectSetDouble(0,name,OBJPROP_PRICE,g_liveDragPreview); return; }
   double posPx = isSL ? posSL : posTP;
   if(posPx <= 0)
     {
      if(ObjectFind(0, name) >= 0)
         LvDrop(name);
      return;
     }
   int i = LvIdx(name);
   if(ObjectFind(0, name) < 0 || i < 0)
     {
      ObjectDelete(0, name);
      ObjectCreate(0, name, OBJ_HLINE, 0, 0, posPx);
      ObjectSetInteger(0, name, OBJPROP_COLOR, col);
      ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_SOLID);
      ObjectSetInteger(0, name, OBJPROP_WIDTH, 2);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_SELECTED, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
      ObjectSetString(0, name, OBJPROP_TOOLTIP, (isSL ? "SL #" : "TP #") + (string)ticket );
      int n = ArraySize(g_lvN);
      ArrayResize(g_lvN, n + 1);
      ArrayResize(g_lvV, n + 1);
      ArrayResize(g_lvP, n + 1);
      g_lvN[n] = name;
      g_lvV[n] = posPx;
      g_lvP[n] = 0;
      return;
     }
   ObjectSetInteger(0, name, OBJPROP_WIDTH, (isSL == (g_selKind == 1)) ? 3 : 2);
   // The direct-drag handler is the only path that submits mouse modifications.
   // Synchronization reflects broker state and never interprets a preview as a second trade request.
   ObjectSetDouble(0,name,OBJPROP_PRICE,posPx);
   g_lvV[i]=posPx;
   g_lvP[i]=0;
  }
// risk:reward label at the entry price of the newest position, updated every tick
void ShowRR()
  {
   string nm = PFX + "rr";
   ulong best = 0;
   for(int k = PositionsTotal() - 1; k >= 0; k--)
     {
      if(PositionGetSymbol(k) != _Symbol)
         continue;
      long mg = PositionGetInteger(POSITION_MAGIC);
      if(mg != InpMagic && mg != InpMagic + 1)
         continue;
      ulong tk = PositionGetInteger(POSITION_TICKET);
      if(tk > best)
         best = tk;
     }
   if(best == 0 || !PositionSelectByTicket(best))
     {
      if(ObjectFind(0,nm+"card")>=0 || ObjectFind(0,nm+"0")>=0) ObjectsDeleteAll(0, nm);
      return;
     }
   bool isBuy = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
   double en = PositionGetDouble(POSITION_PRICE_OPEN);
   double sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
   double cur = isBuy ? SymbolInfoDouble(_Symbol, SYMBOL_BID) : SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double pl = (isBuy ? cur - en : en - cur);
   double money = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   double initial=InitialRisk(en,sl);
   double volume=PositionGetDouble(POSITION_VOLUME);
   double stopMoney=0, targetMoney=0;
   bool hasStop=sl>0 && OrderCalcProfit(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL,_Symbol,volume,en,sl,stopMoney);
   bool hasTarget=tp>0 && OrderCalcProfit(isBuy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL,_Symbol,volume,en,tp,targetMoney);
   string currency=AccountInfoString(ACCOUNT_CURRENCY);
   string p=nm;
   Card(p+"card",390,24,370,82,true);
   color pnlColor=money>=0 ? C'52,211,153' : C'255,100,115';
   string r=initial>0 ? StringFormat("%+.2fR",pl/initial) : "R --";
   CardText(p+"0",(isBuy ? "BUY " : "SELL ")+(money>=0 ? "+" : "")+DoubleToString(money,2)+" "+currency+"  "+r,378,30,19,pnlColor,true);
   string rr=hasStop && hasTarget && stopMoney<0 && targetMoney>0 ? "RR 1:"+DoubleToString(targetMoney/(-stopMoney),2) : "RR --";
   string stopText=hasStop ? (stopMoney>0 ? "鎖利 +" : "SL -")+DoubleToString(MathAbs(stopMoney),2) : "未設 SL";
   CardText(p+"1",rr+"  "+stopText+StringFormat("  %.4f lots",volume),378,72,11,clrWhite,true);
  }

void SyncLines()
  {
   if(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE))
      return;
   for(int k = PositionsTotal() - 1; k >= 0; k--)
     {
      if(PositionGetSymbol(k) != _Symbol)
         continue;
      long mg = PositionGetInteger(POSITION_MAGIC);
      if(mg != InpMagic && mg != InpMagic + 1)
         continue;
      ulong tk = PositionGetInteger(POSITION_TICKET);
      bool isBuy = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
      double sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
      string b = PFX + "lv_" + (string)tk;
      SyncLevel(b + "_sl", tk, isBuy, true, sl, tp, C'255,82,82');
      SyncLevel(b + "_tp", tk, isBuy, false, sl, tp, C'0,200,140');
     }
   // drop lines of closed positions
   for(int o = ObjectsTotal(0, 0, OBJ_HLINE) - 1; o >= 0; o--)
     {
      string n = ObjectName(0, o, 0, OBJ_HLINE);
      string pre = PFX + "lv_";
      if(StringFind(n, pre) != 0)
         continue;
      string rest = StringSubstr(n, StringLen(pre));
      ulong tk = (ulong)StringToInteger(rest);
      if(!PositionSelectByTicket(tk))
         LvDrop(n);
     }
  }

// move the selected line (SL or TP) of the newest position by one step; dir = +1 up, -1 down
void Nudge(int dir)
  {
   ulong best = 0;
   for(int k = PositionsTotal() - 1; k >= 0; k--)
     {
      if(PositionGetSymbol(k) != _Symbol)
         continue;
      long mg = PositionGetInteger(POSITION_MAGIC);
      if(mg != InpMagic && mg != InpMagic + 1)
         continue;
      ulong tk = PositionGetInteger(POSITION_TICKET);
      if(tk > best)
         best = tk;
     }
   if(best == 0 || !PositionSelectByTicket(best))
      return;
   bool isBuy = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
   double sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double step = InpNudge > 0 ? InpNudge : (g_isNas ? 2.0 : 5.0);
   double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0)
      tick = _Point;
   bool isSL = g_selKind == 1;
   double cur = isSL ? sl : tp;
   if(cur <= 0)
      cur = isBuy ? bid : ask;                      // nothing set yet: start from the current price
   double np = NormalizeDouble(MathRound((cur + dir * step) / tick) * tick, _Digits);
   bool valid = isSL ? (isBuy ? np < bid : np > ask) : (isBuy ? np > ask : np < bid);
   if(!valid)
     {
      Print("Nudge rejected: ", isSL ? "SL " : "TP ", np, " is on the wrong side of price");
      return;
     }
   CTrade t;
   t.PositionModify(best, isSL ? np : sl, isSL ? tp : np);
   SyncLines();
   ChartRedraw();
  }

// Tick pts/s = |price change since previous tick| / seconds since previous tick (min 1 ms)
double g_lastPx = 0;
double g_lastSpeed=EMPTY_VALUE;
int    g_lastDir = 0;   // +1 last tick went up, -1 down
long   g_lastMsc = 0;

void UpdateSpeed()
  {
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk))
      return;
   long utcSecond=SpeedCalUtcSecond();
   if(InpSpeedShow) SpeedOverlayEnsure();
   double px = tk.bid;
   if(g_lastMsc == 0 || tk.time_msc != g_lastMsc)
     {
      double v = 0;
      bool has = g_lastMsc > 0;
      if(has)
        {
         g_lastDir=SpeedTickDirection(px,g_lastPx,g_lastDir);
         double pts = MathAbs(px - g_lastPx) / (InpSpeedPoint>0 ? InpSpeedPoint : 1.0);
         double sec = MathMax((tk.time_msc - g_lastMsc) / 1000.0, 0.001);
         v = pts / sec;
        }
      if(has) SpeedCalRecord(v,utcSecond);
      SpeedCalTick(tk,g_lastPx,g_lastMsc,v,has,utcSecond);
      if(has) g_lastSpeed=v;
      g_lastPx = px;
      g_lastMsc = tk.time_msc;
      if(!has || !InpSpeedShow || (MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE)))
         return;
      int direction=g_lastDir;
      int highlight=SpeedHighlightDirection(v,InpSpeedThr,direction);
      datetime barTime=iTime(_Symbol,_Period,0);
      // Always send the current state, including zero to restore the native candle.
      if(g_speedIndicator!=INVALID_HANDLE)
         EventChartCustom(0,MAMBA_SPEED_EVENT,(long)barTime,(double)highlight,MAMBA_SPEED_TAG);
      string nm = PFX + "speed";
      string arrow = direction > 0 ? "▲ " : (direction < 0 ? "▼ " : "");
      string txt = arrow + DoubleToString(v, 2);          // arrow + value only
      if(ObjectFind(0, nm) < 0)
        {
         // next to the live candle at the current price; the chart is shifted from the right border so the text has room
         ObjectCreate(0, nm, OBJ_TEXT, 0, 0, 0);
         ObjectSetString(0, nm, OBJPROP_FONT, "Arial Bold");
         ObjectSetInteger(0, nm, OBJPROP_FONTSIZE, 12);
         ObjectSetInteger(0, nm, OBJPROP_ANCHOR, ANCHOR_LEFT);
         SetCommon(nm);
         if(InpSpeedShift)
           {
            ChartSetInteger(0, CHART_SHIFT, true);
            if(ChartGetDouble(0, CHART_SHIFT_SIZE) < 20.0)
               ChartSetDouble(0, CHART_SHIFT_SIZE, 20.0);
           }
        }
      ENUM_ANCHOR_POINT anc = ANCHOR_LEFT;                // right of the live candle
      datetime tAt = iTime(_Symbol, _Period, 0) + InpSpeedOff * g_tfSec;
      ObjectSetInteger(0, nm, OBJPROP_ANCHOR, anc);
      ObjectSetInteger(0, nm, OBJPROP_TIME, tAt);
      ObjectSetDouble(0, nm, OBJPROP_PRICE, px);
      ObjectSetString(0, nm, OBJPROP_TEXT, txt);
      ObjectSetInteger(0, nm, OBJPROP_COLOR, highlight!=0 ? SpeedDirectionColor(direction) : (color)ChartGetInteger(0,CHART_COLOR_FOREGROUND));
     }
   else SpeedCalTick(tk,g_lastPx,g_lastMsc,0,false,utcSecond);
  }

// ---------- DAY STATE / DAY RISK (port of the OBTR dashboard rows "DAY" and "DAY RISK") ----------
// bar12      = mean of the 12 five-minute ranges built from the 60 one-minute bars right before the 09:30 ET open
// OvernightVol = population std of 1-minute close changes, 18:00 ET (previous evening) .. 09:29 ET
// score      = mean of the two 60-trading-day z-scores of log(bar12) and log(OvernightVol); percentile = rank among the previous 60 days
// LOW < 33.33 <= MID < 66.67 <= HIGH.  DAY RISK = "HIGH STOP-RISK" when the day is LOW, else NORMAL (historical: LOW ~57% stop rate, MID ~40%, HIGH ~36%).
// Values come from this broker's M1 history, so they are close to, but not bit-identical with, the python / TradingView ones.
datetime SrvToET(datetime s)
  {
   if(InpSrvTz == SRV_NY_PLUS7)
      return s - 7 * 3600;
   datetime std = s - InpSrvGmt * 3600 - 5 * 3600;
   return IsUsDst(std) ? std + 3600 : std;
  }

datetime ETToSrv(datetime et)
  {
   if(InpSrvTz == SRV_NY_PLUS7)
      return et + 7 * 3600;
   datetime utc = et + 5 * 3600 - (IsUsDst(et) ? 3600 : 0);
   return utc + InpSrvGmt * 3600;
  }

int    g_dKey[];       // yyyymmdd (ET) of every day already computed
bool   g_dOk[];
double g_dLB[], g_dLO[];
int    g_dayDoneKey = 0;
bool   g_dayFromTbl = false;   // value looked up from the python research table ("T")
int    g_tK[];                 // research table: yyyymmdd -> percentile
double g_tP[];
double g_sLB[], g_sLO[];       // research seeds: previous 60 days at the 2026-10-07 cut
#define OBTR_FWD_KEY 20261008   // first forward day; from here the seeds + own days form the 60-day window
string g_dayState = "PENDING";
double g_dayPct = EMPTY_VALUE;

// -1 = M1 history not available (retry later), 0 = no usable data that day, 1 = ok
int DayCompute(int y, int m, int d, double &bar12, double &ovn)
  {
   MqlDateTime q;
   ZeroMemory(q);
   q.year = y;
   q.mon = m;
   q.day = d;
   q.hour = 9;
   q.min = 30;
   datetime openET = StructToTime(q);
   datetime openSrv = ETToSrv(openET);
   datetime startSrv = ETToSrv(openET - 55800);       // previous calendar day 18:00 ET
   MqlRates r[];
   int n = CopyRates(_Symbol, PERIOD_M1, startSrv, openSrv - 1, r);
   if(n < 0)
      return -1;
   if(n < 62 || r[n - 1].time < openSrv - 300)
      return 0;
   double sum = 0;
   for(int g = 0; g < 12; g++)
     {
      double gh = -DBL_MAX, gl = DBL_MAX;
      for(int k = 0; k < 5; k++)
        {
         int ix = n - 60 + g * 5 + k;
         gh = MathMax(gh, r[ix].high);
         gl = MathMin(gl, r[ix].low);
        }
      sum += gh - gl;
     }
   bar12 = sum / 12.0;
   double s1 = 0, s2 = 0;
   int nn = 0;
   for(int i = 1; i < n; i++)
     {
      double df = r[i].close - r[i - 1].close;
      s1 += df;
      s2 += df * df;
      nn++;
     }
   if(nn < 2)
      return 0;
   ovn = MathSqrt(MathMax(s2 / nn - (s1 / nn) * (s1 / nn), 0.0));
   return (bar12 > 0 && ovn > 0) ? 1 : 0;
  }

int DayIdx(int key)
  {
   for(int i = 0; i < ArraySize(g_dKey); i++)
      if(g_dKey[i] == key)
         return i;
   return -1;
  }

void DayLoadResearch(bool nas)
  {
   ArrayResize(g_tK, 0);
   ArrayResize(g_tP, 0);
   string rows[];
   int n = StringSplit(nas ? ObtrDayTblNAS() : ObtrDayTblUS30(), ',', rows);
   for(int i = 0; i < n; i++)
     {
      string kv[];
      if(StringSplit(rows[i], ':', kv) == 2)
        {
         Push(g_tK, (int)StringToInteger(kv[0]));
         Push(g_tP, StringToDouble(kv[1]));
        }
     }
   string lb[], lo[];
   int nb = StringSplit(nas ? ObtrSeedLbNAS() : ObtrSeedLbUS30(), ',', lb);
   int no = StringSplit(nas ? ObtrSeedLoNAS() : ObtrSeedLoUS30(), ',', lo);
   ArrayResize(g_sLB, nb);
   ArrayResize(g_sLO, no);
   for(int i = 0; i < nb; i++)
      g_sLB[i] = StringToDouble(lb[i]);
   for(int i = 0; i < no; i++)
      g_sLO[i] = StringToDouble(lo[i]);
   PrintFormat("[Mamba] OBTR research data %s: %d table days, %d/%d seed days", nas ? "NAS100" : "US30", ArraySize(g_tK), nb, no);
  }

int TblIdx(int key)
  {
   int lo = 0, hi = ArraySize(g_tK) - 1;
   while(lo <= hi)
     {
      int mid = (lo + hi) / 2;
      if(g_tK[mid] == key)
         return mid;
      if(g_tK[mid] < key)
         lo = mid + 1;
      else
         hi = mid - 1;
     }
   return -1;
  }

void DaySet(string st, double pct, bool tbl)
  {
   if(g_dayState!=st) DayConfirmReset();
   g_dayState = st;
   g_dayPct = pct;
   g_dayFromTbl = tbl;
  }

string DayGroup(double pct) { return pct >= 200.0 / 3.0 ? "HIGH" : (pct >= 100.0 / 3.0 ? "MID" : "LOW"); }

// make sure every weekday from 'fromKeyMid' (ET midnight) up to today is in the own-computed store
void DayFill(datetime fromMid, datetime toMid)
  {
   for(datetime dd = fromMid; dd <= toMid; dd += 86400)
     {
      MqlDateTime x;
      TimeToStruct(dd, x);
      if(x.day_of_week == 0 || x.day_of_week == 6)
         continue;
      int k = x.year * 10000 + x.mon * 100 + x.day;
      if(DayIdx(k) >= 0)
         continue;
      double b12 = 0, ov = 0;
      int rc = DayCompute(x.year, x.mon, x.day, b12, ov);
      if(rc < 0)
         continue;                                      // retry on a later bar
      Push(g_dKey, k);
      Push(g_dOk, rc == 1);
      Push(g_dLB, rc == 1 ? MathLog(b12) : 0.0);
      Push(g_dLO, rc == 1 ? MathLog(ov) : 0.0);
     }
  }

// percentile of today's (lb, lo) against a 60-day window (population z-scores, python definition)
double DayPctOf(const double &wb[], const double &wo[], double lbT, double loT)
  {
   double mb = 0, mo = 0;
   for(int i = 0; i < 60; i++)
     {
      mb += wb[i];
      mo += wo[i];
     }
   mb /= 60.0;
   mo /= 60.0;
   double sb = 0, so = 0;
   for(int i = 0; i < 60; i++)
     {
      sb += (wb[i] - mb) * (wb[i] - mb);
      so += (wo[i] - mo) * (wo[i] - mo);
     }
   sb = MathSqrt(sb / 60.0);
   so = MathSqrt(so / 60.0);
   if(sb <= 0 || so <= 0)
      return EMPTY_VALUE;
   double score = ((lbT - mb) / sb + (loT - mo) / so) / 2.0;
   double lt = 0, eq = 0;
   for(int i = 0; i < 60; i++)
     {
      double comp = ((wb[i] - mb) / sb + (wo[i] - mo) / so) / 2.0;
      if(comp < score)
         lt += 1.0;
      else if(comp == score)
         eq += 1.0;
     }
   return (lt + 0.5 * eq) / 60.0 * 100.0;
  }

datetime KeyToMid(int key)
  {
   MqlDateTime q;
   ZeroMemory(q);
   q.year = key / 10000;
   q.mon = (key / 100) % 100;
   q.day = key % 100;
   return StructToTime(q);
  }

void DayUpdate(datetime at=0)
  {
   datetime nowET = SrvToET(at>0 ? at : TimeCurrent());
   MqlDateTime t;
   TimeToStruct(nowET, t);
   int key = t.year * 10000 + t.mon * 100 + t.day;
   if(g_dayDoneKey == key)
      return;
   if(t.hour * 60 + t.min < 570)                        // before 09:30 ET: needs the 09:29 minute
     {
      DaySet("PENDING", EMPTY_VALUE, false);
      return;
     }
   if(t.day_of_week == 0 || t.day_of_week == 6)
     {
      DaySet("N/A", EMPTY_VALUE, false);
      g_dayDoneKey = key;
      return;
     }
   datetime midET = nowET - nowET % 86400;

   // 1) research table (python, causal 60-day definition) for every session up to the data cut
   int ti = TblIdx(key);
   if(ti >= 0)
     {
      DaySet(DayGroup(g_tP[ti]), g_tP[ti], true);
      g_dayDoneKey = key;
      return;
     }

   // 2) forward days: window = research seeds (60 days at the cut) followed by this broker's own forward days
   if(key >= OBTR_FWD_KEY && ArraySize(g_sLB) == 60 && ArraySize(g_sLO) == 60)
     {
      DayFill(KeyToMid(OBTR_FWD_KEY), midET);
      int di = DayIdx(key);
      if(di < 0)
        {
         DaySet("N/A", EMPTY_VALUE, false);              // today's M1 data not ready yet; try again next bar
         return;
        }
      g_dayDoneKey = key;
      if(!g_dOk[di])
        {
         DaySet("N/A", EMPTY_VALUE, false);
         return;
        }
      double allB[], allO[], keys[];
      int ids[];
      for(int i = 0; i < ArraySize(g_dKey); i++)
         if(g_dOk[i] && g_dKey[i] >= OBTR_FWD_KEY && g_dKey[i] < key)
           {
            Push(keys, (double)g_dKey[i]);
            Push(ids, i);
           }
      int ord[];
      SortIdxDesc(keys, ord);                           // newest first
      int nf = ArraySize(ord);
      for(int i = 0; i < 60; i++)
        {
         Push(allB, g_sLB[i]);
         Push(allO, g_sLO[i]);
        }
      for(int i = nf - 1; i >= 0; i--)                  // append forward days oldest -> newest
        {
         Push(allB, g_dLB[ids[ord[i]]]);
         Push(allO, g_dLO[ids[ord[i]]]);
        }
      int na = ArraySize(allB);
      double wb[60], wo[60];
      for(int i = 0; i < 60; i++)
        {
         wb[i] = allB[na - 60 + i];
         wo[i] = allO[na - 60 + i];
        }
      double pct = DayPctOf(wb, wo, g_dLB[di], g_dLO[di]);
      if(pct == EMPTY_VALUE)
         DaySet("N/A", EMPTY_VALUE, false);
      else
         DaySet(DayGroup(pct), pct, false);
      return;
     }

   // 3) a day before the cut that is not in the research table: use this broker's own 60 previous days
   DayFill(midET - (datetime)InpDayLb * 86400, midET);
   int di = DayIdx(key);
   if(di < 0)
     {
      DaySet("N/A", EMPTY_VALUE, false);
      return;
     }
   g_dayDoneKey = key;
   if(!g_dOk[di])
     {
      DaySet("N/A", EMPTY_VALUE, false);
      return;
     }
   double keys[];
   int ids[];
   for(int i = 0; i < ArraySize(g_dKey); i++)
      if(g_dOk[i] && g_dKey[i] < key)
        {
         Push(keys, (double)g_dKey[i]);
         Push(ids, i);
        }
   if(ArraySize(keys) < 60)
     {
      DaySet("WARM-UP", EMPTY_VALUE, false);
      return;
     }
   int ord[];
   SortIdxDesc(keys, ord);
   double wb[60], wo[60];
   for(int i = 0; i < 60; i++)
     {
      wb[i] = g_dLB[ids[ord[i]]];
      wo[i] = g_dLO[ids[ord[i]]];
     }
   double pct = DayPctOf(wb, wo, g_dLB[di], g_dLO[di]);
   if(pct == EMPTY_VALUE)
      DaySet("N/A", EMPTY_VALUE, false);
   else
      DaySet(DayGroup(pct), pct, false);
  }

void DayCell(string nm, int x, int y, int w, string txt, color bg, color fg, string tip)
  {
   string r = PFX + nm + "_bg", l = PFX + nm + "_tx";
   if(ObjectFind(0, r) < 0)
     {
      ObjectCreate(0, r, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, r, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, r, OBJPROP_XDISTANCE, x);
      ObjectSetInteger(0, r, OBJPROP_YDISTANCE, y);
      ObjectSetInteger(0, r, OBJPROP_XSIZE, w);
      ObjectSetInteger(0, r, OBJPROP_YSIZE, 24);
      ObjectSetInteger(0, r, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, r, OBJPROP_COLOR, C'67,70,81');
      SetCommon(r);
      ObjectCreate(0, l, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, l, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, l, OBJPROP_XDISTANCE, x + 8);
      ObjectSetInteger(0, l, OBJPROP_YDISTANCE, y + 4);
      ObjectSetString(0, l, OBJPROP_FONT, "Microsoft YaHei UI Bold");
      ObjectSetInteger(0, l, OBJPROP_FONTSIZE, 10);
      SetCommon(l);
     }
   ObjectSetInteger(0, r, OBJPROP_BGCOLOR, bg);
   ObjectSetString(0, r, OBJPROP_TOOLTIP, tip);
   ObjectSetString(0, l, OBJPROP_TEXT, txt);
   ObjectSetInteger(0, l, OBJPROP_COLOR, fg);
  }

bool DayIsNas()
  {
   if(InpDayProfile == DAYP_NAS)
      return true;
   if(InpDayProfile == DAYP_US30)
      return false;
   return g_isNas;
  }

void DayDraw()
  {
   bool nas = DayIsNas();
   string st = g_dayState;
   string v1 = st + (st == "LOW" ? " [SHADOW]" : "") + (g_dayPct == EMPTY_VALUE ? "" : " " + DoubleToString(g_dayPct, 0) + (g_dayFromTbl ? " T" : ""));
   color bg1 = st == "HIGH" ? C'255,152,0' : (st == "MID" ? C'93,123,154' : (st == "LOW" ? C'59,66,82' : C'58,58,58'));
   color fg1 = st == "HIGH" ? clrBlack : clrWhite;
   bool risk = st == "LOW";
   string v2 = risk ? "HIGH STOP-RISK" : ((st == "HIGH" || st == "MID") ? "NORMAL" : "N/A");
   string note = "Historical / Seen Data - Not Validated Forward Filter.";
   string tip = nas
                ? note + " NAS100 is a SHADOW / UNVALIDATED port of the US30 rule: the thresholds are the US30 frozen ones, there is no forward validation yet, and T = python research table; forward days use the research seeds plus this broker's M1 data."
                : note + " Observed stop rate of OBTR trades: Low Day ~57%, Mid ~40%, High ~36%. T = python research table.";
   bool fwd = SrvToET(TimeCurrent()) >= D'2026.10.08 00:00';
   string hv = (fwd ? "FORWARD" : "SEEN DATA") + " | " + (nas ? "NAS100 UNVALIDATED" : "US30");
   DayCell("dk0", 10, 50, 90, "OBTR", C'19,23,34', clrWhite, "");
   DayCell("dv0", 100, 50, 200, hv, C'19,23,34', fwd ? C'105,240,174' : C'255,213,79', "");
   DayCell("dk1", 10, 76, 90, "DAY", C'30,34,45', C'178,181,190', "");
   DayCell("dv1", 100, 76, 200, v1, bg1, fg1, tip);
   DayCell("dk2", 10, 102, 90, "DAY RISK", C'30,34,45', C'178,181,190', "");
   DayCell("dv2", 100, 102, 200, v2, risk ? C'198,40,40' : C'58,58,58', clrWhite, tip);
  }

void OnTick()
  {
   TVTick();
   ManualSendPoll();
   if(InpSpeedShow || (!MQLInfoInteger(MQL_TESTER) && (InpSpeedCalibration || (TN_Enable && !InpBacktestMode))))
      UpdateSpeed();
   if(((InpLocalShow && InpDayShow) || (TN_Enable && !InpBacktestMode)) && !(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE)))
      LocalTick(InpLocalShow && InpDayShow);
   BreakSimTick(); // after LOCAL so an entry row sees the current value
   TapeTick();
   ManualExecPoll();
   CaptureInitialRisks(); // before breakeven or partial exits
   AutoBreakeven();
   PartialTakeProfit();
   if(TN_Enable && !InpBacktestMode)
      TN_Scan();
   GuardTick();
   DailyLockTick();
   PlanRefresh();
   ShowRR();
   if(InpDragLines)
      SyncLines();
   RefreshChartDrawings();
  }

// Rebuild chart objects without running orders, exits or journal scans.
void RefreshChartDrawings()
  {
   datetime cur = iTime(_Symbol, _Period, 0);
   if(cur == g_lastBarTime)
      return;

   int n = CopyRates(_Symbol, _Period, 0, 6000, g_rt);   // oldest -> newest, last = forming bar
   if(n < 50)
      return;
   ArrayResize(g_tt, n);
   ArrayResize(g_oo, n);
   ArrayResize(g_hh, n);
   ArrayResize(g_ll, n);
   ArrayResize(g_cc, n);
   ArrayResize(g_vv, n);
   for(int k = 0; k < n; k++)
     {
      g_tt[k] = g_rt[k].time;
      g_oo[k] = g_rt[k].open;
      g_hh[k] = g_rt[k].high;
      g_ll[k] = g_rt[k].low;
      g_cc[k] = g_rt[k].close;
      g_vv[k] = g_rt[k].tick_volume;
     }
   int last = n - 1, iConf = last - 1;
   g_rightT = g_tt[last] + 3 * g_tfSec;

   for(int i = 0; i <= iConf; i++)
      if(g_tt[i] > g_lastProcT)
        {
         ProcessBar(i, g_tt, g_oo, g_hh, g_ll, g_cc);
         g_lastProcT = g_tt[i];
        }

   g_lastBarTime = cur;
   datetime nowT = g_tt[last] + g_tfSec;
   bool doProv = InpLiveMode || (DayKey(g_tt[last]) != g_doneDay && nowT < FreezeTs(g_tt[last]));
   if(doProv)
     {
      DeleteList(g_prov);
      BuildStores(g_tt, g_oo, g_hh, g_ll, g_cc, iConf);
      Compute(true, nowT);
     }
   if(InpDayShow && !(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE)))
     {
      DayUpdate();
      DayDraw();
     }
   PlanRefresh();
   ExtendList(g_all);
   ExtendList(g_prov);
   Comment("Mamba v9.39 EA [build ", __DATETIME__, "] | boxes: ", ArraySize(g_all) + ArraySize(g_prov), " | frozen today: ", (g_doneDay == DayKey(g_tt[last]) ? "yes" : "no"), " | open: ", CountOpen());
   ChartRedraw();
  }
//+------------------------------------------------------------------+

// ---------- manual keys (keyboard events also work in the strategy tester visual mode) ----------
void ManualOpen(bool buy)
  {
   if(g_manualSend.active || GetTickCount64()<g_manualSendReadyAt)
     { ManualSendStatus(); return; }
   DayUpdate();
   if(!DailyLockAllow(buy)) return; // before sizing / LOW confirmation: a locked day sends nothing
   MqlTick quote;
   if(!SymbolInfoTick(_Symbol,quote) || quote.bid<=0 || quote.ask<=0)
     { GuardMessage("無有效報價，未下單",clrTomato); return; }
   double px=buy ? quote.ask : quote.bid;
   bool fixedRisk=InpFixedRisk && !InpBacktestMode;
   bool follow=fixedRisk && InpPlanSLMode==PLAN_SL_FILL_DISTANCE;
   int side=buy ? 0 : 1;
   double planDistance=0;
   double sl=0,tp=0,lots=InpBacktestMode ? InpBacktestLots : InpManLots,loss=0;
   if(InpBacktestMode)
     {
      double minLots=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
      double maxLots=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
      double step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
      if(!MathIsValidNumber(lots) || lots<minLots || lots>maxLots || step<=0 ||
         MathAbs(lots/step-MathRound(lots/step))>1e-7)
        { GuardMessage("未下單：回測固定手數不符合券商限制",clrTomato); return; }
     }
   double rr=InpPTP ? InpTP3_R : InpManRR;
   string why;
   bool spreadStops=fixedRisk && InpSpreadStops;
   double stopOffset=0;
   if(spreadStops)
     {
      PlanEnsure();
      double tick=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
      if(tick<=0) tick=_Point;
      planDistance=buy ? g_planEntries[side]-g_planStops[side] : g_planStops[side]-g_planEntries[side];
      if(!SpreadOrderLevels(buy,follow,quote.bid,quote.ask,g_planEntries[side],g_planStops[side],
                            g_planTPCustom[side],PlanTarget(side),rr,tick,_Digits,sl,tp,stopOffset))
        { GuardMessage("未下單：規劃停損無效或現價已越過停損",clrTomato); return; }
      if(!RiskLots(buy,px,sl,g_planRisk,lots,loss,why))
        { GuardMessage("未下單："+why,clrTomato); return; }
     }
   else if(fixedRisk)
     {
      PlanEnsure();
      sl=TradePrice(g_planStops[side]);
      planDistance=buy ? g_planEntries[side]-sl : sl-g_planEntries[side];
      if(follow)
        {
         double tick=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
         if(tick<=0) tick=_Point;
         sl=g_planEntries[side]>0 && g_planStops[side]>0 ? ManualDistanceStop(buy,px,planDistance,tick,_Digits) : 0;
         if(sl<=0) { GuardMessage("未下單：規劃停損距離無效",clrTomato); return; }
        }
      if(!RiskLots(buy,px,sl,g_planRisk,lots,loss,why))
        { GuardMessage("未下單："+why,clrTomato); return; }
     }
   else if(InpManSL>0)
      sl=TradePrice(buy ? px-InpManSL : px+InpManSL);
   double baseLots=lots;
   if(!DayScaleLots(baseLots,fixedRisk,lots,why))
     { GuardMessage("未下單："+why,clrTomato); return; }
   if(spreadStops) {} // SL / TP already converted from the Bid chart
   else if(fixedRisk && g_planTPCustom[buy ? 0 : 1]) tp=PlanTarget(buy ? 0 : 1);
   else if(sl>0 && rr>0) tp=TradePrice(px+(buy ? 1 : -1)*MathAbs(px-sl)*rr);
   double stopDistance=SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*_Point;
   if((sl>0 && (buy ? sl>=quote.bid || quote.bid-sl<stopDistance : sl<=quote.ask || sl-quote.ask<stopDistance)) ||
      (tp>0 && (buy ? tp<=quote.bid || tp-quote.bid<stopDistance : tp>=quote.ask || quote.ask-tp<stopDistance)))
     { GuardMessage("未下單：SL / TP 太靠近現價或方向錯誤",clrTomato); return; }
   double margin=0;
   if(!OrderCalcMargin(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL,_Symbol,lots,px,margin) || margin>AccountInfoDouble(ACCOUNT_MARGIN_FREE))
     { GuardMessage("未下單：可用保證金不足或無法計算",clrTomato); return; }
   // Adding to / reversing a netting position changes its shared SL and defeats per-trade risk sizing.
   if(fixedRisk && AccountInfoInteger(ACCOUNT_MARGIN_MODE)!=ACCOUNT_MARGIN_MODE_RETAIL_HEDGING && PositionSelect(_Symbol))
     { GuardMessage("未下單：淨額帳戶此商品已有持倉，無法獨立固定每筆風險",clrTomato); return; }
   if(!DayConfirmPress(buy,DayKey(TimeCurrent()),GetTickCount64()))
     {
      string warning="LOW 低流動：手數為 HIGH 的 "+DoubleToString(InpLowLotsPct,1)+"%（"+
                     DoubleToString(lots,fixedRisk ? 0 : 4)+" lots），10 秒內再按 "+(buy ? "B" : "S")+" 確認";
      GuardMessage(warning,clrTomato);
      if(!MQLInfoInteger(MQL_TESTER)) Alert(warning);
      return;
     }
   if(!GuardAllow(buy)) return;
   ManualExecution execution;
   ZeroMemory(execution);
   execution.buy=buy; execution.follow=follow; execution.distance=planDistance; execution.stopOffset=stopOffset; execution.pipSize=PlanPipSize();
   execution.planEntry=fixedRisk ? g_planEntries[side] : 0;
   execution.planSL=fixedRisk ? g_planStops[side] : 0;
   execution.planTP=fixedRisk ? PlanTarget(side) : 0;
   execution.bid=quote.bid; execution.ask=quote.ask; execution.reference=px;
   execution.requestedSL=sl; execution.requestedTP=tp; execution.lots=lots;
   execution.mode=follow ? "fill_distance" : (fixedRisk ? "fixed_plan_sl" : "manual_distance");
   execution.status="awaiting_fill";
   if(TN_Enable && !InpBacktestMode) execution.context=TN_ContextV6("order_snapshot",TimeCurrent(),true);
   ManualSendStart(execution);
  }

void ManualBreakeven()
  {
   CTrade t;
   for(int k = PositionsTotal() - 1; k >= 0; k--)
     {
      if(PositionGetSymbol(k) != _Symbol)
         continue;
      long mg = PositionGetInteger(POSITION_MAGIC);
      if(mg != InpMagic && mg != InpMagic + 1)
         continue;
      double op = PositionGetDouble(POSITION_PRICE_OPEN);
      t.PositionModify(PositionGetInteger(POSITION_TICKET), NormalizeDouble(op, _Digits), PositionGetDouble(POSITION_TP));
     }
  }

void ManualCloseAll()
  {
   CTrade t;
   for(int k = PositionsTotal() - 1; k >= 0; k--)
     {
      if(PositionGetSymbol(k) != _Symbol)
         continue;
      long mg = PositionGetInteger(POSITION_MAGIC);
      if(mg == InpMagic || mg == InpMagic + 1)
         t.PositionClose(PositionGetInteger(POSITION_TICKET));
     }
  }

// ---------- auto breakeven ----------
// 1R = distance from entry to the first stop loss seen for the position. When price is InpBE_R x 1R in profit,
// the SL is moved to entry (+ offset) once. The request is sent asynchronously so it never holds up anything else.
long   g_beT[];
double g_beRisk[];
ulong  g_beRetry[];
CTrade g_beTrade;
bool   g_beInit = false;

void AutoBreakeven()
  {
   if(!InpBE)
      return;
   if(!g_beInit)
     {
      g_beTrade.SetAsyncMode(true);
      g_beTrade.SetTypeFillingBySymbol(_Symbol);
      g_beInit = true;
     }
   double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0)
      tick = _Point;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double lvl = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   for(int k = PositionsTotal() - 1; k >= 0; k--)
     {
      ulong ticket = PositionGetTicket(k);
      if(ticket == 0 || PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      long mg = PositionGetInteger(POSITION_MAGIC);
      if(!InpBE_All && mg != InpMagic && mg != InpMagic + 1)
         continue;
      bool isBuy = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
      double entry = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
      int idx = -1;
      for(int i = 0; i < ArraySize(g_beT); i++)
         if(g_beT[i] == (long)ticket)
           {
            idx = i;
            break;
           }
      if(idx < 0)
        {
         if(sl <= 0)
            continue;                                   // no stop loss yet -> no R defined
         idx = ArraySize(g_beT);
         ArrayResize(g_beT, idx + 1);
         ArrayResize(g_beRisk, idx + 1);
         ArrayResize(g_beRetry, idx + 1);
         g_beT[idx] = (long)ticket;
         g_beRisk[idx] = MathAbs(entry - sl);
         g_beRetry[idx] = 0;
        }
      double risk = g_beRisk[idx];
      if(risk <= 0)
         continue;
      double target = isBuy ? entry + InpBE_Off : entry - InpBE_Off;
      target = NormalizeDouble(MathRound(target / tick) * tick, _Digits);
      if(sl > 0 && (isBuy ? sl >= target - tick / 2 : sl <= target + tick / 2))
         continue;                                      // already at (or past) breakeven
      double gain = isBuy ? bid - entry : entry - ask;
      if(gain < InpBE_R * risk)
         continue;
      if(isBuy ? bid - target <= lvl : target - ask <= lvl)
         continue;                                      // too close to price for the broker's stop level
      if(GetTickCount64() < g_beRetry[idx])
         continue;                                      // request already sent, give it time
      g_beRetry[idx] = GetTickCount64() + 3000;
      if(g_beTrade.PositionModify(ticket, target, tp))
         PrintFormat("[Mamba] auto breakeven #%I64u: +%.2fR reached, SL -> %s", ticket, gain / risk, DoubleToString(target, _Digits));
     }
  }

// ---------- partial take profit (3 stages) ----------
// 1R = entry -> first stop loss seen for the position (same as auto breakeven). The highest stage reached is remembered,
// and the position is cut down to the volume that stage leaves: TP1 closes InpTP1_Frac of the initial lots, TP2 another
// InpTP2_Frac, TP3 the rest. Requests are asynchronous; if one does not go through it is retried 3 s later.
long   g_ptT[];
double g_ptRisk[], g_ptVol0[];
int    g_ptStage[];
ulong  g_ptRetry[];
CTrade g_ptTrade;
bool   g_ptInit = false;

double VolFloor(double v)
  {
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0)
      step = 0.01;
   return NormalizeDouble(MathFloor(v / step + 1e-9) * step, 8);
  }

void PartialTakeProfit()
  {
   if(!InpPTP)
      return;
   if(!g_ptInit)
     {
      g_ptTrade.SetAsyncMode(true);
      g_ptTrade.SetTypeFillingBySymbol(_Symbol);
      g_ptInit = true;
     }
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID), ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double vmin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0)
      step = 0.01;
   for(int k = PositionsTotal() - 1; k >= 0; k--)
     {
      ulong ticket = PositionGetTicket(k);
      if(ticket == 0 || PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      long mg = PositionGetInteger(POSITION_MAGIC);
      if(!InpBE_All && mg != InpMagic && mg != InpMagic + 1)
         continue;
      bool isBuy = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
      double entry = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl = PositionGetDouble(POSITION_SL);
      double vol = PositionGetDouble(POSITION_VOLUME);
      int idx = -1;
      for(int i = 0; i < ArraySize(g_ptT); i++)
         if(g_ptT[i] == (long)ticket)
           {
            idx = i;
            break;
           }
      if(idx < 0)
        {
         if(sl <= 0)
            continue;                                   // no stop loss yet -> no R defined
         idx = ArraySize(g_ptT);
         ArrayResize(g_ptT, idx + 1);
         ArrayResize(g_ptRisk, idx + 1);
         ArrayResize(g_ptVol0, idx + 1);
         ArrayResize(g_ptStage, idx + 1);
         ArrayResize(g_ptRetry, idx + 1);
         g_ptT[idx] = (long)ticket;
         g_ptRisk[idx] = MathAbs(entry - sl);
         g_ptVol0[idx] = vol;
         g_ptStage[idx] = 0;
         g_ptRetry[idx] = 0;
        }
      double risk = g_ptRisk[idx];
      if(risk <= 0)
         continue;
      double r = (isBuy ? bid - entry : entry - ask) / risk;
      int stage = g_ptStage[idx];
      double finalTP=PositionGetDouble(POSITION_TP);
      double finalR=finalTP>0 && (isBuy ? finalTP>entry : finalTP<entry) ? MathAbs(finalTP-entry)/risk : InpTP3_R;
      if(r >= finalR)
         stage = MathMax(stage, 3);
      else
         if(r >= InpTP2_R)
            stage = MathMax(stage, 2);
         else
            if(r >= InpTP1_R)
               stage = MathMax(stage, 1);
      if(stage > g_ptStage[idx])
        {
         PrintFormat("[Mamba] partial TP%d reached on #%I64u (+%.2fR)", stage, ticket, r);
         g_ptStage[idx] = stage;
        }
      if(stage == 0)
         continue;
      double v0 = g_ptVol0[idx];
      double c1 = VolFloor(v0 * InpTP1_Frac), c2 = VolFloor(v0 * InpTP2_Frac);
      double keep = v0;
      if(stage >= 1)
         keep -= c1;
      if(stage >= 2)
         keep -= c2;
      if(stage >= 3 || keep < vmin - step / 2)
         keep = 0;                                      // TP3, or what would be left is below the minimum lot
      double toClose = VolFloor(vol - keep);
      if(toClose < vmin - step / 2)
         continue;                                      // nothing (closable) to do at this stage
      if(GetTickCount64() < g_ptRetry[idx])
         continue;                                      // request already sent, give it time
      g_ptRetry[idx] = GetTickCount64() + 3000;
      bool ok = keep <= 0 ? g_ptTrade.PositionClose(ticket) : g_ptTrade.PositionClosePartial(ticket, toClose);
      if(ok)
         PrintFormat("[Mamba] partial TP%d #%I64u: closing %s lots, keeping %s", stage, ticket,
                     DoubleToString(keep <= 0 ? vol : toClose, 2), DoubleToString(keep, 2));
     }
  }

// ---------- keyboard: works with or without the Chinese IME ----------
// With an IME (e.g. 注音) switched on, Windows reports letter keys as VK_PROCESSKEY (229) instead of 'B', 'S'...
// The physical key is still in the scan code (bits 16-23 of the key message), so the key is recovered from that.
int KeyFromScan(int sc)
  {
   switch(sc)
     {
      case 0x30: return 'B';
      case 0x1F: return 'S';
      case 0x12: return 'E';
      case 0x2E: return 'C';
      case 0x11: return 'W';
      case 0x2D: return 'X';
      case 0x02: return '1';
      case 0x13: return 'R';
      case 0x19: return 'P';
      case 0x03: return '2';
      case 0x04: return '3';
      case 0x05: return '4';
      case 0x06: return '5';
      case 0x07: return '6';
      case 0x08: return '7';
      case 0x09: return '8';
      case 0x0A: return '9';
      case 0x0B: return '0';
      case 0x34: return 190; // decimal point while the IME is active
      case 0x1C: return 13;
      case 0x01: return 27;
      case 0x0E: return 8;
      case 0x48: return 38;   // arrow up
      case 0x50: return 40;   // arrow down
      case 0x4B: return 37;   // arrow left
      case 0x4D: return 39;   // arrow right
     }
   return 0;
  }

int ResolveKey(long code, const string &flags, bool &isRepeat)
  {
   // MT5 may pass either the full key-message lParam (scan code in bits 16-23, previous-state in bit 30)
   // or only its high word (scan code in bits 0-7, previous-state in bit 14); handle both.
   long bits = StringToInteger(flags);
   int sc;
   if(bits > 0xFFFF)
     {
      sc = (int)((bits >> 16) & 0xFF);
      isRepeat = ((bits >> 30) & 1) != 0;
     }
   else
     {
      sc = (int)(bits & 0xFF);
      isRepeat = ((bits >> 14) & 1) != 0;
     }
   int k = (int)code;
   if((k >= 'A' && k <= 'Z') || (k >= '0' && k <= '9') || (k >= 37 && k <= 40))
      return k;
   int fromScan = KeyFromScan(sc);
   return fromScan != 0 ? fromScan : k;
  }

// ---------- order guard ----------
ulong  g_ordMs[];          // GetTickCount64() of recent manual orders
ulong  g_guardMsgUntil = 0;

void GuardMessage(string txt, color col)
  {
   string nm = PFX + "guard";
   if(ObjectFind(0, nm) < 0)
     {
      ObjectCreate(0, nm, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, nm, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, nm, OBJPROP_XDISTANCE, 12);
      ObjectSetInteger(0, nm, OBJPROP_YDISTANCE, 160);   // below the OBTR / DAY / DAY RISK / LOCAL panel
      ObjectSetString(0, nm, OBJPROP_FONT, "Microsoft YaHei UI Bold");
      ObjectSetInteger(0, nm, OBJPROP_FONTSIZE, 12);
      SetCommon(nm);
     }
   ObjectSetString(0, nm, OBJPROP_TEXT, txt);
   ObjectSetInteger(0, nm, OBJPROP_COLOR, col);
   g_guardMsgUntil = GetTickCount64() + 4000;
   ChartRedraw();
  }

void GuardTick()
  {
   if(g_guardMsgUntil > 0 && GetTickCount64() > g_guardMsgUntil)
     {
      ObjectDelete(0, PFX + "guard");
      g_guardMsgUntil = 0;
     }
  }

int ManualOpenCount()
  {
   int n = 0;
   for(int k = PositionsTotal() - 1; k >= 0; k--)
      if(PositionGetSymbol(k) == _Symbol && PositionGetInteger(POSITION_MAGIC) == InpMagic + 1)
         n++;
   return n;
  }

// true = the order may be sent
bool GuardAllow(bool buy)
  {
   ulong now = GetTickCount64();
   int keep = 0;
   for(int i = 0; i < ArraySize(g_ordMs); i++)        // drop orders older than the window
      if(now - g_ordMs[i] < (ulong)InpGuardMs)
         g_ordMs[keep++] = g_ordMs[i];
   ArrayResize(g_ordMs, keep);
   if(InpGuardN > 0 && keep >= InpGuardN)
     {
      string msg = StringFormat("已擋下 %s：%d 毫秒內已下 %d 張，超過上限", buy ? "買單" : "賣單", InpGuardMs, keep);
      GuardMessage("⛔ " + msg, C'255,90,90');
      Print("[Mamba] ORDER BLOCKED: ", msg);
      if(!MQLInfoInteger(MQL_TESTER))
         Alert("MambaFx: " + msg);
      return false;
     }
   if(InpManMaxPos > 0 && ManualOpenCount() >= InpManMaxPos)
     {
      string msg = StringFormat("已擋下 %s：手動持倉已達上限 %d 張", buy ? "買單" : "賣單", InpManMaxPos);
      GuardMessage("⛔ " + msg, C'255,90,90');
      Print("[Mamba] ORDER BLOCKED: ", msg);
      return false;
     }
   Push(g_ordMs, now);
   return true;
  }

// ---------- switching between charts that run this EA ----------
#define EV_ACTIVATE   7001   // custom chart event: "you are the chart the keyboard should be on now"
#define EV_DEACTIVATE 7002   // custom chart event: "another chart is active, hide your banner"

int EaCharts(long &ids[])
  {
   ArrayResize(ids, 0);
   string me = MQLInfoString(MQL_PROGRAM_NAME);
   for(long id = ChartFirst(); id >= 0; id = ChartNext(id))
      if(ChartGetString(id, CHART_EXPERT_NAME) == me)
        {
         int n = ArraySize(ids);
         ArrayResize(ids, n + 1);
         ids[n] = id;
        }
   return ArraySize(ids);
  }

void ActiveBanner(bool on, string txt = "")
  {
   string name=PFX+"active";
   if(!on)
     { ObjectDelete(0,name); ChartRedraw(); return; }
   string timeframe=EnumToString(_Period);
   StringReplace(timeframe,"PERIOD_","");
   CardText(name,"▶ 目前圖表："+_Symbol+"  "+timeframe,10,48,13,C'52,211,153',false,true);
   ChartRedraw();
  }
// this chart is where the keys arrive: show it here, hide it on the other EA charts
void MarkActive()
  {
   ActiveBanner(true, "▶ 鍵盤操作中：" + _Symbol);
   long ids[];
   int n = EaCharts(ids);
   for(int i = 0; i < n; i++)
      if(ids[i] != ChartID())
         EventChartCustom(ids[i], EV_DEACTIVATE, 0, 0, "");
  }

void SwitchChart(int dir)
  {
   long ids[];
   int n = EaCharts(ids);
   if(n < 2)
     {
      ActiveBanner(true, "▶ 鍵盤操作中：" + _Symbol + "（沒有其他掛著此 EA 的視窗）");
      return;
     }
   int me = 0;
   for(int i = 0; i < n; i++)
      if(ids[i] == ChartID())
         me = i;
   int to = me + dir;
   if(to < 0 || to >= n)
     {
      // first / last chart: stay here instead of wrapping around to the other end
      ActiveBanner(true, "▶ 鍵盤操作中：" + _Symbol + (dir < 0 ? "（已是最左邊的視窗）" : "（已是最右邊的視窗）"));
      return;
     }
   long target = ids[to];
   ActiveBanner(false);
   ChartSetInteger(target, CHART_BRING_TO_TOP, true);
   EventChartCustom(target, EV_ACTIVATE, 0, 0, "");
  }

// R clears all graphical objects on this chart, including user drawings,
// then rebuilds EA objects and the preview. Broker positions are never changed.
void ResetChartView()
  {
   bool reopen=g_planMode && !InpBacktestMode;
   PlanCancel();
   LiveDragCancel();
   ObjectsDeleteAll(0,-1,-1);
   ArrayResize(g_all,0); ArrayResize(g_prov,0);
   ArrayResize(g_lvN,0); ArrayResize(g_lvV,0); ArrayResize(g_lvP,0);
   g_doneDay=-1; g_lastProc=-1; g_lastBarTime=0; g_lastProcT=0; g_live=false;
   g_entryBoxes=""; g_entryBoxMode=""; g_entryBoxAt=0;
   PlanResetDefaults();
   g_dragOwner=0; g_dragButtonHeld=false; g_liveLeftDown=false;
   g_selKind=1;
   DayConfirmReset();
   g_guardMsgUntil=0;
   SpeedOverlayInit();
   TVInit();
   RefreshChartDrawings();
   if(reopen) PlanOpen();
   ShowRR();
   if(InpDragLines) SyncLines();
   if(InpLocalShow && InpDayShow) LocalDraw();
   MarkActive();
   GuardMessage("已清空繪圖並重設規劃",clrSpringGreen);
   ManualSendStatus();
   ChartRedraw();
  }
void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   if(id == CHARTEVENT_CUSTOM + EV_ACTIVATE)
     {
      ActiveBanner(true, "▶ 已切換到此視窗：" + _Symbol);
      return;
     }
   if(id == CHARTEVENT_CUSTOM + EV_DEACTIVATE)
     {
      if(g_planEntryEditing) PlanEntryClose();
      ActiveBanner(false);
      return;
     }
   if(PlanEntryEvent(id,lparam,dparam,sparam)) return;
   if(id==CHARTEVENT_CLICK || id==CHARTEVENT_OBJECT_CLICK) MarkActive();
   if(id==CHARTEVENT_CHART_CHANGE && g_planMode) { PlanRefresh(); return; }
   if(DragMouseEvent(id,lparam,dparam,sparam)) return;
   if(PlanEvent(id,lparam,dparam,sparam)) return;
   if(id != CHARTEVENT_KEYDOWN)
      return;
   bool isRepeat = false;
   int key = ResolveKey(lparam, sparam, isRepeat);
   if(g_liveDragging) LiveDragCancel();

   if(!InpKeys)
     { if(key=='P' && !isRepeat) GuardMessage("P 未啟用：請先開啟鍵盤操作",clrTomato); return; }
   if(InpChartSwitch && (key == 37 || key == 39))
     {
      if(!isRepeat)
         SwitchChart(key == 39 ? 1 : -1);
      return;
     }
   MarkActive();
   bool orderKey = key == 'B' || key == 'S' || key == 'C' || key == 'E';
   if(orderKey && isRepeat && (InpIgnoreRepeat || ((key=='B' || key=='S') && g_dayState=="LOW")))
      return;                                           // holding the key down must not fire more orders

   // Order/position commands have priority over every planner key.
   if(key == 'B' || key == 'S')
     { ManualOpen(key == 'B'); return; }
   if(key == 'E')
     { ManualBreakeven(); return; }
   if(key == 'C')
     { ManualCloseAll(); return; }
   if(key=='R') { if(!isRepeat) ResetChartView(); return; }
   if(PlanKey(key,isRepeat)) return;
   if(InpDragLines && key == '1')
      g_selKind = (g_selKind == 1 ? 2 : 1);   // toggle SL <-> TP
   else if(InpDragLines && (key == 'W' || key == 38))
      Nudge(1);
   else if(InpDragLines && (key == 'X' || key == 40))
      Nudge(-1);
  }

void OnTradeTransaction(const MqlTradeTransaction &trans,const MqlTradeRequest &request,const MqlTradeResult &result)
  {
   ManualSendTransaction(trans,request,result);
   if(trans.type==TRADE_TRANSACTION_DEAL_ADD) DailyLockRefresh(); // any symbol, any magic
   if(trans.type!=TRADE_TRANSACTION_DEAL_ADD || !HistoryDealSelect(trans.deal)) return;
   if(HistoryDealGetString(trans.deal,DEAL_SYMBOL)!=_Symbol) return;
   long magic=HistoryDealGetInteger(trans.deal,DEAL_MAGIC);
   long entry=HistoryDealGetInteger(trans.deal,DEAL_ENTRY);
   if(magic==InpMagic+1 && entry==DEAL_ENTRY_IN)
      ManualExecDeal(trans.deal,(ulong)HistoryDealGetInteger(trans.deal,DEAL_ORDER),
                     (ulong)HistoryDealGetInteger(trans.deal,DEAL_POSITION_ID),HistoryDealGetInteger(trans.deal,DEAL_TIME_MSC));
   if((magic==InpMagic || magic==InpMagic+1) && (entry==DEAL_ENTRY_IN || entry==DEAL_ENTRY_INOUT))
      PlanCancel();
  }

void OnTimer()
  {
   if(tvLive) TVTick();
   ManualSendPoll();
   DailyLockTick();
   TapeTick();
   if(TN_Enable && !InpBacktestMode)
      TN_Scan();
  }

// state declared further down in this file that must start fresh after a re-init (inputs changed with F7,
// timeframe switched): the chart objects were deleted, so line bookkeeping and the DAY panel are rebuilt
void ResetLateState()
  {
   ArrayResize(g_lvN, 0);
   ArrayResize(g_lvV, 0);
   ArrayResize(g_lvP, 0);
   g_planEntry=0; g_planSL=0; g_planRisk=InpRiskMoney; g_planMode=false; g_planBuy=true; g_planSelected=1; g_planMouseObject="";
   ArrayInitialize(g_planEntries,0); ArrayInitialize(g_planStops,0);
   ArrayInitialize(g_planTP,0); ArrayInitialize(g_planTPCustom,false);
   ArrayInitialize(g_planSeedTop,0); ArrayInitialize(g_planSeedBot,0);
   g_entryBoxes=""; g_entryBoxMode=""; g_entryBoxAt=0;
   ArrayInitialize(g_planTouched,false); ArrayInitialize(g_planGroup,false);
   g_dragOwner=0; g_dragButtonHeld=false; g_liveDragging=false; g_liveLeftDown=false; g_planLeftDown=false;
   g_lastMsc=0; g_lastPx=0; g_lastDir=0; g_lastSpeed=EMPTY_VALUE;
   DayConfirmReset();
   g_dailyLockLosses = 0;
   g_dailyLockDay = 0;
   g_bsDay = 0;
   g_tapeLoaded = false;
   g_dayDoneKey = 0;
   g_dayState = "PENDING";
   g_dayPct = EMPTY_VALUE;
   g_dayFromTbl = false;
   LocalReset();
  }

// TradingNote journal (inputs appear at the end of the input list)
#include "TradingNote_MT5.mqh"
#include "obtr_local.mqh"
