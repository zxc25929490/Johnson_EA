// Same models, independent symbol history. No order entry or native chart objects.
#undef ENGINE_SYMBOL
#undef ENGINE_DIGITS
#define ENGINE_SYMBOL InpReplayPeer
#define ENGINE_DIGITS peerDigits
#define REPLAY_PEER_ENGINE
namespace ReplayPeer
{
int peerDigits;
// symbol-dependent settings
bool   g_isNas;
double g_minPts, g_maxPts;
int    g_tfSec, g_nAbove, g_nBelow;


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
void DeleteList(string &items[]){ArrayFree(items);}
void DrawBox(datetime tLeft,double top,double bot,color col,int transp,string txt,bool prov,bool faint)
  {
   string row=(string)(long)tLeft+"|"+DoubleToString(top,peerDigits)+"|"+DoubleToString(bot,peerDigits)+"|"+(string)(int)col+"|"+txt;
   if(prov) Push(g_prov,row);
   else {Push(g_all,row); if(ArraySize(g_all)>MAX_BOXES) ArrayRemove(g_all,0,1);}
  }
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
                      + DoubleToString(kB[bz], ENGINE_DIGITS) + "-" + DoubleToString(kT[bz], ENGINE_DIGITS);
         if(g_entryBoxes!="") g_entryBoxes+=";";
         g_entryBoxes+=(sd0==0 ? "upper" : "lower")+IntegerToString(r)+","+DoubleToString(kB[bz],ENGINE_DIGITS)+","+DoubleToString(kT[bz],ENGINE_DIGITS)+","+DoubleToString(bs*100,2);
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

bool DayIsNas(){return g_isNas;}
string cells[4];
color backgrounds[4],inks[4];
void DayCell(string nm,int x,int y,int w,string txt,color bg,color fg,string tip)
  {
   if(StringSubstr(nm,0,2)!="dv") return;
   int i=(int)StringToInteger(StringSubstr(nm,2));
   cells[i]=txt; backgrounds[i]=bg; inks[i]=fg;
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

void UpdateBars()
  {
   datetime cur = iTime(ENGINE_SYMBOL, _Period, 0);
   if(cur == g_lastBarTime)
      return;

   int n = CopyRates(ENGINE_SYMBOL, _Period, 0, 6000, g_rt);   // oldest -> newest, last = forming bar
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
   if(InpDayShow){DayUpdate(); DayDraw();}
  }
void Init()
  {
   peerDigits=(int)SymbolInfoInteger(InpReplayPeer,SYMBOL_DIGITS);
   string s=InpReplayPeer; StringToUpper(s);
   g_isNas=StringFind(s,"NAS")>=0 || StringFind(s,"100")>=0 || StringFind(s,"USTEC")>=0 || StringFind(s,"NDX")>=0;
   g_minPts=InpMinPts>0?InpMinPts:(g_isNas?4:6);
   g_maxPts=InpMaxPts>0?InpMaxPts:(g_isNas?12:14);
   g_tfSec=PeriodSeconds();
   g_nAbove=MathMax(0,MathMin(4,InpNAbove));
   g_nBelow=MathMax(0,MathMin(4,InpNBelow));
   DayLoadResearch(g_isNas);
   LocalLoadResearch(g_isNas);
  }
}
#undef REPLAY_PEER_ENGINE
#undef ENGINE_SYMBOL
#undef ENGINE_DIGITS
