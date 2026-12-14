//+------------------------------------------------------------------+
//| OBTR "LOCAL" row (Local Activity, APPROX) - MT5 port of the       |
//| TradingView OBTR dashboard, 09:30-10:00 ET only.                  |
//|                                                                  |
//| LocalVol60   = population std of the last 60 one-second changes  |
//|                (1-s closes = last bid/ask mid of each second).    |
//| Expected     = COEF . [1, log bar12, log OvernightVol, slot]      |
//| Residual     = log LocalVol60 - Expected                         |
//| LOCAL %      = rank of the residual among the previous 60 days of |
//|                the same 30-s slot (needs >= 20 days).            |
//| History      = dated research residuals (python walk-forward     |
//|                R_LV, every day 2020..2026-10-02): for a date D    |
//|                only days before D are used (causal), then this    |
//|                broker's own days after the research data.         |
//| Own days are kept in MQL5\Files so a restart does not lose them. |
//| Movement-magnitude context only, not a direction signal.         |
//+------------------------------------------------------------------+
#ifndef REPLAY_PEER_ENGINE
#include "obtr_local_us30.mqh"
#include "obtr_local_nas.mqh"
#include "obtr_localhist_us30.mqh"
#include "obtr_localhist_nas.mqh"
#endif

double g_lcCoef[];               // 62 coefficients
double g_lcSeed[];               // research rows, flattened (rows x 60)
int    g_lcSeedRows = 0;
int    g_lcTblKey[];             // research history rows (yyyymmdd ET), ascending
double g_lcTbl[];                // flattened (rows x 60), EMPTY_VALUE = no value that slot
int    g_lcOwnKey[];             // own rows (yyyymmdd ET), ascending
double g_lcOwn[];                // flattened (rows x 60), EMPTY_VALUE = no anchor that day
double g_lcH[];                  // history in use for today (rows x 60)
int    g_lcRows = 0;
double g_lcRow[60];              // today's residuals at the 30-s anchors
int    g_lcRowDay = 0;
long   g_lcBufT[];               // recent 1-s closes (server seconds)
double g_lcBufC[];
long   g_lcLastSec = 0;          // last second already processed
bool   g_lcDV = false;           // today's bar12 / OvernightVol available
double g_lcB12 = 0, g_lcOvn = 0;
double g_lcPct = EMPTY_VALUE, g_lcRes = EMPTY_VALUE;
long   g_lcT = 0;
int    g_lcN = 0;
string g_lcShown = "";
string g_lcFile = "";

string LocalGroup(double pct) { return pct == EMPTY_VALUE ? "N/A" : (pct >= 200.0 / 3.0 ? "HIGH" : (pct >= 100.0 / 3.0 ? "MID" : "LOW")); }

void LocalSaveFile()
  {
   int h = FileOpen(g_lcFile, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_SHARE_READ);
   if(h == INVALID_HANDLE)
      return;
   for(int r = 0; r < ArraySize(g_lcOwnKey); r++)
     {
      string line = IntegerToString(g_lcOwnKey[r]);
      for(int c = 0; c < 60; c++)
        {
         double v = g_lcOwn[r * 60 + c];
         line += "," + (v == EMPTY_VALUE ? "" : DoubleToString(v, 6));
        }
      FileWriteString(h, line + "\r\n");
     }
   FileClose(h);
  }

void LocalStoreRow(int key, const double &row[])
  {
   int n = ArraySize(g_lcOwnKey), at = n;
   for(int i = 0; i < n; i++)
     {
      if(g_lcOwnKey[i] == key)
        {
         for(int c = 0; c < 60; c++)
            g_lcOwn[i * 60 + c] = row[c];              // same day computed again: replace
         LocalSaveFile();
         return;
        }
      if(g_lcOwnKey[i] > key)
        {
         at = i;
         break;
        }
     }
   ArrayResize(g_lcOwnKey, n + 1);
   ArrayResize(g_lcOwn, (n + 1) * 60);
   for(int i = n; i > at; i--)
     {
      g_lcOwnKey[i] = g_lcOwnKey[i - 1];
      for(int c = 0; c < 60; c++)
         g_lcOwn[i * 60 + c] = g_lcOwn[(i - 1) * 60 + c];
     }
   g_lcOwnKey[at] = key;
   for(int c = 0; c < 60; c++)
      g_lcOwn[at * 60 + c] = row[c];
   LocalSaveFile();
  }

void LocalLoadResearch(bool nas)
  {
   string parts[];
   int n = StringSplit(nas ? ObtrCoefNAS() : ObtrCoefUS30(), ',', parts);
   ArrayResize(g_lcCoef, n);
   for(int i = 0; i < n; i++)
      g_lcCoef[i] = StringToDouble(parts[i]);
   string rows[];
   int nr = StringSplit(nas ? ObtrLocRowsNAS() : ObtrLocRowsUS30(), ';', rows);
   g_lcSeedRows = 0;
   ArrayResize(g_lcSeed, nr * 60);
   for(int r = 0; r < nr; r++)
     {
      string v[];
      if(StringSplit(rows[r], ',', v) != 60)
         continue;
      for(int c = 0; c < 60; c++)
         g_lcSeed[g_lcSeedRows * 60 + c] = StringToDouble(v[c]) / 1000.0;
      g_lcSeedRows++;
     }
   // dated research history
   string hrows[];
   int nh = StringSplit(nas ? ObtrLocHistNAS() : ObtrLocHistUS30(), ';', hrows);
   ArrayResize(g_lcTblKey, 0);
   ArrayResize(g_lcTbl, 0);
   int th = 0;
   for(int r = 0; r < nh; r++)
     {
      int colon = StringFind(hrows[r], ":");
      if(colon != 8)
         continue;
      string v[];
      if(StringSplit(StringSubstr(hrows[r], 9), ',', v) != 60)
         continue;
      ArrayResize(g_lcTblKey, th + 1, 2048);
      ArrayResize(g_lcTbl, (th + 1) * 60, 2048 * 60);
      g_lcTblKey[th] = (int)StringToInteger(StringSubstr(hrows[r], 0, 8));
      for(int c = 0; c < 60; c++)
         g_lcTbl[th * 60 + c] = v[c] == "" ? EMPTY_VALUE : StringToDouble(v[c]) / 1000.0;
      th++;
     }
   // own rows saved by earlier runs
   g_lcFile = "MambaV9_LocalRows_" + (nas ? "NAS100" : "US30") + "_" + ENGINE_SYMBOL + ".csv";
   ArrayResize(g_lcOwnKey, 0);
   ArrayResize(g_lcOwn, 0);
   int h = FileOpen(g_lcFile, FILE_READ | FILE_TXT | FILE_ANSI | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(h != INVALID_HANDLE)
     {
      while(!FileIsEnding(h))
        {
         string f[];
         if(StringSplit(FileReadString(h), ',', f) != 61)
            continue;
         double row[60];
         for(int c = 0; c < 60; c++)
            row[c] = f[c + 1] == "" ? EMPTY_VALUE : StringToDouble(f[c + 1]);
         int key = (int)StringToInteger(f[0]);
         int k = ArraySize(g_lcOwnKey);
         ArrayResize(g_lcOwnKey, k + 1);
         ArrayResize(g_lcOwn, (k + 1) * 60);
         g_lcOwnKey[k] = key;
         for(int c = 0; c < 60; c++)
            g_lcOwn[k * 60 + c] = row[c];
        }
      FileClose(h);
     }
   PrintFormat("[Mamba] OBTR LOCAL data %s: %d coef, %d research days (%d..%d), %d seed rows, %d own rows (%s)", nas ? "NAS100" : "US30",
               ArraySize(g_lcCoef), ArraySize(g_lcTblKey), ArraySize(g_lcTblKey) > 0 ? g_lcTblKey[0] : 0,
               ArraySize(g_lcTblKey) > 0 ? g_lcTblKey[ArraySize(g_lcTblKey) - 1] : 0, g_lcSeedRows, ArraySize(g_lcOwnKey), g_lcFile);
  }

// history for 'key' (yyyymmdd ET): research days before 'key', then this broker's own days that come after the
// research data and before 'key'; the last 60 rows. Nothing on or after 'key' is used, so a backtest never looks ahead.
void LocalBuildHistory(int key)
  {
   double tmp[];
   int rows = 0;
   int nt = ArraySize(g_lcTblKey);
   int lastTbl = nt > 0 ? g_lcTblKey[nt - 1] : 0;
   if(nt == 0 && key >= OBTR_FWD_KEY)
     {
      // no dated table (should not happen): fall back to the 60 seed rows of the research cut
      ArrayResize(tmp, g_lcSeedRows * 60);
      for(int i = 0; i < g_lcSeedRows * 60; i++)
         tmp[i] = g_lcSeed[i];
      rows = g_lcSeedRows;
      lastTbl = OBTR_FWD_KEY - 1;
     }
   for(int r = 0; r < nt; r++)
     {
      if(g_lcTblKey[r] >= key)
         break;
      ArrayResize(tmp, (rows + 1) * 60, 4096 * 60);
      for(int c = 0; c < 60; c++)
         tmp[rows * 60 + c] = g_lcTbl[r * 60 + c];
      rows++;
     }
   for(int r = 0; r < ArraySize(g_lcOwnKey); r++)
     {
      int k = g_lcOwnKey[r];
      if(k >= key || k <= lastTbl)
         continue;
      ArrayResize(tmp, (rows + 1) * 60, 4096 * 60);
      for(int c = 0; c < 60; c++)
         tmp[rows * 60 + c] = g_lcOwn[r * 60 + c];
      rows++;
     }
   int first = MathMax(0, rows - 60);
   g_lcRows = rows - first;
   ArrayResize(g_lcH, g_lcRows * 60);
   for(int i = 0; i < g_lcRows * 60; i++)
      g_lcH[i] = tmp[first * 60 + i];
  }

void LocalArchiveRow()
  {
   if(g_lcRowDay == 0)
      return;
   int filled = 0;
   for(int c = 0; c < 60; c++)
      if(g_lcRow[c] != EMPTY_VALUE)
         filled++;
   if(filled >= 20)
      LocalStoreRow(g_lcRowDay, g_lcRow);
  }

void LocalNewDay(int key)
  {
   LocalArchiveRow();
   for(int c = 0; c < 60; c++)
      g_lcRow[c] = EMPTY_VALUE;
   g_lcRowDay = key;
   g_lcDV = false;
   g_lcPct = EMPTY_VALUE;
   g_lcRes = EMPTY_VALUE;
   g_lcT = 0;
   ArrayResize(g_lcBufT, 0);
   ArrayResize(g_lcBufC, 0);
   LocalBuildHistory(key);
  }

void LocalEval(double lv, int slot, double &res, double &pct, int &nn)
  {
   res = EMPTY_VALUE;
   pct = EMPTY_VALUE;
   nn = 0;
   if(lv <= 0 || !g_lcDV || ArraySize(g_lcCoef) != 62 || g_lcRows <= 0)
      return;
   int si = slot / 30 - 1;
   double ex = g_lcCoef[0] + g_lcCoef[1] * MathLog(g_lcB12) + g_lcCoef[2] * MathLog(g_lcOvn);
   if(slot > 30)
      ex += g_lcCoef[3 + slot / 30 - 2];
   res = MathLog(lv) - ex;
   double lt = 0, eq = 0;
   for(int r = MathMax(0, g_lcRows - 60); r < g_lcRows; r++)
     {
      double v = g_lcH[r * 60 + si];
      if(v == EMPTY_VALUE)
         continue;
      nn++;
      if(v < res)
         lt += 1.0;
      else
         if(v == res)
            eq += 1.0;
     }
   if(nn >= 20)
      pct = (lt + 0.5 * eq) / nn * 100.0;
  }

// one completed second 'ti' (server time) with close 'c'
void LocalSecond(long ti, double c, long openSrv)
  {
   long sOpen = ti + 1 - openSrv;
   int nb = ArraySize(g_lcBufT);
   if(sOpen > 0 && sOpen <= 1815 && g_lcDV && nb >= 60 && ti - g_lcBufT[nb - 60] <= 62)
     {
      double d[60];
      int k = 0;
      for(int q = nb - 59; q <= nb - 1; q++)
         d[k++] = g_lcBufC[q] - g_lcBufC[q - 1];
      d[k] = c - g_lcBufC[nb - 1];
      double m = 0;
      for(int i = 0; i < 60; i++)
         m += d[i];
      m /= 60.0;
      double ss = 0;
      for(int i = 0; i < 60; i++)
         ss += (d[i] - m) * (d[i] - m);
      double lv = MathSqrt(ss / 60.0);
      int slot = (int)MathMin(1800, MathMax(30, MathRound(sOpen / 30.0) * 30));
      double res, pct;
      int nn;
      LocalEval(lv, slot, res, pct, nn);
      g_lcRes = res;
      g_lcPct = pct;
      g_lcN = nn;
      g_lcT = ti;
      if(sOpen % 30 == 0 && sOpen >= 30 && sOpen <= 1800 && res != EMPTY_VALUE)
         g_lcRow[(int)(sOpen / 30) - 1] = res;
     }
   // the sample joins the buffer only after it has been tested
   ArrayResize(g_lcBufT, nb + 1, 256);
   ArrayResize(g_lcBufC, nb + 1, 256);
   g_lcBufT[nb] = ti;
   g_lcBufC[nb] = c;
   if(nb + 1 > 150)
     {
      ArrayRemove(g_lcBufT, 0, nb + 1 - 150);
      ArrayRemove(g_lcBufC, 0, nb + 1 - 150);
     }
  }

void LocalDraw()
  {
   bool fresh = g_lcT > 0 && (long)TimeCurrent() - g_lcT <= 120;
   string grp = LocalGroup(g_lcPct);
   // inside the window but no percentile yet: say why (missing day inputs, or fewer than 20 days of same-slot history)
   string why = !g_lcDV ? "N/A (no bar12)" : "N/A (" + IntegerToString(g_lcN) + "/20 days)";
   string txt = (!fresh ? "N/A (09:30-10:00)" : (grp == "N/A" ? why : grp + " " + DoubleToString(g_lcPct, 0))) + " ~";
   if(txt == g_lcShown && ObjectFind(0, PFX + "dv3_bg") >= 0)
      return;
   g_lcShown = txt;
   string g = fresh ? grp : "N/A";
   color bg = g == "HIGH" ? C'255,152,0' : (g == "MID" ? C'93,123,154' : (g == "LOW" ? C'59,66,82' : C'58,58,58'));
   string tip = "LOCAL ACTIVITY. Movement-magnitude context only, not a direction signal. LOCAL MODEL: APPROX (frozen OLS fit, python refits walk-forward). "
                + "1-s closes = bid/ask mid of this broker. History rows used: " + IntegerToString(g_lcRows) + ", same-slot days: " + IntegerToString(g_lcN) + ".";
   DayCell("dk3", 10, 128, 90, "LOCAL", C'30,34,45', C'178,181,190', "");
   DayCell("dv3", 100, 128, 200, txt, bg, g == "HIGH" ? clrBlack : clrWhite, tip);
   ChartRedraw();
  }

// called on every tick: processes the completed seconds of today's 09:28:30 .. 10:00:15 ET window
void LocalTick(bool draw=true)
  {
   if(ArraySize(g_lcCoef) != 62)
      return;
   datetime now = TimeCurrent();
   datetime nowET = SrvToET(now);
   MqlDateTime t;
   TimeToStruct(nowET, t);
   if(t.day_of_week == 0 || t.day_of_week == 6)
     {
      if(draw) LocalDraw();
      return;
     }
   int key = t.year * 10000 + t.mon * 100 + t.day;
   if(key != g_lcRowDay)
      LocalNewDay(key);
   datetime midET = nowET - nowET % 86400;
   long openSrv = (long)ETToSrv(midET + 9 * 3600 + 30 * 60);
   long from = MathMax(g_lcLastSec + 1, openSrv - 90);
   long to = MathMin((long)now - 1, openSrv + 1815);
   if(to >= from)
     {
      if(!g_lcDV && (long)now >= openSrv)
        {
         double b12 = 0, ov = 0;
         if(DayCompute(t.year, t.mon, t.day, b12, ov) == 1)
           {
            g_lcB12 = b12;
            g_lcOvn = ov;
            g_lcDV = true;
           }
        }
      MqlTick tk[];
      int n = CopyTicksRange(ENGINE_SYMBOL, tk, COPY_TICKS_INFO, (ulong)from * 1000, (ulong)to * 1000 + 999);
      if(n >= 0)
        {
         long curS = -1;
         double curC = 0;
         for(int i = 0; i < n; i++)
           {
            if(tk[i].bid <= 0 || tk[i].ask <= 0)
               continue;
            long s = (long)(tk[i].time_msc / 1000);
            if(s < from || s > to)
               continue;
            if(s != curS)
              {
               if(curS >= 0)
                  LocalSecond(curS, curC, openSrv);
               curS = s;
              }
            curC = (tk[i].bid + tk[i].ask) / 2.0;
           }
         if(curS >= 0)
            LocalSecond(curS, curC, openSrv);
         g_lcLastSec = to;
        }
     }
   if(draw) LocalDraw();
  }

// re-init (F7 / timeframe change): today is replayed from the start of the window
void LocalReset()
  {
   g_lcRowDay = 0;
   g_lcLastSec = 0;
   g_lcDV = false;
   g_lcPct = EMPTY_VALUE;
   g_lcRes = EMPTY_VALUE;
   g_lcT = 0;
   g_lcShown = "";
   ArrayResize(g_lcBufT, 0);
   ArrayResize(g_lcBufC, 0);
  }

void LocalDeinit()
  {
   LocalArchiveRow();                                   // keep today's anchors if the window is (mostly) done
  }
//+------------------------------------------------------------------+
