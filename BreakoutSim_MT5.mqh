// Mechanical breakout simulation from the pre-open P lines (both sides), one per symbol per day.
// Before 09:30 ET the BUY and SELL P lines are copied on every tick; the last copy before the open is the plan.
// From 09:30 the first side whose line the Bid chart crosses is entered with the same SpreadOrderLevels as a
// real B / S order, then managed like the EA: breakeven at InpBE_R, TP at InpManRR (or a custom P TP), stop on
// the broker side of the spread, and a time exit. Rows go to MQL5\Files\TradingNote_MT5_BreakoutSim_<symbol>.tsv
// with DAY / DAY RISK / LOCAL / tick speed, so TradingNote can pair each day with the live trades.
// It never sends orders. Run one chart per symbol.
input group "Breakout Sim 機械突破模擬（開盤前 P 線）"
input bool InpBreakSim=true;          // 每天用 09:30 ET 前最後的 P 線（多空兩邊）模擬機械突破，寫入 MQL5\Files（不下單）
input int  InpBreakSimTriggerMin=30;  // 開盤後幾分鐘內可觸發（30 = 到 10:00 ET）
input int  InpBreakSimCloseET=1555;   // 尚未出場時幾點以市價出場（ET，HHMM）

#define BS_NONE      0
#define BS_ENTRY     1
#define BS_BE        2
#define BS_EXIT      3
#define BS_NOTRIGGER 4

struct BreakSim
  {
   double buyEntry,buyStop,buyTP,sellEntry,sellStop,sellTP;
   bool   buyCustom,sellCustom,follow,done,be;
   double rr,beR,beOff,tick;
   int    digits,side;
   double bid0,ask0,fill,sl,tp,risk,exitPrice,r,mfe,mae;
   long   entryMsc,exitMsc;
   string reason;
  };

int BreakSimExit(BreakSim &s,double price,long msc,string why)
  {
   bool buy=s.side==0;
   s.exitPrice=price;
   s.r=(buy ? price-s.fill : s.fill-price)/s.risk;
   s.exitMsc=msc; s.reason=why; s.done=true;
   return BS_EXIT;
  }

// Pure step (tested). Prices: BUY triggers and exits on Bid, SELL exits on Ask, as at the broker.
int BreakSimStep(BreakSim &s,double bid,double ask,long msc,long triggerEnd,long closeAt)
  {
   if(s.done || !MathIsValidNumber(bid) || !MathIsValidNumber(ask) || bid<=0 || ask<bid) return BS_NONE;
   if(s.side<0)
     {
      if(msc>triggerEnd) { s.done=true; s.reason="no_trigger"; s.exitMsc=msc; return BS_NOTRIGGER; }
      bool up=s.buyEntry>0 && s.buyStop>0 && bid>=s.buyEntry;
      bool down=s.sellEntry>0 && s.sellStop>0 && bid<=s.sellEntry;
      if(!up && !down) return BS_NONE;
      if(up && down) { s.done=true; s.reason="both_sides"; s.exitMsc=msc; return BS_NOTRIGGER; }
      double sl=0,tp=0,off=0;
      if(!SpreadOrderLevels(up,s.follow,bid,ask,up ? s.buyEntry : s.sellEntry,up ? s.buyStop : s.sellStop,
                            up ? s.buyCustom : s.sellCustom,up ? s.buyTP : s.sellTP,s.rr,s.tick,s.digits,sl,tp,off))
        { s.done=true; s.reason="levels_rejected"; s.exitMsc=msc; return BS_NOTRIGGER; }
      s.side=up ? 0 : 1;
      s.bid0=bid; s.ask0=ask; s.fill=up ? ask : bid; s.sl=sl; s.tp=tp;
      s.risk=up ? s.fill-sl : sl-s.fill;
      s.entryMsc=msc; s.mfe=0; s.mae=0; s.be=false;
      if(s.risk<=0) { s.side=-1; s.done=true; s.reason="levels_rejected"; s.exitMsc=msc; return BS_NOTRIGGER; }
      return BS_ENTRY;
     }
   bool buy=s.side==0;
   double px=buy ? bid : ask;
   double move=(buy ? px-s.fill : s.fill-px)/s.risk;
   if(move>s.mfe) s.mfe=move;
   if(move<s.mae) s.mae=move;
   if(buy ? bid<=s.sl : ask>=s.sl) return BreakSimExit(s,px,msc,s.be ? "breakeven" : "stop");
   if(s.tp>0 && (buy ? bid>=s.tp : ask<=s.tp)) return BreakSimExit(s,s.tp,msc,"target");
   if(msc>=closeAt) return BreakSimExit(s,px,msc,"time");
   if(!s.be && s.beR>0 && move>=s.beR)
     {
      double target=buy ? s.fill+s.beOff : s.fill-s.beOff;
      target=NormalizeDouble(MathRound(target/s.tick)*s.tick,s.digits);
      if(buy ? target>s.sl : target<s.sl) s.sl=target;
      s.be=true;
      return BS_BE;
     }
   return BS_NONE;
  }

// ---------- MT5 side ----------
#define BSW_PLAN  1
#define BSW_ENTRY 2
#define BSW_BE    4
#define BSW_FINAL 8
#define BSW_LOCAL 16

BreakSim g_bs;
int    g_bsDay=0;              // ET yyyymmdd the state belongs to
bool   g_bsCaptured=false,g_bsStarted=false,g_bsReplay=false;
int    g_bsWritten=0;          // rows already in the file for today
string g_bsCapture="";

bool BreakSimActive()
  { return InpBreakSim && ((!InpBacktestMode && !MQLInfoInteger(MQL_TESTER)) || TJContextOn()); }

string BreakSimPath()
  {
   string symbol=_Symbol;
   StringReplace(symbol,"/","_"); StringReplace(symbol,"\\","_"); StringReplace(symbol,":","_");
   return "TradingNote_MT5_BreakoutSim_"+symbol+".tsv";
  }

// Tester runs that export TN7 write a per-run file in Common\Files; live keeps its own file.
string BreakSimFile() { return TJContextOn() ? TJContextPath("sim",_Symbol) : BreakSimPath(); }
int BreakSimFlags() { return TJContextOn() ? FILE_COMMON : 0; }

string BreakSimHeader()
  {
   return "record\tday_et\tsymbol\tprofile\ttime_srv\ttime_msc\tcapture\t"
          "buy_entry\tbuy_sl\tbuy_tp\tsell_entry\tsell_sl\tsell_tp\trr\tsl_mode\tbe_r\t"
          "day_state\tday_pct\tday_source\tday_risk\tboxes_mode\tboxes\t"
          "side\tbid\task\tfill\tsl\ttp\trisk\t"
          "local_group\tlocal_pct\tlocal_at\tspeed\t"
          "exit_price\tr\treason\tmfe_r\tmae_r\tserver";
  }

string BreakSimPx(double v) { return v>0 && MathIsValidNumber(v) ? DoubleToString(v,_Digits) : ""; }
string BreakSimNum(double v,int d) { return v!=EMPTY_VALUE && MathIsValidNumber(v) ? DoubleToString(v,d) : ""; }
string BreakSimClean(string v) { StringReplace(v,"\t"," "); StringReplace(v,"\r"," "); StringReplace(v,"\n"," "); return v; }

string BreakSimDayText(int key)
  { return StringFormat("%04d-%02d-%02d",key/10000,(key/100)%100,key%100); }

void BreakSimWrite(string record,int bit,long msc,bool live)
  {
   if((g_bsWritten & bit)!=0) return;
   DayUpdate();
   bool buy=g_bs.side==0, entered=g_bs.side>=0;
   datetime at=(datetime)(msc/1000);
   bool local=live && g_lcT>0 && g_lcT<=(long)at+1 && (long)at-g_lcT<=120;
   bool speed=live && g_lastSpeed!=EMPTY_VALUE && g_lastMsc>0 && msc-g_lastMsc<5000;
   bool exitRow=record=="EXIT" || record=="NOTRIGGER";
   string dayRisk=g_dayState=="LOW" ? "HIGH_STOP_RISK" : ((g_dayState=="HIGH" || g_dayState=="MID") ? "NORMAL" : "N/A");
   string line=record+"\t"+BreakSimDayText(g_bsDay)+"\t"+_Symbol+"\t"+(DayIsNas() ? "NAS100" : "US30")+"\t"+
               IntegerToString((long)at)+"\t"+IntegerToString(msc)+"\t"+(live ? g_bsCapture : "replay")+"\t"+
               BreakSimPx(g_bs.buyEntry)+"\t"+BreakSimPx(g_bs.buyStop)+"\t"+(g_bs.buyCustom ? BreakSimPx(g_bs.buyTP) : "")+"\t"+
               BreakSimPx(g_bs.sellEntry)+"\t"+BreakSimPx(g_bs.sellStop)+"\t"+(g_bs.sellCustom ? BreakSimPx(g_bs.sellTP) : "")+"\t"+
               BreakSimNum(g_bs.rr,2)+"\t"+(g_bs.follow ? "fill_distance" : "absolute")+"\t"+BreakSimNum(g_bs.beR,2)+"\t"+
               g_dayState+"\t"+BreakSimNum(g_dayPct,2)+"\t"+(g_dayPct==EMPTY_VALUE ? "" : (g_dayFromTbl ? "research_table" : "broker_m1"))+"\t"+dayRisk+"\t"+
               BreakSimClean(g_entryBoxMode)+"\t"+BreakSimClean(g_entryBoxes)+"\t"+
               (entered ? (buy ? "BUY" : "SELL") : "")+"\t"+
               (entered ? BreakSimPx(g_bs.bid0)+"\t"+BreakSimPx(g_bs.ask0)+"\t"+BreakSimPx(g_bs.fill)+"\t"+BreakSimPx(g_bs.sl)+"\t"+
                          BreakSimPx(g_bs.tp)+"\t"+BreakSimNum(g_bs.risk,_Digits) : "\t\t\t\t\t")+"\t"+
               (local ? LocalGroup(g_lcPct) : "N/A")+"\t"+(local ? BreakSimNum(g_lcPct,2) : "")+"\t"+(local ? IntegerToString(g_lcT) : "")+"\t"+
               (speed ? BreakSimNum(g_lastSpeed,4) : "")+"\t"+
               (exitRow && entered ? BreakSimPx(g_bs.exitPrice)+"\t"+BreakSimNum(g_bs.r,4) : "\t")+"\t"+
               (exitRow ? g_bs.reason : "")+"\t"+
               (entered && (exitRow || record=="BE") ? BreakSimNum(g_bs.mfe,4)+"\t"+BreakSimNum(g_bs.mae,4) : "\t")+"\t"+
               BreakSimClean(AccountInfoString(ACCOUNT_SERVER));
   int h=FileOpen(BreakSimFile(),FILE_READ|FILE_WRITE|FILE_TXT|FILE_ANSI|FILE_SHARE_READ|BreakSimFlags());
   if(h==INVALID_HANDLE) { Print("[Mamba sim] cannot open ",BreakSimFile(),": ",GetLastError()); return; }
   if(FileSize(h)==0) FileWriteString(h,BreakSimHeader()+"\r\n");
   FileSeek(h,0,SEEK_END);
   FileWriteString(h,line+"\r\n");
   FileClose(h);
   g_bsWritten|=bit;
  }

void BreakSimRecord(int ev,long msc,bool live)
  {
   if(ev==BS_ENTRY) BreakSimWrite("ENTRY",BSW_ENTRY,msc,live);
   else if(ev==BS_BE) BreakSimWrite("BE",BSW_BE,msc,live);
   else if(ev==BS_EXIT) BreakSimWrite("EXIT",BSW_FINAL,msc,live);
   else if(ev==BS_NOTRIGGER) BreakSimWrite("NOTRIGGER",BSW_FINAL,msc,live);
  }

void BreakSimSettings()
  {
   double tick=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   g_bs.tick=tick>0 ? tick : _Point;
   g_bs.digits=_Digits;
   g_bs.rr=InpPTP ? InpTP3_R : InpManRR;
   g_bs.follow=InpPlanSLMode==PLAN_SL_FILL_DISTANCE;
   g_bs.beR=InpBE ? InpBE_R : 0;
   g_bs.beOff=InpBE_Off;
  }

// Copies both P sides; called on every pre-open tick so the last one before 09:30 wins.
void BreakSimCapture(string how)
  {
   double entry,stop,tp;
   bool custom;
   if(ReplayPlanLevels(0,0,entry,stop,tp,custom))
     {
      // Dual replay keeps its P per pane; the left pane is this chart's symbol.
      g_bs.buyEntry=entry; g_bs.buyStop=stop; g_bs.buyCustom=custom; g_bs.buyTP=custom ? tp : 0;
      ReplayPlanLevels(0,1,entry,stop,tp,custom);
      g_bs.sellEntry=entry; g_bs.sellStop=stop; g_bs.sellCustom=custom; g_bs.sellTP=custom ? tp : 0;
     }
   else
     {
      PlanEnsure();
      g_bs.buyEntry=g_planEntries[0]; g_bs.buyStop=g_planStops[0];
      g_bs.sellEntry=g_planEntries[1]; g_bs.sellStop=g_planStops[1];
      g_bs.buyCustom=g_planTPCustom[0]; g_bs.buyTP=g_planTPCustom[0] ? g_planTP[0] : 0;
      g_bs.sellCustom=g_planTPCustom[1]; g_bs.sellTP=g_planTPCustom[1] ? g_planTP[1] : 0;
     }
   BreakSimSettings();
   g_bsCaptured=true; g_bsCapture=how;
  }

void BreakSimNewDay(int key)
  {
   ZeroMemory(g_bs);
   g_bs.side=-1;
   g_bsDay=key; g_bsCaptured=false; g_bsStarted=false; g_bsReplay=false; g_bsWritten=0; g_bsCapture="";
   // Rows already written today (EA restarted): restore the plan and replay the missed ticks.
   int h=FileOpen(BreakSimFile(),FILE_READ|FILE_TXT|FILE_ANSI|FILE_SHARE_READ|FILE_SHARE_WRITE|BreakSimFlags());
   if(h==INVALID_HANDLE) return;
   string day=BreakSimDayText(key);
   while(!FileIsEnding(h))
     {
      string f[];
      if(StringSplit(FileReadString(h),'\t',f)<39 || f[1]!=day || f[2]!=_Symbol) continue;
      if(f[0]=="PLAN")
        {
         g_bsWritten|=BSW_PLAN;
         g_bs.buyEntry=StringToDouble(f[7]); g_bs.buyStop=StringToDouble(f[8]);
         g_bs.buyCustom=f[9]!=""; g_bs.buyTP=StringToDouble(f[9]);
         g_bs.sellEntry=StringToDouble(f[10]); g_bs.sellStop=StringToDouble(f[11]);
         g_bs.sellCustom=f[12]!=""; g_bs.sellTP=StringToDouble(f[12]);
         BreakSimSettings();
         g_bs.rr=StringToDouble(f[13]); g_bs.follow=f[14]=="fill_distance"; g_bs.beR=StringToDouble(f[15]);
         g_bsCapture=f[6];
        }
      else if(f[0]=="ENTRY") g_bsWritten|=BSW_ENTRY;
      else if(f[0]=="BE") g_bsWritten|=BSW_BE;
      else if(f[0]=="EXIT" || f[0]=="NOTRIGGER") g_bsWritten|=BSW_FINAL;
      else if(f[0]=="LOCAL") g_bsWritten|=BSW_LOCAL;
     }
   FileClose(h);
   if((g_bsWritten & BSW_PLAN)!=0) { g_bsCaptured=true; g_bsStarted=true; g_bsReplay=true; }
  }

// Feed the ticks missed while the EA was not running, from the open to now.
bool BreakSimReplay(long openSrv,long nowMsc,long triggerEnd,long closeAt)
  {
   MqlTick ticks[];
   int n=CopyTicksRange(_Symbol,ticks,COPY_TICKS_ALL,(ulong)openSrv*1000,(ulong)nowMsc);
   if(n<0) return false; // history still loading: retry on the next tick
   for(int i=0;i<n && !g_bs.done;i++)
     {
      if(ticks[i].bid<=0 || ticks[i].ask<=0) continue;
      BreakSimRecord(BreakSimStep(g_bs,ticks[i].bid,ticks[i].ask,ticks[i].time_msc,triggerEnd,closeAt),ticks[i].time_msc,false);
     }
   return true;
  }

void BreakSimTick()
  {
   if(!BreakSimActive()) return;
   MqlTick q;
   if(!SymbolInfoTick(_Symbol,q) || q.bid<=0 || q.ask<=0 || q.time_msc<=0) return;
   datetime now=(datetime)(q.time_msc/1000);
   datetime et=SrvToET(now);
   MqlDateTime t;
   TimeToStruct(et,t);
   if(t.day_of_week==0 || t.day_of_week==6) return;
   int key=t.year*10000+t.mon*100+t.day;
   if(key!=g_bsDay) BreakSimNewDay(key);
   datetime midET=et-et%86400;
   long openSrv=(long)ETToSrv(midET+9*3600+30*60);
   long triggerEnd=((long)openSrv+MathMax(1,InpBreakSimTriggerMin)*60)*1000-1;
   int hhmm=MathMax(0,MathMin(2359,InpBreakSimCloseET));
   long closeAt=(long)ETToSrv(midET+(hhmm/100)*3600+(hhmm%100)*60)*1000;
   if((long)now<openSrv)
     {
      if((long)now>=openSrv-300) BreakSimCapture("pre_open");
      return;
     }
   if(!g_bsStarted)
     {
      if(q.time_msc>triggerEnd) return;                 // started too late to have a plan today
      if(!g_bsCaptured) { BreakSimCapture("late_start"); g_bsReplay=true; } // attached after 09:30: current P, flagged, replayed from the open
      g_bsStarted=true;
      BreakSimWrite("PLAN",BSW_PLAN,q.time_msc,true);
     }
   if(g_bsReplay)
     {
      if(!BreakSimReplay(openSrv,q.time_msc,triggerEnd,closeAt)) return;
      g_bsReplay=false;
     }
   BreakSimRecord(BreakSimStep(g_bs,q.bid,q.ask,q.time_msc,triggerEnd,closeAt),q.time_msc,true);
   // Final LOCAL of the 09:30-10:00 window, independent of the trade.
   if((g_bsWritten & BSW_LOCAL)==0 && (long)now>=openSrv+1830)
      BreakSimWrite("LOCAL",BSW_LOCAL,q.time_msc,true);
  }
