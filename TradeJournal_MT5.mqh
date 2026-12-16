// TradingNote TN7. Observe confirmed deals, never plans, orders or simulated labels.
// All timestamps are broker wall time; price changes use the same unit as Tick Speed.
enum TJMode
  {
   TJ_BACKTEST=0, // 回測
   TJ_REPLAY=1    // 復盤
  };
input group "TradingNote | TN7"
input bool InpJournalExport=true; // 自動匯出回測與視覺化復盤成交到共用資料夾
input TJMode InpJournalMode=TJ_BACKTEST; // 資料分類（手動選擇，與視覺化模式無關）

struct TJFill
  {
   ulong ticket,position;
   long msc;
   string symbol,reason;
   int side,kind;
   double price,lots,sl,tp,profit,commission,swap,fee;
  };

struct TJWindow
  {
   int ticks;
   double peak,move,path;
  };

struct TJTrade
  {
   TJFill first;
   ulong lastDeal;
   long pathThrough,maeAt,mfeAt;
   double unit,volume,entered,entryValue,exitValue,exited;
   double profit,commission,swap,fee,riskMoney,riskUnits;
   double mae,mfe,spread,speed;
   int direction;
   bool scaled,partial,hasQuotes;
   TJWindow second,five,thirty;
   string exits,profile,day,local;
   double dayPct,localPct;
  };

TJTrade tjTrades[];
bool tjEnabled=false;
string tjRun,tjMode,tjPath,tjPending;
ulong tjRetryAfter=0;

string TJ_Header()
  {
   return "record_version\tsource\trun_id\tposition_id\tentry_deal\texit_deal\tsymbol\tdirection\tlots\tentry_time\texit_time\tentry\texit_price\tstop_loss\ttake_profit"
          "\tinitial_risk_points\ttp_points\tplanned_rr\tfinal_stop_loss\tfinal_take_profit\tentry_spread_points\tentry_speed_pts_s\tentry_tick_direction"
          "\tpre_5s_ticks\tpre_5s_peak_pts_s\tpre_5s_move_points\tmfe_points\tmae_points\tmfe_r\tmae_r\tmfe_seconds\tmae_seconds\tholding_seconds"
          "\tgross_profit\tcommission\tswap\tfee\tnet_profit\tcurrency\texit_reason\tpoint_size\tcapture_quality\tmode\tinitial_risk_money\tnet_r"
          "\tpre_1s_ticks\tpre_1s_peak_pts_s\tpre_1s_move_points\tpre_30s_ticks\tpre_30s_peak_pts_s\tpre_30s_move_points\texits"
          "\tpre_1s_path_points\tpre_5s_path_points\tpre_30s_path_points\tobtr_profile\tday_state\tday_pct\tlocal_state\tlocal_pct";
  }

string TJ_Time(long msc)
  {
   return TimeToString((datetime)(msc/1000),TIME_DATE|TIME_SECONDS)+StringFormat(".%03d",(int)(msc%1000));
  }

string TJ_Num(double x)
  {
   return x==EMPTY_VALUE || !MathIsValidNumber(x) ? "" : DoubleToString(x,8);
  }

string TJ_Positive(double x){return x>0 ? TJ_Num(x) : "";}
string TJ_Ratio(double value,double divisor){return divisor>0 ? TJ_Num(value/divisor) : "";}

void TJ_RecordPrice(TJTrade &t,long msc,double price)
  {
   if(price<=0 || msc<t.first.msc || t.entered<=0) return;
   double move=t.first.side*(price-t.entryValue/t.entered)/t.unit;
   if(move>t.mfe){t.mfe=move; t.mfeAt=msc;}
   if(-move>t.mae){t.mae=-move; t.maeAt=msc;}
  }

// Intervals are (entry - window, entry]. Rates, path and displacement need
// at least two in-window quotes. Missing history is distinct from no movement.
void TJ_Window(TJWindow &w,MqlTick &quotes[],int count,long from,long until,double unit)
  {
   double start=0,prev=0;
   long last=0;
   w.ticks=0;
   w.peak=EMPTY_VALUE;
   w.path=EMPTY_VALUE;
   w.move=EMPTY_VALUE;
   for(int i=0;i<count;i++)
     {
      long at=quotes[i].time_msc;
      double bid=quotes[i].bid;
      if(at<=from || at>until || bid<=0 || quotes[i].ask<bid) continue;
      if(w.ticks==0) start=bid;
      else
        {
         double step=MathAbs(bid-prev)/unit;
         w.path=(w.path==EMPTY_VALUE?0:w.path)+step;
         w.move=(bid-start)/unit;
         if(at>last)
           {
            double rate=step*1000.0/(at-last);
            if(w.peak==EMPTY_VALUE || rate>w.peak) w.peak=rate;
           }
        }
      w.ticks++; prev=bid; last=at;
     }
   if(count<=0) w.ticks=-1;
  }

string TJ_WindowFields(TJWindow &w)
  {
   return (w.ticks<0?"":(string)w.ticks)+"\t"+TJ_Num(w.peak)+"\t"+TJ_Num(w.move);
  }

void TJ_PreEntry(TJTrade &t,MqlTick &quotes[],int count)
  {
   long end=t.first.msc;
   TJ_Window(t.second,quotes,count,end-1000,end,t.unit);
   TJ_Window(t.five,quotes,count,end-5000,end,t.unit);
   TJ_Window(t.thirty,quotes,count,end-30000,end,t.unit);
   long prevTime=0;
   double prevBid=0,executable=0;
   t.speed=EMPTY_VALUE; t.spread=EMPTY_VALUE;
   for(int i=0;i<count;i++)
     {
      MqlTick q=quotes[i];
      if(q.time_msc>end || q.bid<=0 || q.ask<q.bid) continue;
      t.spread=(q.ask-q.bid)/t.unit;
      executable=t.first.side>0?q.bid:q.ask;
      // Match the on-chart label, which skips repeated millisecond timestamps.
      if(q.time_msc<=prevTime) continue;
      if(prevTime>0)
        {
         if(q.bid!=prevBid) t.direction=q.bid>prevBid ? 1 : -1;
         t.speed=MathAbs(q.bid-prevBid)*1000.0/((q.time_msc-prevTime)*t.unit);
        }
      prevTime=q.time_msc; prevBid=q.bid;
     }
   if(executable>0)
     {
      TJ_RecordPrice(t,end,executable);
      t.hasQuotes=true;
     }
   else t.partial=true;
  }

void TJ_Quotes(TJTrade &t,MqlTick &quotes[],int count,long until)
  {
   for(int i=0;i<count;i++)
     {
      long at=quotes[i].time_msc;
      if(at<=t.pathThrough || at>until) continue;
      double px=t.first.side>0 ? quotes[i].bid : quotes[i].ask;
      if(px<=0){t.partial=true; continue;}
      TJ_RecordPrice(t,at,px);
      t.hasQuotes=true;
     }
   t.pathThrough=until;
  }

// Resolve the symbol's own quote history through the fill only. This also
// captures peer ticks between OnTick events on the primary symbol.
void TJ_Through(TJTrade &t,long until)
  {
   MqlTick quotes[];
   while(t.pathThrough<until)
     {
      long end=MathMin(until,t.pathThrough+1800000);
      ResetLastError();
      int count=CopyTicksRange(t.first.symbol,quotes,COPY_TICKS_INFO,(ulong)(t.pathThrough+1),(ulong)end);
      if(count<0 || GetLastError()!=0)
        {
         t.partial=true;
         if(count<0){t.pathThrough=until; return;}
        }
      TJ_Quotes(t,quotes,count,end);
     }
  }

void TJ_Context(TJTrade &t)
  {
   bool peer=t.first.symbol!=_Symbol;
   bool nas=peer?ReplayPeer::g_isNas:g_isNas;
   t.profile=nas?"NAS100":(StringFind(t.first.symbol,"30")>=0?"US30":t.first.symbol);
   t.dayPct=EMPTY_VALUE; t.localPct=EMPTY_VALUE;
   if(!InpDayShow || (MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE))) return;
   t.day=peer?ReplayPeer::g_dayState:g_dayState;
   t.dayPct=peer?ReplayPeer::g_dayPct:g_dayPct;
   long stamp=peer?ReplayPeer::g_lcT:g_lcT;
   long age=t.first.msc/1000-stamp;
   if(!InpLocalShow || stamp<=0 || age<0 || age>120) return;
   t.localPct=peer?ReplayPeer::g_lcPct:g_lcPct;
   if(t.localPct!=EMPTY_VALUE) t.local=LocalGroup(t.localPct);
  }

string TJ_Row(TJTrade &t,TJFill &d,string currency)
  {
   double entry=t.entryValue/t.entered;
   double risk=t.first.sl>0?(entry-t.first.sl)*t.first.side/t.unit:0;
   double target=t.first.tp>0?(t.first.tp-entry)*t.first.side/t.unit:0;
   double net=t.profit+t.commission+t.swap+t.fee;
   double riskMoney=TJ_RiskMoney(t.riskUnits,(t.exitValue-entry*t.exited)*t.first.side,t.profit,t.riskMoney);
   string quality=t.partial || !t.hasQuotes?"PARTIAL":(t.scaled?"SCALED":"TICKS");
   return "TN7\tMT5\t"+tjRun+"\t"+(string)t.first.position+"\t"+(string)t.first.ticket+"\t"+(string)d.ticket+"\t"+t.first.symbol+"\t"+
          (t.first.side>0?"BUY":"SELL")+"\t"+TJ_Num(t.entered)+"\t"+TJ_Time(t.first.msc)+"\t"+TJ_Time(d.msc)+"\t"+
          TJ_Num(entry)+"\t"+TJ_Num(t.exitValue/t.exited)+"\t"+TJ_Positive(t.first.sl)+"\t"+TJ_Positive(t.first.tp)+"\t"+
          TJ_Positive(risk)+"\t"+TJ_Positive(target)+"\t"+(target>0?TJ_Ratio(target,risk):"")+"\t"+TJ_Positive(d.sl)+"\t"+TJ_Positive(d.tp)+"\t"+
          TJ_Num(t.spread)+"\t"+TJ_Num(t.speed)+"\t"+(t.speed==EMPTY_VALUE?"":(string)t.direction)+"\t"+
          TJ_WindowFields(t.five)+"\t"+TJ_Num(t.mfe)+"\t"+TJ_Num(t.mae)+"\t"+TJ_Ratio(t.mfe,risk)+"\t"+TJ_Ratio(t.mae,risk)+"\t"+
          (t.mfeAt>0?TJ_Num((t.mfeAt-t.first.msc)/1000.0):"")+"\t"+(t.maeAt>0?TJ_Num((t.maeAt-t.first.msc)/1000.0):"")+"\t"+
          TJ_Num((d.msc-t.first.msc)/1000.0)+"\t"+TJ_Num(t.profit)+"\t"+TJ_Num(t.commission)+"\t"+TJ_Num(t.swap)+"\t"+TJ_Num(t.fee)+"\t"+
          TJ_Num(net)+"\t"+currency+"\t"+d.reason+"\t"+TJ_Num(t.unit)+"\t"+quality+"\t"+tjMode+"\t"+TJ_Positive(riskMoney)+"\t"+
          TJ_Ratio(net,riskMoney)+"\t"+TJ_WindowFields(t.second)+"\t"+TJ_WindowFields(t.thirty)+"\t"+t.exits+"\t"+
          TJ_Num(t.second.path)+"\t"+TJ_Num(t.five.path)+"\t"+TJ_Num(t.thirty.path)+"\t"+t.profile+"\t"+t.day+"\t"+TJ_Num(t.dayPct)+"\t"+
          t.local+"\t"+TJ_Num(t.localPct);
  }

// Risk in account money, read from the trade's own realized P/L (money per price unit per lot):
// the .cash index shortcut in TN_MoneyForDistance assumes 1 per point, but some tester setups pay 100.
// riskUnits = sum |entry fill - first SL| x lots; move = realized price move x lots, signed for the side.
// Falls back to the estimate when the P/L is too small to read (cent rounding) or disagrees in sign.
double TJ_RiskMoney(double riskUnits,double move,double gross,double fallback)
  {
   if(!(riskUnits>0)) return fallback;
   if(!MathIsValidNumber(move) || !MathIsValidNumber(gross) || MathAbs(gross)<1.0 || MathAbs(move)<1e-9) return fallback;
   double scale=gross/move;
   return MathIsValidNumber(scale) && scale>0 ? riskUnits*scale : fallback;
  }

void TJ_Flush()
  {
   if(tjPending=="") return;
   int h=FileOpen(tjPath,FILE_COMMON|FILE_READ|FILE_WRITE|FILE_TXT|FILE_ANSI|FILE_SHARE_READ,0,CP_UTF8);
   if(h!=INVALID_HANDLE)
     {
      string header=FileSize(h)==0?TJ_Header()+"\r\n":"";
      if(FileSeek(h,0,SEEK_END) && FileWriteString(h,header+tjPending)>0) tjPending="";
      FileClose(h);
     }
   if(tjPending!="")
     {
      Print("TN7: cannot append ",tjPath," (",GetLastError(),"), retrying");
      tjRetryAfter=GetTickCount64()+5000;
     }
  }

void TJ_Tick()
  {
   if(tjEnabled && tjPending!="" && GetTickCount64()>=tjRetryAfter) TJ_Flush();
  }

// Filename-safe symbol for per-run context files; the file content keeps the real symbol.
string TJFileSymbol(string symbol)
  {
   string res="";
   for(int i=0;i<StringLen(symbol);i++)
     {
      ushort c=StringGetCharacter(symbol,i);
      bool keep=(c>='A' && c<='Z') || (c>='a' && c<='z') || (c>='0' && c<='9') || c=='_' || c=='-';
      res+=keep ? ShortToString(c) : "_";
     }
   return res;
  }

bool TJContextOn() { return tjEnabled; }

// Per-run price tape and breakout simulation files, named by the same run id as the TN7 journal.
string TJContextPath(string kind,string symbol)
  {
   if(!tjEnabled) return "";
   FolderCreate("TradingNote\\Trades\\context",FILE_COMMON);
   return "TradingNote\\Trades\\context\\TN-"+kind+"-"+tjRun+"-"+TJFileSymbol(symbol)+".tsv";
  }

void TJ_Init()
  {
   tjEnabled=InpJournalExport && MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_OPTIMIZATION);
   if(!tjEnabled) return;
   ArrayFree(tjTrades);
   tjPending=""; tjRetryAfter=0;
   tjMode=InpJournalMode==TJ_REPLAY?"replay":"backtest";
   tjRun=(string)(long)TimeLocal()+"-"+(string)ChartID()+"-"+(string)GetTickCount64()+"-"+(string)GetMicrosecondCount();
   string folder="TradingNote\\Trades\\"+tjMode;
   FolderCreate("TradingNote",FILE_COMMON);
   FolderCreate("TradingNote\\Trades",FILE_COMMON);
   FolderCreate(folder,FILE_COMMON);
   tjPath=folder+"\\TN-"+tjMode+"-"+tjRun+".tsv";
   Print("TN7: closed trades -> Common\\Files\\",tjPath);
  }

void TJ_Accrue(TJTrade &t,TJFill &d)
  {
   t.lastDeal=d.ticket;
   t.profit+=d.profit; t.commission+=d.commission; t.swap+=d.swap; t.fee+=d.fee;
  }

void TJ_Add(TJTrade &t,TJFill &d)
  {
   TJ_Accrue(t,d);
   if(t.entered>0) t.scaled=true;
   t.entered+=d.lots; t.volume+=d.lots;
   t.entryValue+=d.price*d.lots;
   if(t.first.sl>0 && (d.price-t.first.sl)*d.side>0)
     {
      t.riskMoney+=TN_MoneyForDistance(d.symbol,d.lots,MathAbs(d.price-t.first.sl));
      t.riskUnits+=MathAbs(d.price-t.first.sl)*d.lots;
     }
  }

void TJ_Exit(TJTrade &t,TJFill &d)
  {
   TJ_Accrue(t,d);
   TJ_RecordPrice(t,d.msc,d.price);
   t.volume-=d.lots; t.exited+=d.lots; t.exitValue+=d.price*d.lots;
   if(t.exits!="") t.exits+=";";
   t.exits+=TJ_Time(d.msc)+"|"+TJ_Num(d.price)+"|"+TJ_Num(d.lots)+"|"+d.reason;
  }

bool TJ_Own(TJFill &d)
  {
   // In the isolated tester session, include manual orders as well as EA fills.
   return d.symbol==_Symbol || (replayActive && d.symbol==InpReplayPeer);
  }

void TJ_Start(TJFill &d)
  {
   TJTrade t;
   ZeroMemory(t);
   t.first=d;
   t.unit=InpSpeedPoint>0?InpSpeedPoint:1.0;
   t.pathThrough=d.msc;
   TJ_Add(t,d);
   TJ_Context(t);
   MqlTick quotes[];
   ResetLastError();
   int count=CopyTicksRange(d.symbol,quotes,COPY_TICKS_INFO,(ulong)(d.msc-30000),(ulong)d.msc);
   if(count<=0 || GetLastError()!=0) t.partial=true;
   TJ_PreEntry(t,quotes,count);
   int n=ArraySize(tjTrades);
   if(ArrayResize(tjTrades,n+1)==n+1) tjTrades[n]=t;
  }

void TJ_Process(TJFill &d)
  {
   if(d.lots<=0 || d.price<=0 || d.position==0 || d.msc<=0) return;
   int n=ArraySize(tjTrades),i=n-1;
   while(i>=0 && (tjTrades[i].first.position!=d.position || tjTrades[i].first.symbol!=d.symbol)) i--;
   if(i<0)
     {
      if(d.kind==DEAL_ENTRY_IN && TJ_Own(d)) TJ_Start(d);
      return;
     }
   if(d.ticket==tjTrades[i].lastDeal || d.msc<tjTrades[i].pathThrough) return;
   TJ_Through(tjTrades[i],d.msc);
   if(d.kind==DEAL_ENTRY_IN)
     {
      TJ_Add(tjTrades[i],d);
      return;
     }

   // A netting reversal closes the old leg then starts a new one. Only
   // commissions and deal fees are volume split. Profit and swap close the old leg.
   TJFill closing=d;
   bool reversal=d.kind==DEAL_ENTRY_INOUT && d.lots>tjTrades[i].volume+1e-8;
   if(reversal)
     {
      closing.lots=tjTrades[i].volume;
      closing.commission*=closing.lots/d.lots;
      closing.fee*=closing.lots/d.lots;
      closing.sl=0; closing.tp=0;
     }
   TJ_Exit(tjTrades[i],closing);
   if(tjTrades[i].volume>1e-8) return;
   tjPending+=TJ_Row(tjTrades[i],closing,AccountInfoString(ACCOUNT_CURRENCY))+"\r\n";
   TJ_Flush();
   if(i!=n-1) tjTrades[i]=tjTrades[n-1];
   ArrayResize(tjTrades,n-1);
   if(reversal && TJ_Own(d))
     {
      TJFill next=d;
      next.lots-=closing.lots; next.profit=0; next.swap=0;
      next.commission-=closing.commission; next.fee-=closing.fee;
      TJ_Start(next);
     }
  }

void TJ_ReadDeal(ulong ticket)
  {
   long kind=HistoryDealGetInteger(ticket,DEAL_TYPE);
   if(kind!=DEAL_TYPE_BUY && kind!=DEAL_TYPE_SELL) return;
   TJFill d;
   d.symbol=HistoryDealGetString(ticket,DEAL_SYMBOL);
   if(d.symbol!=_Symbol && (!replayActive || d.symbol!=InpReplayPeer)) return;
   d.ticket=ticket;
   d.side=kind==DEAL_TYPE_BUY?1:-1;
   d.kind=(int)HistoryDealGetInteger(ticket,DEAL_ENTRY);
   d.position=(ulong)HistoryDealGetInteger(ticket,DEAL_POSITION_ID);
   d.msc=HistoryDealGetInteger(ticket,DEAL_TIME_MSC);
   d.price=HistoryDealGetDouble(ticket,DEAL_PRICE);
   d.lots=HistoryDealGetDouble(ticket,DEAL_VOLUME);
   d.sl=HistoryDealGetDouble(ticket,DEAL_SL);
   d.tp=HistoryDealGetDouble(ticket,DEAL_TP);
   // DEAL_TP records the request before simulated latency. Accept a fill-based
   // target only when this specific Replay P position actually carries it.
   if(replayActive && d.kind==DEAL_ENTRY_IN && d.sl>0 &&
      HistoryDealGetString(ticket,DEAL_COMMENT)=="Replay P")
     {
      int pane=d.symbol==_Symbol?0:1;
      double adjusted=planners[pane].Target(d.side>0?0:1,d.price,d.sl);
      for(int j=PositionsTotal()-1;j>=0;j--)
        {
         if(PositionGetSymbol(j)!=d.symbol || (ulong)PositionGetInteger(POSITION_IDENTIFIER)!=d.position) continue;
         double actual=PositionGetDouble(POSITION_TP);
         if(actual>0 && MathAbs(actual-adjusted)<planners[pane].tick/2) d.tp=actual;
         break;
        }
     }
   d.profit=HistoryDealGetDouble(ticket,DEAL_PROFIT);
   d.commission=HistoryDealGetDouble(ticket,DEAL_COMMISSION);
   d.swap=HistoryDealGetDouble(ticket,DEAL_SWAP);
   d.fee=HistoryDealGetDouble(ticket,DEAL_FEE);
   d.reason=EnumToString((ENUM_DEAL_REASON)HistoryDealGetInteger(ticket,DEAL_REASON));
   StringReplace(d.reason,"DEAL_REASON_","");
   TJ_Process(d);
  }

void TJ_Deal(ulong ticket)
  {
   if(tjEnabled && ticket>0 && HistoryDealSelect(ticket)) TJ_ReadDeal(ticket);
  }

void TJ_Deinit()
  {
   if(!tjEnabled) return;
   // Some testers liquidate on the final quote without delivering the last
   // transaction callback. Only actual closing deals may finish a row.
   for(int i=ArraySize(tjTrades)-1;i>=0;i--)
     {
      if(!HistorySelectByPosition(tjTrades[i].first.position)) continue;
      ulong last=tjTrades[i].lastDeal;
      bool after=false;
      int n=HistoryDealsTotal();
      for(int j=0;j<n;j++)
        {
         ulong ticket=HistoryDealGetTicket(j);
         if(ticket==last) after=true;
         else if(after && ticket>0) TJ_ReadDeal(ticket);
        }
     }
   TJ_Flush();
   if(tjPending!="") Print("TN7: unsaved rows for ",tjPath);
   tjEnabled=false;
  }
