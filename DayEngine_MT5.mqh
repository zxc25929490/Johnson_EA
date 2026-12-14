int    g_dKey[];       // yyyymmdd (ET) of every day already computed
bool   g_dOk[];
double g_dLB[], g_dLO[];
int    g_dayDoneKey = 0;
bool   g_dayFromTbl = false;   // value looked up from the python research table ("T")
int    g_tK[];                 // research table: yyyymmdd -> percentile
double g_tP[];
double g_sLB[], g_sLO[];       // research seeds: previous 60 days at the 2026-10-07 cut
// Forward boundary defined by the EA   // first forward day; from here the seeds + own days form the 60-day window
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
   int n = CopyRates(ENGINE_SYMBOL, PERIOD_M1, startSrv, openSrv - 1, r);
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
