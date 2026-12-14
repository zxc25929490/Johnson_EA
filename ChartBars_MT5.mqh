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