// Daily lock: after N trades opened, or N losing trades, in one broker-server day, B / S stops opening new positions.
// The count is rebuilt from the account's deal history on every check, so restarting MT5, reloading
// the EA or switching charts cannot reset it. Every symbol and every magic counts (phone trades too).
input group "Daily Lock 每日風控鎖"
input bool InpDailyLock=true;      // 當天虧損筆數到上限後，B/S 不再開新倉（以券商伺服器日期換日）
input int  InpDailyLockLosses=0;   // 當天虧幾筆就停（預設 0 = 不看虧損，只看開倉筆數；淨損益含手續費 < 0 即算一筆）
input int  InpDailyLockTrades=1;   // 當天開幾筆就停（預設 1 = 每天只做第一筆；0 = 不限筆數，只看虧損）

int  g_dailyLockLosses=0;          // last count, -1 = history unavailable
int  g_dailyLockTrades=0;          // positions opened today, -1 = history unavailable
long g_dailyLockDay=0;             // server day the count belongs to

// Pure part (tested): one row per deal in the selected history window.
// entry uses the DEAL_ENTRY_* values: 0 in, 1 out, 2 in/out, 3 out by.
// A position counts once, when it is fully closed, its last exit is on or after dayStart
// and the net of all its deals (profit + swap + commission + fee) is below zero.
int DailyLockCount(const long &position[],const int &entry[],const double &volume[],const double &net[],
                   const long &time[],int n,long dayStart)
  {
   int losses=0;
   for(int i=0;i<n;i++)
     {
      if(position[i]<=0) continue;
      bool seen=false;
      for(int j=0;j<i;j++) if(position[j]==position[i]) { seen=true; break; }
      if(seen) continue;
      double opened=0,closed=0,sum=0;
      long lastExit=0;
      for(int j=i;j<n;j++)
        {
         if(position[j]!=position[i]) continue;
         sum+=net[j];
         if(entry[j]==0) opened+=volume[j];
         else if(entry[j]==1 || entry[j]==3) closed+=volume[j];
         if(entry[j]!=0 && time[j]>lastExit) lastExit=time[j];
        }
      if(opened>0 && closed>=opened-1e-8 && lastExit>=dayStart && sum<0) losses++;
     }
   return losses;
  }

// Positions opened on or after dayStart: one per position id with an in (0) or in/out (2) deal that day.
int DailyLockEntries(const long &position[],const int &entry[],const long &time[],int n,long dayStart)
  {
   int opened=0;
   for(int i=0;i<n;i++)
     {
      if(position[i]<=0 || (entry[i]!=0 && entry[i]!=2) || time[i]<dayStart) continue;
      bool seen=false;
      for(int j=0;j<i;j++)
         if(position[j]==position[i] && (entry[j]==0 || entry[j]==2) && time[j]>=dayStart) { seen=true; break; }
      if(!seen) opened++;
     }
   return opened;
  }

long DailyLockDayStart(datetime now)
  {
   MqlDateTime t;
   TimeToStruct(now,t);
   t.hour=0; t.min=0; t.sec=0;
   return (long)StructToTime(t);
  }

// Losing positions closed today and positions opened today on this account; both -1 when the history cannot be read.
int DailyLockLossesToday(int &openedToday)
  {
   datetime now=TimeTradeServer();
   long dayStart=DailyLockDayStart(now);
   g_dailyLockDay=dayStart;
   openedToday=-1;
   // 30 days back so an entry deal from an earlier day is still found for a position closed today.
   if(!HistorySelect((datetime)(dayStart-30*86400),now+86400)) return -1;
   int total=HistoryDealsTotal(),n=0;
   long position[],time[];
   int entry[];
   double volume[],net[];
   ArrayResize(position,total); ArrayResize(time,total); ArrayResize(entry,total);
   ArrayResize(volume,total); ArrayResize(net,total);
   for(int i=0;i<total;i++)
     {
      ulong deal=HistoryDealGetTicket(i);
      if(deal==0) continue;
      long type=HistoryDealGetInteger(deal,DEAL_TYPE);
      if(type!=DEAL_TYPE_BUY && type!=DEAL_TYPE_SELL) continue; // balance, credit, bonus rows
      position[n]=HistoryDealGetInteger(deal,DEAL_POSITION_ID);
      entry[n]=(int)HistoryDealGetInteger(deal,DEAL_ENTRY);
      volume[n]=HistoryDealGetDouble(deal,DEAL_VOLUME);
      net[n]=HistoryDealGetDouble(deal,DEAL_PROFIT)+HistoryDealGetDouble(deal,DEAL_SWAP)+
             HistoryDealGetDouble(deal,DEAL_COMMISSION)+HistoryDealGetDouble(deal,DEAL_FEE);
      time[n]=(long)HistoryDealGetInteger(deal,DEAL_TIME);
      n++;
     }
   openedToday=DailyLockEntries(position,entry,time,n,dayStart);
   return DailyLockCount(position,entry,volume,net,time,n,dayStart);
  }

// true when today's trades or losses have reached a limit, or the history could not be read (fails closed).
bool DailyLockLocked()
  {
   if(g_dailyLockLosses<0 || g_dailyLockTrades<0) return true;
   if(InpDailyLockLosses>0 && g_dailyLockLosses>=InpDailyLockLosses) return true;
   return InpDailyLockTrades>0 && g_dailyLockTrades>=InpDailyLockTrades;
  }

bool DailyLockActive()
  { return InpDailyLock && !InpBacktestMode && (InpDailyLockLosses>0 || InpDailyLockTrades>0); }

void DailyLockShow()
  {
   string name=PFX+"dailylock";
   if(!DailyLockActive()) { ObjectDelete(0,name); return; }
   bool locked=DailyLockLocked();
   string text=g_dailyLockLosses<0 || g_dailyLockTrades<0 ? "🔒 每日風控鎖：讀不到今日成交紀錄，暫停開新倉" :
               (locked ? StringFormat("🔒 每日風控鎖：今天已開 %d 筆、虧 %d 筆，停止開新倉到伺服器換日",g_dailyLockTrades,g_dailyLockLosses) :
                         StringFormat("每日風控鎖：今天開倉 %d / %s 筆，虧損 %d / %s 筆",
                                      g_dailyLockTrades,InpDailyLockTrades>0 ? IntegerToString(InpDailyLockTrades) : "不限",
                                      g_dailyLockLosses,InpDailyLockLosses>0 ? IntegerToString(InpDailyLockLosses) : "不限"));
   CardText(name,text,12,208,locked ? 12 : 9,locked ? C'255,90,90' : clrSilver);
  }

void DailyLockRefresh()
  {
   if(!DailyLockActive()) { DailyLockShow(); return; }
   g_dailyLockLosses=DailyLockLossesToday(g_dailyLockTrades);
   DailyLockShow();
  }

// Cheap per-tick check: recount only when the server day changes.
void DailyLockTick()
  {
   if(DailyLockActive() && DailyLockDayStart(TimeTradeServer())!=g_dailyLockDay) DailyLockRefresh();
  }

// true = the order may be sent. Always recounts from history right before the order (fails closed).
bool DailyLockAllow(bool buy)
  {
   if(!DailyLockActive()) return true;
   DailyLockRefresh();
   if(!DailyLockLocked()) return true;
   string side=buy ? "買單" : "賣單";
   string msg=g_dailyLockLosses<0 || g_dailyLockTrades<0 ?
              StringFormat("已擋下 %s：讀不到今日成交紀錄，每日風控鎖無法確認",side) :
              InpDailyLockTrades>0 && g_dailyLockTrades>=InpDailyLockTrades ?
              StringFormat("已擋下 %s：今天已開 %d 筆（上限 %d），每日風控鎖到伺服器換日才解除",side,g_dailyLockTrades,InpDailyLockTrades) :
              StringFormat("已擋下 %s：今天已虧 %d 筆（上限 %d），每日風控鎖到伺服器換日才解除",side,g_dailyLockLosses,InpDailyLockLosses);
   GuardMessage("⛔ "+msg,C'255,90,90');
   Print("[Mamba] ORDER BLOCKED: ",msg);
   if(!MQLInfoInteger(MQL_TESTER)) Alert("MambaFx: "+msg);
   return false;
  }
