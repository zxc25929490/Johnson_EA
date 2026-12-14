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
