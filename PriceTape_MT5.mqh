// Price tape: for each ET trading day, the high and low of Bid and Ask from 09:25 to 16:00 ET, rebuilt from the
// broker's tick history (1 s buckets until 10:30 ET, 5 s buckets after). Tick history belongs to the server, not
// the account, so TradingNote can draw the MAE / MFE path of any trade on this server in that window, from any
// account, and of the breakout simulation. Writes MQL5\Files\TradingNote_MT5_Tape_<symbol>.tsv. Never trades.
input group "Price Tape 價格路徑"
input bool InpTape=true;            // 每天 16:00 ET 後存 09:25-16:00 ET 的 Bid/Ask 路徑（TradingNote 畫 MAE 路徑用）
input int  InpTapeBackfillDays=30;  // 補存過去幾天（從 MT5 Tick 歷史重建；只在 09:00-16:00 ET 以外補，避免卡圖）

#define TAPE_FINE_SECONDS  3900     // 09:25-10:30 ET: 1 s buckets
#define TAPE_COARSE_STEP   5        // 10:30-16:00 ET: 5 s buckets
#define TAPE_TOTAL_SECONDS 23700    // 09:25-16:00 ET

int TapeBucketCount(int fine,int coarse,int total) { return fine+(total-fine+coarse-1)/coarse; }

int TapeBucket(long msc,long startMsc,int fine,int coarse,int total)
  {
   if(msc<startMsc) return -1;
   long s=(msc-startMsc)/1000;
   if(s>=total) return -1;
   return s<fine ? (int)s : fine+(int)((s-fine)/coarse);
  }

// Pure (tested). One field per bucket, joined by ';', in points (price / point):
// "d,h,a,b" = Bid low minus the previous filled bucket's Bid low (the first filled bucket: minus origin, the "base" column),
// Bid high - Bid low, Ask low - Bid low, Ask high - Bid high. A bucket without ticks is empty.
string TapeEncode(const double &bid[],const double &ask[],const long &msc[],int n,long startMsc,
                  int fine,int coarse,int total,double point,long &origin,int &used)
  {
   origin=0; used=0;
   if(!(point>0)) return "";
   int m=TapeBucketCount(fine,coarse,total);
   long bl[],bh[],al[],ah[];
   ArrayResize(bl,m); ArrayResize(bh,m); ArrayResize(al,m); ArrayResize(ah,m);
   for(int k=0;k<m;k++) { bl[k]=LONG_MAX; bh[k]=LONG_MIN; al[k]=LONG_MAX; ah[k]=LONG_MIN; }
   for(int i=0;i<n;i++)
     {
      if(!(bid[i]>0) || !(ask[i]>0) || ask[i]<bid[i]) continue;
      int k=TapeBucket(msc[i],startMsc,fine,coarse,total);
      if(k<0) continue;
      long b=(long)MathRound(bid[i]/point), a=(long)MathRound(ask[i]/point);
      if(b<bl[k]) bl[k]=b;
      if(b>bh[k]) bh[k]=b;
      if(a<al[k]) al[k]=a;
      if(a>ah[k]) ah[k]=a;
      used++;
     }
   string text="";
   long prev=0;
   bool first=true;
   for(int k=0;k<m;k++)
     {
      if(k>0) StringAdd(text,";");
      if(bl[k]==LONG_MAX) continue;
      if(first) { origin=bl[k]; prev=origin; first=false; }
      StringAdd(text,IntegerToString(bl[k]-prev)+","+IntegerToString(bh[k]-bl[k])+","+
                     IntegerToString(al[k]-bl[k])+","+IntegerToString(ah[k]-bh[k]));
      prev=bl[k];
     }
   return text;
  }

// ---------- MT5 side ----------
int  g_tapeDays[];                 // days already in the file (yyyymmdd, ET)
int  g_tapeFailKey[], g_tapeFailN[];
uint g_tapeLastAt=0;
bool g_tapeLoaded=false;

// Live, plus tester runs that export TN7: TradingNote computes max R and the post-entry path from it.
bool TapeActive() { return InpTape && ((!InpBacktestMode && !MQLInfoInteger(MQL_TESTER)) || TJContextOn()); }

string TapePath()
  {
   string symbol=_Symbol;
   StringReplace(symbol,"/","_"); StringReplace(symbol,"\\","_"); StringReplace(symbol,":","_");
   return "TradingNote_MT5_Tape_"+symbol+".tsv";
  }

string TapeHeader()
  {
   return "tape_version\tsymbol\tday_et\tstart_srv\tfine_seconds\tcoarse_step\ttotal_seconds\t"
          "digits\tpoint\tbase\tticks\tquality\tserver\tdata";
  }

int TapeKey(datetime et) { MqlDateTime t; TimeToStruct(et,t); return t.year*10000+t.mon*100+t.day; }
string TapeDayText(int key) { return StringFormat("%04d-%02d-%02d",key/10000,(key/100)%100,key%100); }

bool TapeHas(int key)
  {
   for(int i=ArraySize(g_tapeDays)-1;i>=0;i--) if(g_tapeDays[i]==key) return true;
   return false;
  }

void TapeMark(int key) { int n=ArraySize(g_tapeDays); ArrayResize(g_tapeDays,n+1); g_tapeDays[n]=key; }

void TapeLoad()
  {
   ArrayResize(g_tapeDays,0);
   if(TJContextOn()) return; // each tester run starts a new file
   int h=FileOpen(TapePath(),FILE_READ|FILE_TXT|FILE_ANSI|FILE_SHARE_READ|FILE_SHARE_WRITE);
   if(h==INVALID_HANDLE) return;
   while(!FileIsEnding(h))
     {
      string f[];
      if(StringSplit(FileReadString(h),'\t',f)<14 || f[1]!=_Symbol || StringLen(f[2])!=10) continue;
      TapeMark((int)StringToInteger(StringSubstr(f[2],0,4))*10000+(int)StringToInteger(StringSubstr(f[2],5,2))*100+
               (int)StringToInteger(StringSubstr(f[2],8,2)));
     }
   FileClose(h);
  }

int TapeFails(int key,bool add)
  {
   int n=ArraySize(g_tapeFailKey);
   for(int i=0;i<n;i++) if(g_tapeFailKey[i]==key) { if(add) g_tapeFailN[i]++; return g_tapeFailN[i]; }
   if(!add) return 0;
   ArrayResize(g_tapeFailKey,n+1); ArrayResize(g_tapeFailN,n+1);
   g_tapeFailKey[n]=key; g_tapeFailN[n]=1;
   return 1;
  }

// false = history not available yet, retry later
bool TapeWriteDay(int key,datetime midET,string symbol)
  {
   int digits=(int)SymbolInfoInteger(symbol,SYMBOL_DIGITS);
   double point=SymbolInfoDouble(symbol,SYMBOL_POINT);
   string path=TJContextOn() ? TJContextPath("tape",symbol) : TapePath();
   int common=TJContextOn() ? FILE_COMMON : 0;
   long startSrv=(long)ETToSrv(midET+9*3600+25*60);
   long startMsc=startSrv*1000, endMsc=(startSrv+TAPE_TOTAL_SECONDS)*1000-1;
   MqlTick ticks[];
   ResetLastError();
   int n=CopyTicksRange(symbol,ticks,COPY_TICKS_INFO,(ulong)startMsc,(ulong)endMsc);
   int err=GetLastError();
   if(n<0 || (n==0 && err!=0)) { Print("[Mamba tape] ",TapeDayText(key)," history not ready (",err,"), retry later"); return false; }
   double bid[],ask[];
   long msc[];
   ArrayResize(bid,n); ArrayResize(ask,n); ArrayResize(msc,n);
   for(int i=0;i<n;i++) { bid[i]=ticks[i].bid; ask[i]=ticks[i].ask; msc[i]=ticks[i].time_msc; }
   long base=0;
   int used=0;
   string data=TapeEncode(bid,ask,msc,n,startMsc,TAPE_FINE_SECONDS,TAPE_COARSE_STEP,TAPE_TOTAL_SECONDS,point,base,used);
   string quality=used==0 ? "no_ticks" : "complete";
   if(used>0 && msc[0]>startMsc+600000) quality="late_ticks";
   if(used>0 && msc[n-1]<endMsc-1800000) quality=quality=="complete" ? "early_end" : quality+"+early_end";
   if(n>0 && err!=0) quality=quality+"+partial";
   string server=AccountInfoString(ACCOUNT_SERVER);
   StringReplace(server,"\t"," ");
   string line="1\t"+symbol+"\t"+TapeDayText(key)+"\t"+IntegerToString(startSrv)+"\t"+
               IntegerToString(TAPE_FINE_SECONDS)+"\t"+IntegerToString(TAPE_COARSE_STEP)+"\t"+IntegerToString(TAPE_TOTAL_SECONDS)+"\t"+
               IntegerToString(digits)+"\t"+DoubleToString(point,digits)+"\t"+IntegerToString(base)+"\t"+
               IntegerToString(used)+"\t"+quality+"\t"+server+"\t"+data;
   int h=FileOpen(path,FILE_READ|FILE_WRITE|FILE_TXT|FILE_ANSI|FILE_SHARE_READ|common);
   if(h==INVALID_HANDLE) { Print("[Mamba tape] cannot open ",path,": ",GetLastError()); return false; }
   if(FileSize(h)==0) FileWriteString(h,TapeHeader()+"\r\n");
   FileSeek(h,0,SEEK_END);
   FileWriteString(h,line+"\r\n");
   FileClose(h);
   Print("[Mamba tape] ",symbol," ",TapeDayText(key)," saved: ",used," ticks, ",quality);
   return true;
  }

// One day per call, newest first. Today after 16:01 ET; past days only outside 09:00-16:01 ET because the first
// history download can block the chart for a while.
void TapeTesterTick(bool atEnd);
void TapeTick()
  {
   if(!TapeActive()) return;
   if(TJContextOn()) { TapeTesterTick(false); return; }
   uint now=GetTickCount();
   if(g_tapeLastAt!=0 && now-g_tapeLastAt<3000) return;
   g_tapeLastAt=now;
   if(!g_tapeLoaded) { TapeLoad(); g_tapeLoaded=true; }
   datetime et=SrvToET(TimeTradeServer());
   MqlDateTime t;
   TimeToStruct(et,t);
   int hhmm=t.hour*100+t.min;
   bool session=hhmm>=900 && hhmm<1601;
   datetime midET=et-et%86400;
   for(int back=0;back<=MathMax(0,InpTapeBackfillDays);back++)
     {
      datetime dayET=midET-back*86400;
      MqlDateTime d;
      TimeToStruct(dayET,d);
      if(d.day_of_week==0 || d.day_of_week==6) continue;
      int key=TapeKey(dayET);
      if(TapeHas(key) || TapeFails(key,false)>=3) continue;
      if(back==0 && hhmm<1601) continue;
      if(back>0 && session) return;
      if(TapeWriteDay(key,dayET,_Symbol)) TapeMark(key);
      else TapeFails(key,true);
      return;
     }
  }

// Tester runs that export TN7: simulated days pass faster than any wall-clock throttle, so the check runs once per
// day stage (before / after 16:01 ET) and writes every missing day and symbol in one pass. atEnd (OnDeinit) also
// writes the day in progress, cut at the last tick, so a replay stopped before the close still has its tape.
int g_tapeStage=0;
void TapeTesterTick(bool atEnd)
  {
   if(!TapeActive()) return;
   datetime et=SrvToET(TimeTradeServer());
   MqlDateTime t;
   TimeToStruct(et,t);
   int hhmm=t.hour*100+t.min;
   datetime midET=et-et%86400;
   int stage=TapeKey(midET)*2+(hhmm>=1601 ? 1 : 0);
   if(!atEnd && stage==g_tapeStage) return;
   g_tapeStage=stage;
   string peer=ReplayPeerSymbol();
   int symbols=peer=="" ? 1 : 2;
   // A week back covers weekends and holidays when the run starts or jumps.
   for(int back=0;back<=7;back++)
     {
      datetime dayET=midET-back*86400;
      MqlDateTime d;
      TimeToStruct(dayET,d);
      if(d.day_of_week==0 || d.day_of_week==6) continue;
      if(back==0 && hhmm<1601 && !atEnd) continue;
      int key=TapeKey(dayET);
      for(int s=0;s<symbols;s++)
        {
         // A dual replay also records the right pane's symbol.
         int mark=key+s*100000000;
         if(TapeHas(mark) || TapeFails(mark,false)>=3) continue;
         if(TapeWriteDay(key,dayET,s==0 ? _Symbol : peer)) TapeMark(mark);
         else TapeFails(mark,true);
        }
     }
  }
