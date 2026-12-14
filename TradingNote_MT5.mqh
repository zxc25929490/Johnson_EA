//+------------------------------------------------------------------+
//| TradingNote MT5 Journal v6 (DAY, LOCAL, zones and execution).    |
//| Tracks every open position (MFE/MAE, R milestones, SL/TP changes, |
//| spread, context) and appends one TSV row per closed position.    |
//| v6 appends 33 fields to the original 95; source = MT5.           |
//+------------------------------------------------------------------+
input group "TradingNote Journal 交易日誌"
input bool            TN_Enable              = true;                                   // 啟用 TradingNote 交易紀錄
input string          TN_JournalFileName     = "TradingNote_MT5_Journal_v6.tsv";       // 日誌檔名 (MQL5\Files)
input string          TN_StateFileName       = "TradingNote_MT5_OpenState_v6.tsv";     // 預設持倉狀態按商品分檔
input string          TN_ExportedFileName    = "TradingNote_MT5_ExportedTickets_v6.txt"; // 已匯出單號檔名
input int             TN_TimerSeconds        = 1;                                      // 掃描間隔 (秒)
input long            TN_MagicFilter         = -1;                                     // 只記錄此 Magic (-1 = 全部手動及 EA 單)
input ENUM_TIMEFRAMES TN_AnalysisTimeframe   = PERIOD_H1;                              // 盤勢分析週期
input int             TN_FastEmaPeriod       = 20;
input int             TN_SlowEmaPeriod       = 50;
input int             TN_AdxPeriod           = 14;
input double          TN_TrendAdxThreshold   = 20.0;
input int             TN_AtrPeriod           = 14;
input int             TN_AtrBaselineBars     = 40;

struct TNTracker
  {
   long              ticket;
   long              positionId;
   string            symbol;
   int               type;          // 0 = buy, 1 = sell
   double            lots;
   datetime          openTime;
   double            openPrice;
   double            initialStop;
   double            takeProfit;
   double            initialRiskPrice;
   double            initialRiskMoney;
   double            bestExitPrice;
   double            worstExitPrice;
   datetime          trackingStartedAt;
   datetime          lastObservedAt;
   datetime          mfeTime;
   datetime          maeTime;
   int               trackingDelaySeconds;
   int               monitoringGapSeconds;
   int               monitoredSeconds;
   int               favorableSeconds;
   int               adverseSeconds;
   int               sampleCount;
   int               first05RSeconds;
   int               first10RSeconds;
   int               first15RSeconds;
   int               first20RSeconds;
   int               first25RSeconds;
   int               first30RSeconds;
   int               firstMinus05RSeconds;
   int               firstMinus10RSeconds;
   double            lastStop;
   double            lastTakeProfit;
   int               stopChangeCount;
   int               takeProfitChangeCount;
   datetime          firstStopChangeTime;
   datetime          breakEvenTime;
   double            plannedRR;
   double            maxLockedR;
   double            maxRiskR;
   double            maxGivebackR;
   int               slTightenCount;
   int               slWidenCount;
   double            entryAtrPoints;
   double            entryAdx;
   double            entryEmaGapPoints;
   double            entryPreviousDayPositionPct;
   double            balanceAtEntry;
   double            equityAtEntry;
   double            freeMarginAtEntry;
   double            riskPctEquity;
   int               openTradesAtEntry;
   int               sameSymbolTradesAtEntry;
   double            entrySpreadPoints;
   double            maxSpreadPoints;
   string            regime;
   string            volatility;
   string            htfAlignment;
   string            session;
   double            brokerUtcOffset;
   string            orderComment;
   string            captureQuality;
   string            obtrProfile;
   string            obtrDayET;
   string            obtrState;
   double            obtrPercentile;
   string            obtrRisk;
   string            obtrSource;
   string            obtrPhase;
   string            obtrValidation;
   datetime          obtrCapturedAt;
   string            obtrCaptureQuality;
   string            v6Context;
   string            v6Execution;
   int               ctxTries;      // >0 = entry context not complete yet, retries left (not saved)
  };

TNTracker tnTrackers[];
long      tnExported[];
uint      tnLastScanAt = 0;
uint      tnLastStateSaveAt = 0;

// indicator handles, cached per symbol (MT5 indicators are handle based)
string tnHSym[];
int    tnHFast[], tnHSlow[], tnHAdx[], tnHAtr[];

// Existing chart inputs can retain the old default filenames across recompiles.
string TN_JournalPath()
  { return TN_JournalFileName=="TradingNote_MT5_Journal_v4.tsv" || TN_JournalFileName=="TradingNote_MT5_Journal_v5.tsv" ? "TradingNote_MT5_Journal_v6.tsv" : TN_JournalFileName; }
bool TN_DefaultStatePath()
  { return TN_StateFileName=="TradingNote_MT5_OpenState_v4.tsv" || TN_StateFileName=="TradingNote_MT5_OpenState_v5.tsv" || TN_StateFileName=="TradingNote_MT5_OpenState_v6.tsv"; }
string TN_StatePath()
  {
   if(!TN_DefaultStatePath()) return TN_StateFileName;
   string symbol=_Symbol;
   StringReplace(symbol,"/","_"); StringReplace(symbol,"\\","_"); StringReplace(symbol,":","_");
   return "TradingNote_MT5_OpenState_v6_"+symbol+".tsv";
  }
string TN_ExportedPath()
  { return TN_ExportedFileName=="TradingNote_MT5_ExportedTickets_v4.txt" || TN_ExportedFileName=="TradingNote_MT5_ExportedTickets_v5.txt" ? "TradingNote_MT5_ExportedTickets_v6.txt" : TN_ExportedFileName; }
// ---------- helpers ----------
string TN_Clean(string value)
  {
   StringReplace(value, "\t", " ");
   StringReplace(value, "\r", " ");
   StringReplace(value, "\n", " ");
   return value;
  }

string TN_Date(datetime value)
  {
   string text = TimeToString(value, TIME_DATE);
   StringReplace(text, ".", "-");
   return text;
  }

string TN_Time(datetime value) { return TimeToString(value, TIME_SECONDS); }

string TN_DateTime(datetime value)
  {
   if(value <= 0)
      return "";
   return TN_Date(value) + " " + TN_Time(value);
  }

string TN_AppendQuality(string current, string token)
  {
   if(token == "")
      return current;
   if(current == "")
      return token;
   if(StringFind("+" + current + "+", "+" + token + "+") >= 0)
      return current;
   return current + "+" + token;
  }

string TN_Num(double value, int digits)
  {
   if(value == EMPTY_VALUE || !MathIsValidNumber(value))
      return "";
   return DoubleToString(value, digits);
  }

int TN_Digits(string symbol) { return (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS); }

double TN_Point(string symbol)
  {
   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   return point > 0 ? point : 0.00001;
  }

bool TN_IsCashIndexR(string symbol)
  {
   string u = symbol;
   StringToUpper(u);
   return u == "NAS100.R" || u == "US100.R" || u == "DJ30.R" || u == "US30.R";
  }

double TN_MoneyForDistance(string symbol, double lots, double priceDistance)
  {
   // These broker index symbols expose tick value at a scale that does not
   // match realized account P/L. Use displayed index points and lots directly.
   if(TN_IsCashIndexR(symbol))
      return MathAbs(priceDistance) * lots;
   double tickSize = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);   // price units in MT5
   double tickValue = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tickSize <= 0)
      tickSize = TN_Point(symbol);
   if(tickSize <= 0 || tickValue <= 0 || lots <= 0)
      return 0;
   return MathAbs(priceDistance) / tickSize * tickValue * lots;
  }

double TN_SpreadPoints(string symbol)
  {
   double bid = SymbolInfoDouble(symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(symbol, SYMBOL_ASK);
   double point = TN_Point(symbol);
   if(bid <= 0 || ask <= 0 || point <= 0)
      return 0;
   return MathMax(0, (ask - bid) / point);
  }

double TN_ExitQuote(string symbol, int type)
  {
   return type == 0 ? SymbolInfoDouble(symbol, SYMBOL_BID) : SymbolInfoDouble(symbol, SYMBOL_ASK);
  }

double TN_MfeR(TNTracker &t)
  {
   if(t.initialRiskPrice <= 0)
      return EMPTY_VALUE;
   double distance = t.type == 0 ? MathMax(0, t.bestExitPrice - t.openPrice) : MathMax(0, t.openPrice - t.bestExitPrice);
   return distance / t.initialRiskPrice;
  }

double TN_MaeR(TNTracker &t)
  {
   if(t.initialRiskPrice <= 0)
      return EMPTY_VALUE;
   double distance = t.type == 0 ? MathMax(0, t.openPrice - t.worstExitPrice) : MathMax(0, t.worstExitPrice - t.openPrice);
   return -distance / t.initialRiskPrice;
  }

double TN_StopLevelR(TNTracker &t, double stopPrice)
  {
   if(t.initialRiskPrice <= 0 || stopPrice <= 0)
      return EMPTY_VALUE;
   return t.type == 0 ? (stopPrice - t.openPrice) / t.initialRiskPrice : (t.openPrice - stopPrice) / t.initialRiskPrice;
  }

int TN_CountPositions(string symbolFilter)
  {
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      if(PositionGetTicket(i) == 0)
         continue;
      if(symbolFilter != "" && PositionGetString(POSITION_SYMBOL) != symbolFilter)
         continue;
      count++;
     }
   return count;
  }

void TN_Milestone(int &field, double currentR, double targetR, datetime observedAt, datetime openTime)
  {
   if(field > 0 || currentR == EMPTY_VALUE || currentR < targetR)
      return;
   field = (int)MathMax(1, observedAt - openTime);
  }

// ---------- indicators (cached handles) ----------
int TN_HandleIdx(string symbol)
  {
   for(int i = 0; i < ArraySize(tnHSym); i++)
      if(tnHSym[i] == symbol)
         return i;
   int n = ArraySize(tnHSym);
   ArrayResize(tnHSym, n + 1);
   ArrayResize(tnHFast, n + 1);
   ArrayResize(tnHSlow, n + 1);
   ArrayResize(tnHAdx, n + 1);
   ArrayResize(tnHAtr, n + 1);
   tnHSym[n] = symbol;
   tnHFast[n] = iMA(symbol, TN_AnalysisTimeframe, TN_FastEmaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   tnHSlow[n] = iMA(symbol, TN_AnalysisTimeframe, TN_SlowEmaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   tnHAdx[n] = iADX(symbol, TN_AnalysisTimeframe, TN_AdxPeriod);
   tnHAtr[n] = iATR(symbol, TN_AnalysisTimeframe, TN_AtrPeriod);
   return n;
  }

// one value of an indicator buffer at a series shift. Never waits: if the indicator is not ready yet
// it returns EMPTY_VALUE and the context is filled in on a later scan (TN_FillContext), so trading is never delayed.
double TN_Buf(int handle, int buffer, int shift)
  {
   if(handle == INVALID_HANDLE)
      return EMPTY_VALUE;
   double v[];
   if(CopyBuffer(handle, buffer, shift, 1, v) == 1)
      return v[0];
   return EMPTY_VALUE;
  }

int TN_Shift(string symbol, datetime openTime)
  {
   int shift = iBarShift(symbol, TN_AnalysisTimeframe, openTime, false);
   if(shift < 1)
      shift = 1;
   return shift;
  }

string TN_Regime(string symbol, datetime openTime)
  {
   int h = TN_HandleIdx(symbol), shift = TN_Shift(symbol, openTime);
   double fast = TN_Buf(tnHFast[h], 0, shift), slow = TN_Buf(tnHSlow[h], 0, shift), adx = TN_Buf(tnHAdx[h], 0, shift);
   if(fast == EMPTY_VALUE || slow == EMPTY_VALUE || adx == EMPTY_VALUE)
      return "unknown";
   if(adx < TN_TrendAdxThreshold)
      return "range";
   if(fast > slow)
      return "trend_up";
   if(fast < slow)
      return "trend_down";
   return "range";
  }

string TN_Volatility(string symbol, datetime openTime)
  {
   int h = TN_HandleIdx(symbol), shift = TN_Shift(symbol, openTime);
   double currentAtr = TN_Buf(tnHAtr[h], 0, shift);
   int bars = MathMax(10, TN_AtrBaselineBars);
   double v[];
   int got = CopyBuffer(tnHAtr[h], 0, shift, bars, v);
   double total = 0;
   int count = 0;
   for(int i = 0; i < got; i++)
      if(v[i] > 0 && v[i] != EMPTY_VALUE)
        {
         total += v[i];
         count++;
        }
   if(currentAtr == EMPTY_VALUE || currentAtr <= 0 || count == 0)
      return "unknown";
   double ratio = currentAtr / (total / count);
   if(ratio >= 1.25)
      return "high_volatility";
   if(ratio <= 0.75)
      return "low_volatility";
   return "normal_volatility";
  }

string TN_HtfAlignment(string symbol, int type, datetime openTime)
  {
   int h = TN_HandleIdx(symbol), shift = TN_Shift(symbol, openTime);
   double fast = TN_Buf(tnHFast[h], 0, shift), slow = TN_Buf(tnHSlow[h], 0, shift);
   if(fast == EMPTY_VALUE || slow == EMPTY_VALUE)
      return "unknown";
   bool aligned = (type == 0 && fast >= slow) || (type == 1 && fast <= slow);
   return aligned ? "aligned" : "counter_trend";
  }

string TN_Session(datetime value)
  {
   MqlDateTime d;
   TimeToStruct(value, d);
   int hour = d.hour;
   if(hour >= 0 && hour < 8)
      return "Asia";
   if(hour >= 8 && hour < 13)
      return "London";
   if(hour >= 13 && hour < 21)
      return "New_York";
   return "Off_Hours";
  }

double TN_BrokerUtcOffset() { return NormalizeDouble((double)(TimeCurrent() - TimeGMT()) / 3600.0, 1); }

// ---------- trackers / checkpoints ----------
int TN_Find(long ticket)
  {
   for(int i = 0; i < ArraySize(tnTrackers); i++)
      if(tnTrackers[i].ticket == ticket)
         return i;
   return -1;
  }

bool TN_WasExported(long ticket)
  {
   for(int i = 0; i < ArraySize(tnExported); i++)
      if(tnExported[i] == ticket)
         return true;
   return false;
  }

void TN_AddExported(long ticket)
  {
   if(TN_WasExported(ticket))
      return;
   int count = ArraySize(tnExported);
   ArrayResize(tnExported, count + 1);
   tnExported[count] = ticket;
   int handle = FileOpen(TN_ExportedPath(), FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(handle == INVALID_HANDLE)
     {
      Print("TradingNote: cannot write exported-ticket checkpoint. Error ", GetLastError());
      return;
     }
   FileSeek(handle, 0, SEEK_END);
   FileWriteString(handle, IntegerToString(ticket) + "\r\n");
   FileClose(handle);
  }

void TN_LoadExportedFile(string filename)
  {
   int handle = FileOpen(filename, FILE_READ | FILE_TXT | FILE_ANSI | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(handle == INVALID_HANDLE)
      return;
   while(!FileIsEnding(handle))
     {
      long ticket = StringToInteger(FileReadString(handle));
      if(ticket <= 0 || TN_WasExported(ticket))
         continue;
      int count = ArraySize(tnExported);
      ArrayResize(tnExported, count + 1);
      tnExported[count] = ticket;
     }
   FileClose(handle);
  }

void TN_LoadExported()
  {
   ArrayResize(tnExported,0);
   if(TN_ExportedPath()=="TradingNote_MT5_ExportedTickets_v6.txt")
     {
      TN_LoadExportedFile("TradingNote_MT5_ExportedTickets_v4.txt");
      TN_LoadExportedFile("TradingNote_MT5_ExportedTickets_v5.txt");
     }
   TN_LoadExportedFile(TN_ExportedPath());
  }

bool TN_PassesFilter()
  {
   // The matching chart owns this symbol's LOCAL/zones snapshot and tracker.
   if(PositionGetString(POSITION_SYMBOL)!=_Symbol) return false;
   long type = PositionGetInteger(POSITION_TYPE);
   if(type != POSITION_TYPE_BUY && type != POSITION_TYPE_SELL)
      return false;
   if(TN_MagicFilter >= 0 && PositionGetInteger(POSITION_MAGIC) != TN_MagicFilter)
      return false;
   return true;
  }

// entry context (ATR, ADX, EMA gap, previous-day position, regime, volatility, HTF). Non-blocking:
// whatever is not available yet stays empty / "unknown" and is retried on later scans (about 60 s).
void TN_FillContext(TNTracker &t)
  {
   if(t.ctxTries <= 0)
      return;
   t.ctxTries--;
   int h = TN_HandleIdx(t.symbol), shift = TN_Shift(t.symbol, t.openTime);
   double atr = TN_Buf(tnHAtr[h], 0, shift);
   t.entryAtrPoints = atr == EMPTY_VALUE ? EMPTY_VALUE : atr / TN_Point(t.symbol);
   t.entryAdx = TN_Buf(tnHAdx[h], 0, shift);
   double fast = TN_Buf(tnHFast[h], 0, shift), slow = TN_Buf(tnHSlow[h], 0, shift);
   t.entryEmaGapPoints = (fast == EMPTY_VALUE || slow == EMPTY_VALUE) ? EMPTY_VALUE : (fast - slow) / TN_Point(t.symbol);
   int dayShift = iBarShift(t.symbol, PERIOD_D1, t.openTime, false);
   int prevDay = dayShift >= 0 ? dayShift + 1 : 1;
   double pdh = iHigh(t.symbol, PERIOD_D1, prevDay), pdl = iLow(t.symbol, PERIOD_D1, prevDay);
   t.entryPreviousDayPositionPct = pdh > pdl ? (t.openPrice - pdl) / (pdh - pdl) * 100.0 : EMPTY_VALUE;

   t.regime = TN_Regime(t.symbol, t.openTime);
   t.volatility = TN_Volatility(t.symbol, t.openTime);
   t.htfAlignment = TN_HtfAlignment(t.symbol, t.type, t.openTime);
   bool done = t.entryAtrPoints != EMPTY_VALUE && t.entryAdx != EMPTY_VALUE && t.entryEmaGapPoints != EMPTY_VALUE
               && t.regime != "unknown" && t.volatility != "unknown" && t.htfAlignment != "unknown";
   if(done)
      t.ctxTries = 0;
  }

// Rebuild the causal day context at entry time, preserving the dashboard's current day.
// Other symbols are explicitly unavailable: never attach this chart's OBTR to another symbol.
void TN_CaptureOBTR(TNTracker &t,bool migrated=false)
  {
   t.obtrProfile=""; t.obtrDayET=""; t.obtrState="UNAVAILABLE";
   t.obtrPercentile=EMPTY_VALUE; t.obtrRisk="N/A"; t.obtrSource="unavailable_symbol";
   t.obtrPhase=""; t.obtrValidation="";
   t.obtrCapturedAt=TimeCurrent();
   t.obtrCaptureQuality=migrated ? "reconstructed_v4" : (t.trackingDelaySeconds>MathMax(5,TN_TimerSeconds*2) ? "reconstructed_late_attach" : "entry_snapshot");
   if(t.symbol!=_Symbol) return;
   datetime entryET=SrvToET(t.openTime);
   t.obtrDayET=TimeToString(entryET,TIME_DATE);
   t.obtrProfile=DayIsNas() ? "NAS100" : "US30";
   t.obtrPhase=entryET>=D'2026.10.08 00:00' ? "FORWARD" : "SEEN_DATA";
   t.obtrValidation=DayIsNas() ? "SHADOW_UNVALIDATED" : "NOT_VALIDATED_FORWARD_FILTER";
   int savedKey=g_dayDoneKey;
   string savedState=g_dayState;
   double savedPct=g_dayPct;
   bool savedTable=g_dayFromTbl;
   int savedConfirmDay=g_lowConfirmDay,savedConfirmSide=g_lowConfirmSide;
   ulong savedConfirmAt=g_lowConfirmAt;
   g_dayDoneKey=0;
   DayUpdate(t.openTime);
   t.obtrState=g_dayState;
   t.obtrPercentile=g_dayPct;
   t.obtrRisk=g_dayState=="LOW" ? "HIGH_STOP_RISK" : ((g_dayState=="HIGH" || g_dayState=="MID") ? "NORMAL" : "N/A");
   bool valid=g_dayPct!=EMPTY_VALUE;
   t.obtrSource=!valid ? (g_dayState=="PENDING" ? "pending_at_entry" : "unavailable_history") :
                (g_dayFromTbl ? "research_table" : (t.obtrPhase=="FORWARD" && ArraySize(g_sLB)==60 && ArraySize(g_sLO)==60 ? "research_seed_broker_m1" : "broker_m1"));
   g_dayDoneKey=savedKey; g_dayState=savedState; g_dayPct=savedPct; g_dayFromTbl=savedTable;
   g_lowConfirmDay=savedConfirmDay; g_lowConfirmSide=savedConfirmSide; g_lowConfirmAt=savedConfirmAt;
  }

#define TN_V6_CONTEXT_FIELDS 16
#define TN_V6_EXEC_FIELDS 17
string TN_V6Header()
  {
   return "entry_context_source\tcontext_captured_server_s\tlocal_state\tlocal_percentile\tlocal_residual\tlocal_slot_days\tlocal_history_days\tlocal_sample_server_s\tlocal_bar12\tlocal_overnight_vol\tsr_box_mode\tsr_snapshot_server_s\tsr_boxes\tentry_tick_pts_s\tentry_tick_direction\tentry_tick_quote_msc"
          "\tsl_entry_mode\tplan_entry_price\tplan_sl_price\tplan_tp_price\tplan_sl_pips\tentry_quote_bid\tentry_quote_ask\tentry_reference_price\tsubmitted_sl_price\tsubmitted_tp_price\trequested_lots\tentry_order_id\tentry_fill_price\tentry_fill_msc\tentry_slippage_pips_adverse_positive\tpost_fill_sl\tpost_fill_sl_status";
  }
string TN_V6Join(string &values[])
  {
   string text=values[0];
   for(int i=1;i<ArraySize(values);i++) text+="\t"+values[i];
   return text;
  }
string TN_V6Blank(int columns,string first)
  {
   for(int i=1;i<columns;i++) first+="\t";
   return first;
  }
string TN_V6Positive(double x,int digits=8)
  { return x>0 ? TN_Num(x,digits) : ""; }

string TN_ContextV6(string source,datetime entryTime,bool observed)
  {
   if(!observed) return TN_V6Blank(TN_V6_CONTEXT_FIELDS,source);
   bool local=g_lcT>0 && g_lcT<=entryTime && entryTime-g_lcT<=120;
   bool boxes=g_entryBoxAt>0 && g_entryBoxAt<=entryTime && DayKey(g_entryBoxAt)==DayKey(entryTime);
   bool speed=g_lastSpeed!=EMPTY_VALUE && g_lastMsc>0 && g_lastMsc<((long)entryTime+1)*1000 && (long)entryTime*1000-g_lastMsc<5000;
   MqlDateTime et;
   TimeToStruct(SrvToET(entryTime),et);
   bool dayData=g_lcDV && g_lcRowDay==et.year*10000+et.mon*100+et.day;
   string values[]={source,IntegerToString(TimeCurrent()),local ? LocalGroup(g_lcPct) : "N/A",
                    local ? TN_Num(g_lcPct,4) : "",local ? TN_Num(g_lcRes,8) : "",
                    local ? IntegerToString(g_lcN) : "",local ? IntegerToString(g_lcRows) : "",
                    local ? IntegerToString(g_lcT) : "",dayData ? TN_Num(g_lcB12,8) : "",dayData ? TN_Num(g_lcOvn,8) : "",
                    boxes ? g_entryBoxMode : "",boxes ? IntegerToString(g_entryBoxAt) : "",boxes ? g_entryBoxes : "",
                    speed ? TN_Num(g_lastSpeed,8) : "",speed ? IntegerToString(g_lastDir) : "",speed ? IntegerToString(g_lastMsc) : ""};
   return TN_V6Join(values);
  }

string TN_ExecutionV6(ManualExecution &e)
  {
   double slip=e.fillPrice>0 && e.reference>0 && e.pipSize>0 ? (e.fillPrice-e.reference)*(e.buy ? 1.0 : -1.0)/e.pipSize : EMPTY_VALUE;
   string values[]={e.mode,TN_V6Positive(e.planEntry),TN_V6Positive(e.planSL),TN_V6Positive(e.planTP),
                    e.pipSize>0 ? TN_V6Positive(e.distance/e.pipSize,4) : "",TN_V6Positive(e.bid),TN_V6Positive(e.ask),
                    TN_V6Positive(e.reference),TN_V6Positive(e.requestedSL),TN_V6Positive(e.requestedTP),TN_V6Positive(e.lots),
                    (string)e.order,TN_V6Positive(e.fillPrice),e.fillMsc>0 ? IntegerToString(e.fillMsc) : "",
                    TN_Num(slip,4),TN_V6Positive(e.finalSL),e.status};
   return TN_V6Join(values);
  }
// the currently selected position starts being tracked
void TN_AddSelected()
  {
   long ticket = (long)PositionGetInteger(POSITION_TICKET);
   if(!TN_PassesFilter() || TN_Find(ticket) >= 0 || TN_WasExported(ticket))
      return;

   TNTracker t;
   t.ticket = ticket;
   t.positionId = PositionGetInteger(POSITION_IDENTIFIER);
   t.symbol = PositionGetString(POSITION_SYMBOL);
   t.type = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 0 : 1;
   t.lots = PositionGetDouble(POSITION_VOLUME);
   t.openTime = (datetime)PositionGetInteger(POSITION_TIME);
   t.openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
   t.initialStop = PositionGetDouble(POSITION_SL);
   t.takeProfit = PositionGetDouble(POSITION_TP);
   t.orderComment = TN_Clean(PositionGetString(POSITION_COMMENT));
   t.initialRiskPrice = t.initialStop > 0 ? MathAbs(t.openPrice - t.initialStop) : 0;
   t.initialRiskMoney = TN_MoneyForDistance(t.symbol, t.lots, t.initialRiskPrice);
   double quote = TN_ExitQuote(t.symbol, t.type);
   if(quote <= 0)
      quote = t.openPrice;
   t.bestExitPrice = quote;
   t.worstExitPrice = quote;
   t.trackingStartedAt = TimeCurrent();
   t.lastObservedAt = t.trackingStartedAt;
   t.mfeTime = t.trackingStartedAt;
   t.maeTime = t.trackingStartedAt;
   t.trackingDelaySeconds = (int)MathMax(0, t.trackingStartedAt - t.openTime);
   t.monitoringGapSeconds = 0;
   t.monitoredSeconds = 0;
   t.favorableSeconds = 0;
   t.adverseSeconds = 0;
   t.sampleCount = 0;
   t.first05RSeconds = 0;
   t.first10RSeconds = 0;
   t.first15RSeconds = 0;
   t.first20RSeconds = 0;
   t.first25RSeconds = 0;
   t.first30RSeconds = 0;
   t.firstMinus05RSeconds = 0;
   t.firstMinus10RSeconds = 0;
   t.lastStop = t.initialStop;
   t.lastTakeProfit = t.takeProfit;
   t.stopChangeCount = 0;
   t.takeProfitChangeCount = 0;
   t.firstStopChangeTime = 0;
   t.breakEvenTime = 0;
   t.plannedRR = t.initialRiskPrice > 0 && t.takeProfit > 0 ? MathAbs(t.takeProfit - t.openPrice) / t.initialRiskPrice : EMPTY_VALUE;
   double initialStopR = TN_StopLevelR(t, t.initialStop);
   t.maxLockedR = initialStopR == EMPTY_VALUE ? 0 : initialStopR;
   t.maxRiskR = initialStopR == EMPTY_VALUE ? 0 : MathMax(0, -initialStopR);
   t.maxGivebackR = 0;
   t.slTightenCount = 0;
   t.slWidenCount = 0;

   t.ctxTries = 60;
   TN_FillContext(t);

   t.balanceAtEntry = AccountInfoDouble(ACCOUNT_BALANCE);
   t.equityAtEntry = AccountInfoDouble(ACCOUNT_EQUITY);
   t.freeMarginAtEntry = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   t.riskPctEquity = t.equityAtEntry > 0 && t.initialRiskMoney > 0 ? t.initialRiskMoney / t.equityAtEntry * 100.0 : EMPTY_VALUE;
   t.entrySpreadPoints = TN_SpreadPoints(t.symbol);
   t.maxSpreadPoints = t.entrySpreadPoints;
   t.session = TN_Session(t.openTime);
   t.brokerUtcOffset = TN_BrokerUtcOffset();
   t.captureQuality = t.trackingDelaySeconds <= MathMax(5, TN_TimerSeconds * 2) ? "complete" : "attached_mid_trade";
   t.openTradesAtEntry = TN_CountPositions("");
   t.sameSymbolTradesAtEntry = TN_CountPositions(t.symbol);
   TN_CaptureOBTR(t);
   int execution=ManualExecForPosition((ulong)t.positionId);
   t.v6Context=TN_ContextV6(t.trackingDelaySeconds<=2 ? "observed_near_entry" : "late_unavailable",t.openTime,t.trackingDelaySeconds<=2);
   t.v6Execution=TN_V6Blank(TN_V6_EXEC_FIELDS,"unavailable_no_ea_quote");
   if(execution>=0)
     {
      if(g_manualExec[execution].context!="") t.v6Context=g_manualExec[execution].context;
      t.v6Execution=TN_ExecutionV6(g_manualExec[execution]);
     }

   int count = ArraySize(tnTrackers);
   ArrayResize(tnTrackers, count + 1);
   tnTrackers[count] = t;
   Print("TradingNote: tracking ticket ", t.ticket, " ", t.symbol);
  }

void TN_SyncExecution(ulong ticket,ManualExecution &e)
  {
   if(!PositionSelectByTicket(ticket) || !TN_PassesFilter()) return;
   int i=TN_Find((long)ticket);
   if(i<0) { TN_AddSelected(); i=TN_Find((long)ticket); }
   if(i<0 || !PositionSelectByTicket(ticket)) return;
   if(e.context!="") tnTrackers[i].v6Context=e.context;
   tnTrackers[i].v6Execution=TN_ExecutionV6(e);
   // Treat the initial reanchor as part of entry, not as a later trader SL edit.
   if((e.follow || e.targetRR>0) && (e.status=="reanchored_to_fill" || e.status=="distance_already_set") && tnTrackers[i].stopChangeCount==0)
     {
      tnTrackers[i].openPrice=e.fillPrice;
      if(e.targetRR>0) tnTrackers[i].takeProfit=e.expectedTP;
      tnTrackers[i].lots=PositionGetDouble(POSITION_VOLUME);
      tnTrackers[i].initialStop=e.finalSL; tnTrackers[i].lastStop=e.finalSL;
      tnTrackers[i].initialRiskPrice=MathAbs(e.fillPrice-e.finalSL);
      tnTrackers[i].initialRiskMoney=TN_MoneyForDistance(_Symbol,tnTrackers[i].lots,tnTrackers[i].initialRiskPrice);
      tnTrackers[i].plannedRR=tnTrackers[i].initialRiskPrice>0 && tnTrackers[i].takeProfit>0 ? MathAbs(tnTrackers[i].takeProfit-e.fillPrice)/tnTrackers[i].initialRiskPrice : EMPTY_VALUE;
      tnTrackers[i].riskPctEquity=tnTrackers[i].equityAtEntry>0 && tnTrackers[i].initialRiskMoney>0 ? tnTrackers[i].initialRiskMoney/tnTrackers[i].equityAtEntry*100 : EMPTY_VALUE;
     }
   TN_SaveState();
  }

// the matching position must be selected
void TN_Update(int index)
  {
   datetime observedAt = TimeCurrent();
   double point = TN_Point(tnTrackers[index].symbol);
   double currentStop = PositionGetDouble(POSITION_SL);
   double currentTakeProfit = PositionGetDouble(POSITION_TP);
   if(tnTrackers[index].initialStop <= 0 && currentStop > 0)
     {
      tnTrackers[index].initialStop = currentStop;
      tnTrackers[index].initialRiskPrice = MathAbs(tnTrackers[index].openPrice - tnTrackers[index].initialStop);
      tnTrackers[index].initialRiskMoney = TN_MoneyForDistance(tnTrackers[index].symbol, tnTrackers[index].lots, tnTrackers[index].initialRiskPrice);
      tnTrackers[index].plannedRR = tnTrackers[index].initialRiskPrice > 0 && currentTakeProfit > 0
                                    ? MathAbs(currentTakeProfit - tnTrackers[index].openPrice) / tnTrackers[index].initialRiskPrice : EMPTY_VALUE;
      tnTrackers[index].riskPctEquity = tnTrackers[index].equityAtEntry > 0 && tnTrackers[index].initialRiskMoney > 0
                                        ? tnTrackers[index].initialRiskMoney / tnTrackers[index].equityAtEntry * 100.0 : EMPTY_VALUE;
      double initialStopR = TN_StopLevelR(tnTrackers[index], currentStop);
      tnTrackers[index].maxLockedR = initialStopR == EMPTY_VALUE ? 0 : initialStopR;
      tnTrackers[index].maxRiskR = initialStopR == EMPTY_VALUE ? 0 : MathMax(0, -initialStopR);
      tnTrackers[index].lastStop = currentStop;
     }
   else
      if(MathAbs(currentStop - tnTrackers[index].lastStop) > point * 0.5)
        {
         double oldStopR = TN_StopLevelR(tnTrackers[index], tnTrackers[index].lastStop);
         double newStopR = TN_StopLevelR(tnTrackers[index], currentStop);
         tnTrackers[index].stopChangeCount++;
         if(tnTrackers[index].firstStopChangeTime <= 0)
            tnTrackers[index].firstStopChangeTime = observedAt;
         if(currentStop <= 0)
           {
            tnTrackers[index].slWidenCount++;
            tnTrackers[index].captureQuality = TN_AppendQuality(tnTrackers[index].captureQuality, "sl_removed");
           }
         else
            if(newStopR != EMPTY_VALUE)
              {
               if(oldStopR == EMPTY_VALUE || newStopR > oldStopR)
                  tnTrackers[index].slTightenCount++;
               else
                  if(newStopR < oldStopR)
                     tnTrackers[index].slWidenCount++;
               tnTrackers[index].maxLockedR = MathMax(tnTrackers[index].maxLockedR, newStopR);
               tnTrackers[index].maxRiskR = MathMax(tnTrackers[index].maxRiskR, MathMax(0, -newStopR));
              }
         tnTrackers[index].lastStop = currentStop;
        }
   if(tnTrackers[index].takeProfit <= 0 && currentTakeProfit > 0)
     {
      tnTrackers[index].takeProfit = currentTakeProfit;
      tnTrackers[index].lastTakeProfit = currentTakeProfit;
      if(tnTrackers[index].initialRiskPrice > 0)
         tnTrackers[index].plannedRR = MathAbs(currentTakeProfit - tnTrackers[index].openPrice) / tnTrackers[index].initialRiskPrice;
     }
   else
      if(MathAbs(currentTakeProfit - tnTrackers[index].lastTakeProfit) > point * 0.5)
        {
         tnTrackers[index].takeProfitChangeCount++;
         tnTrackers[index].lastTakeProfit = currentTakeProfit;
        }
   if(tnTrackers[index].breakEvenTime <= 0 && currentStop > 0)
     {
      bool atBreakEven = (tnTrackers[index].type == 0 && currentStop >= tnTrackers[index].openPrice)
                         || (tnTrackers[index].type == 1 && currentStop <= tnTrackers[index].openPrice);
      if(atBreakEven)
         tnTrackers[index].breakEvenTime = observedAt;
     }
   double quote = TN_ExitQuote(tnTrackers[index].symbol, tnTrackers[index].type);
   if(quote <= 0)
      return;
   int elapsed = (int)MathMax(0, observedAt - tnTrackers[index].lastObservedAt);
   if(elapsed > 0)
     {
      int allowedGap = MathMax(5, TN_TimerSeconds * 3);
      if(elapsed <= allowedGap)
        {
         tnTrackers[index].monitoredSeconds += elapsed;
         bool favorableNow = (tnTrackers[index].type == 0 && quote >= tnTrackers[index].openPrice)
                             || (tnTrackers[index].type == 1 && quote <= tnTrackers[index].openPrice);
         if(favorableNow)
            tnTrackers[index].favorableSeconds += elapsed;
         else
            tnTrackers[index].adverseSeconds += elapsed;
        }
      else
        {
         tnTrackers[index].monitoringGapSeconds += elapsed;
         tnTrackers[index].captureQuality = TN_AppendQuality(tnTrackers[index].captureQuality, "monitoring_gap");
        }
     }
   tnTrackers[index].lastObservedAt = observedAt;
   tnTrackers[index].sampleCount++;
   if(tnTrackers[index].type == 0)
     {
      if(quote > tnTrackers[index].bestExitPrice)
        {
         tnTrackers[index].bestExitPrice = quote;
         tnTrackers[index].mfeTime = observedAt;
        }
      if(quote < tnTrackers[index].worstExitPrice)
        {
         tnTrackers[index].worstExitPrice = quote;
         tnTrackers[index].maeTime = observedAt;
        }
     }
   else
     {
      if(quote < tnTrackers[index].bestExitPrice)
        {
         tnTrackers[index].bestExitPrice = quote;
         tnTrackers[index].mfeTime = observedAt;
        }
      if(quote > tnTrackers[index].worstExitPrice)
        {
         tnTrackers[index].worstExitPrice = quote;
         tnTrackers[index].maeTime = observedAt;
        }
     }
   double mfeR = TN_MfeR(tnTrackers[index]);
   double maeR = TN_MaeR(tnTrackers[index]);
   if(tnTrackers[index].initialRiskPrice > 0 && mfeR != EMPTY_VALUE)
     {
      double posR = tnTrackers[index].type == 0
                    ? (quote - tnTrackers[index].openPrice) / tnTrackers[index].initialRiskPrice
                    : (tnTrackers[index].openPrice - quote) / tnTrackers[index].initialRiskPrice;
      tnTrackers[index].maxGivebackR = MathMax(tnTrackers[index].maxGivebackR, MathMax(0, mfeR - posR));
     }
   datetime ot = tnTrackers[index].openTime;
   TN_Milestone(tnTrackers[index].first05RSeconds, mfeR, 0.5, observedAt, ot);
   TN_Milestone(tnTrackers[index].first10RSeconds, mfeR, 1.0, observedAt, ot);
   TN_Milestone(tnTrackers[index].first15RSeconds, mfeR, 1.5, observedAt, ot);
   TN_Milestone(tnTrackers[index].first20RSeconds, mfeR, 2.0, observedAt, ot);
   TN_Milestone(tnTrackers[index].first25RSeconds, mfeR, 2.5, observedAt, ot);
   TN_Milestone(tnTrackers[index].first30RSeconds, mfeR, 3.0, observedAt, ot);
   if(tnTrackers[index].firstMinus05RSeconds <= 0 && maeR != EMPTY_VALUE && maeR <= -0.5)
      tnTrackers[index].firstMinus05RSeconds = (int)MathMax(1, observedAt - ot);
   if(tnTrackers[index].firstMinus10RSeconds <= 0 && maeR != EMPTY_VALUE && maeR <= -1.0)
      tnTrackers[index].firstMinus10RSeconds = (int)MathMax(1, observedAt - ot);
   tnTrackers[index].maxSpreadPoints = MathMax(tnTrackers[index].maxSpreadPoints, TN_SpreadPoints(tnTrackers[index].symbol));
  }

string TN_ExitReason(TNTracker &t, double closePrice, double exitSpreadPoints, double finalStop, double finalTakeProfit)
  {
   double point = TN_Point(t.symbol);
   double tolerance = MathMax(5.0 * point, 3.0 * exitSpreadPoints * point);
   double slDistance = finalStop > 0 ? MathAbs(closePrice - finalStop) : 1.0e100;
   double tpDistance = finalTakeProfit > 0 ? MathAbs(closePrice - finalTakeProfit) : 1.0e100;
   if(slDistance <= tolerance && slDistance <= tpDistance)
      return "stop_loss";
   if(tpDistance <= tolerance)
      return "take_profit";
   return "manual_or_ea_close";
  }

bool TN_AppendJournal(string line)
  {
   int handle = FileOpen(TN_JournalPath(), FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_SHARE_READ);
   if(handle == INVALID_HANDLE)
     {
      Print("TradingNote: cannot open journal. Error ", GetLastError());
      return false;
     }
   string header = "record_version\tsource\taccount\tticket\tmagic\tdate\ttime\tclose_time\tsymbol\tdirection\tlots\tentry\tstop_loss\ttake_profit\texit_price\tinitial_risk_points\tinitial_risk_money\tgross_profit\tcommission\tswap\tnet_profit\tgross_r\tnet_r\tmfe_price\tmfe_r\tmae_price\tmae_r\texit_efficiency_pct\tentry_spread_points\texit_spread_points\tmax_spread_points\tspread_cost_estimate\texit_reason\texit_slippage_points\tregime\tvolatility\thtf_alignment\tsession\tbroker_utc_offset\tcomment\tcapture_quality\ttracking_started_at\ttracking_delay_seconds\tmonitored_seconds\tmonitoring_gap_seconds\tmonitoring_coverage_pct\tsample_count\tholding_seconds\tmfe_time\tmfe_seconds\tmae_time\tmae_seconds\tfirst_0_5r_seconds\tfirst_1r_seconds\tfirst_1_5r_seconds\tfirst_2r_seconds\tfirst_2_5r_seconds\tfirst_3r_seconds\tfirst_minus_0_5r_seconds\tfirst_minus_1r_seconds\tfinal_stop_loss\tfinal_take_profit\tstop_change_count\tfirst_stop_change_time\tbreakeven_time\ttake_profit_change_count\tfavorable_seconds\tadverse_seconds\tfavorable_time_pct\tplanned_rr\tmax_locked_r\tmax_risk_r\tmax_giveback_r\tsl_tighten_count\tsl_widen_count\tentry_atr_points\tentry_adx\tentry_ema_gap_points\tentry_previous_day_position_pct\tbalance_at_entry\tequity_at_entry\tfree_margin_at_entry\trisk_pct_equity\topen_trades_at_entry\tsame_symbol_trades_at_entry\tobtr_profile\tobtr_day_et\tobtr_state\tobtr_percentile\tobtr_day_risk\tobtr_source\tobtr_phase\tobtr_validation\tobtr_captured_at\tobtr_capture_quality";
   header+="\t"+TN_V6Header();
   if(FileSize(handle)==0)
      FileWriteString(handle,header+"\r\n");
   else
     {
      string existing=FileReadString(handle);
      if(existing!=header)
        {
         Print("TradingNote: journal schema mismatch. Select a new v6 journal filename: ",TN_JournalPath());
         FileClose(handle);
         return false;
        }
     }
   FileSeek(handle, 0, SEEK_END);
   FileWriteString(handle, line + "\r\n");
   FileFlush(handle);
   FileClose(handle);
   return true;
  }

// totals of the closed position from its deals. false = no exit deal in history yet
bool TN_ClosedDeals(long positionId, datetime &closeTime, double &closePrice, double &lots, double &gross,
                    double &commission, double &swap, long &magic)
  {
   if(!HistorySelectByPosition(positionId))
      return false;
   closeTime = 0;
   double outVol = 0, outPxVol = 0;
   lots = 0;
   gross = 0;
   commission = 0;
   swap = 0;
   magic = 0;
   bool haveOut = false;
   int n = HistoryDealsTotal();
   for(int i = 0; i < n; i++)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0)
         continue;
      long entry = HistoryDealGetInteger(d, DEAL_ENTRY);
      double vol = HistoryDealGetDouble(d, DEAL_VOLUME);
      gross += HistoryDealGetDouble(d, DEAL_PROFIT);
      commission += HistoryDealGetDouble(d, DEAL_COMMISSION) + HistoryDealGetDouble(d, DEAL_FEE);
      swap += HistoryDealGetDouble(d, DEAL_SWAP);
      if(entry == DEAL_ENTRY_IN)
        {
         lots += vol;
         magic = HistoryDealGetInteger(d, DEAL_MAGIC);
        }
      else
         if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_OUT_BY || entry == DEAL_ENTRY_INOUT)
           {
            haveOut = true;
            outVol += vol;
            outPxVol += vol * HistoryDealGetDouble(d, DEAL_PRICE);
            datetime dt = (datetime)HistoryDealGetInteger(d, DEAL_TIME);
            if(dt > closeTime)
               closeTime = dt;
           }
     }
   if(!haveOut || outVol <= 0)
      return false;
   closePrice = outPxVol / outVol;
   return true;
  }

bool TN_ExportClosed(int index)
  {
   long ticket = tnTrackers[index].ticket;
   if(TN_WasExported(ticket))
      return true;
   datetime closeTime;
   double closePrice, lots, grossProfit, commission, swap;
   long magic;
   if(!TN_ClosedDeals(tnTrackers[index].positionId, closeTime, closePrice, lots, grossProfit, commission, swap, magic))
      return false;

   TNTracker t = tnTrackers[index];
   int dg = TN_Digits(t.symbol);
   double netProfit = grossProfit + commission + swap;
   double exitSpreadPoints = TN_SpreadPoints(t.symbol);
   double finalStop = t.lastStop;              // last SL/TP seen while the position was open
   double finalTakeProfit = t.lastTakeProfit;
   string reason = TN_ExitReason(t, closePrice, exitSpreadPoints, finalStop, finalTakeProfit);

   double favorableDistance = t.type == 0 ? MathMax(0, t.bestExitPrice - t.openPrice) : MathMax(0, t.openPrice - t.bestExitPrice);
   double adverseDistance = t.type == 0 ? MathMax(0, t.openPrice - t.worstExitPrice) : MathMax(0, t.worstExitPrice - t.openPrice);
   double mfeMoney = TN_MoneyForDistance(t.symbol, t.lots, favorableDistance);
   double maeMoney = TN_MoneyForDistance(t.symbol, t.lots, adverseDistance);
   double grossR = t.initialRiskMoney > 0 ? grossProfit / t.initialRiskMoney : EMPTY_VALUE;
   double netR = t.initialRiskMoney > 0 ? netProfit / t.initialRiskMoney : EMPTY_VALUE;
   double mfeR = t.initialRiskMoney > 0 ? mfeMoney / t.initialRiskMoney : EMPTY_VALUE;
   double maeR = t.initialRiskMoney > 0 ? -maeMoney / t.initialRiskMoney : EMPTY_VALUE;
   double efficiency = mfeR != EMPTY_VALUE && mfeR > 0 && netR != EMPTY_VALUE ? netR / mfeR * 100.0 : EMPTY_VALUE;
   double spreadCost = TN_MoneyForDistance(t.symbol, t.lots, t.entrySpreadPoints * TN_Point(t.symbol));
   double target = reason == "stop_loss" ? finalStop : reason == "take_profit" ? finalTakeProfit : 0;
   double exitSlippage = target > 0 ? (closePrice - target) * (t.type == 0 ? 1.0 : -1.0) / TN_Point(t.symbol) : EMPTY_VALUE;
   int holdingSeconds = (int)MathMax(0, closeTime - t.openTime);
   int mfeSeconds = t.mfeTime > 0 ? (int)MathMax(0, t.mfeTime - t.openTime) : 0;
   int maeSeconds = t.maeTime > 0 ? (int)MathMax(0, t.maeTime - t.openTime) : 0;
   double coverage = holdingSeconds > 0 ? MathMin(100.0, (double)t.monitoredSeconds / holdingSeconds * 100.0) : EMPTY_VALUE;
   double favorablePct = t.monitoredSeconds > 0 ? (double)t.favorableSeconds / t.monitoredSeconds * 100.0 : EMPTY_VALUE;
   string quality = t.captureQuality;
   if(t.initialStop <= 0 || t.initialRiskMoney <= 0)
      quality = quality == "" || quality == "complete" ? "missing_initial_sl" : quality + "+missing_initial_sl";

   string v[];
   ArrayResize(v, 95);
   v[0] = "6";
   v[1] = "TradingNote MT5 EA";
   v[2] = IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN));
   v[3] = IntegerToString(ticket);
   v[4] = IntegerToString(magic);
   v[5] = TN_Date(t.openTime);
   v[6] = TN_Time(t.openTime);
   v[7] = TN_Date(closeTime) + " " + TN_Time(closeTime);
   v[8] = t.symbol;
   v[9] = t.type == 0 ? "Long" : "Short";
   v[10] = TN_Num(lots > 0 ? lots : t.lots, 2);
   v[11] = TN_Num(t.openPrice, dg);
   v[12] = t.initialStop > 0 ? TN_Num(t.initialStop, dg) : "";
   v[13] = t.takeProfit > 0 ? TN_Num(t.takeProfit, dg) : "";
   v[14] = TN_Num(closePrice, dg);
   v[15] = t.initialRiskPrice > 0 ? TN_Num(TN_IsCashIndexR(t.symbol) ? t.initialRiskPrice : t.initialRiskPrice / TN_Point(t.symbol), 1) : "";
   v[16] = t.initialRiskMoney > 0 ? TN_Num(t.initialRiskMoney, 2) : "";
   v[17] = TN_Num(grossProfit, 2);
   v[18] = TN_Num(commission, 2);
   v[19] = TN_Num(swap, 2);
   v[20] = TN_Num(netProfit, 2);
   v[21] = TN_Num(grossR, 4);
   v[22] = TN_Num(netR, 4);
   v[23] = TN_Num(t.bestExitPrice, dg);
   v[24] = TN_Num(mfeR, 4);
   v[25] = TN_Num(t.worstExitPrice, dg);
   v[26] = TN_Num(maeR, 4);
   v[27] = TN_Num(efficiency, 2);
   v[28] = TN_Num(t.entrySpreadPoints, 1);
   v[29] = TN_Num(exitSpreadPoints, 1);
   v[30] = TN_Num(t.maxSpreadPoints, 1);
   v[31] = TN_Num(spreadCost, 2);
   v[32] = reason;
   v[33] = TN_Num(exitSlippage, 1);
   v[34] = t.regime;
   v[35] = t.volatility;
   v[36] = t.htfAlignment;
   v[37] = t.session;
   v[38] = TN_Num(t.brokerUtcOffset, 1);
   v[39] = TN_Clean(t.orderComment);
   v[40] = quality;
   v[41] = TN_DateTime(t.trackingStartedAt);
   v[42] = IntegerToString(t.trackingDelaySeconds);
   v[43] = IntegerToString(t.monitoredSeconds);
   v[44] = IntegerToString(t.monitoringGapSeconds);
   v[45] = TN_Num(coverage, 2);
   v[46] = IntegerToString(t.sampleCount);
   v[47] = IntegerToString(holdingSeconds);
   v[48] = TN_DateTime(t.mfeTime);
   v[49] = IntegerToString(mfeSeconds);
   v[50] = TN_DateTime(t.maeTime);
   v[51] = IntegerToString(maeSeconds);
   v[52] = t.first05RSeconds > 0 ? IntegerToString(t.first05RSeconds) : "";
   v[53] = t.first10RSeconds > 0 ? IntegerToString(t.first10RSeconds) : "";
   v[54] = t.first15RSeconds > 0 ? IntegerToString(t.first15RSeconds) : "";
   v[55] = t.first20RSeconds > 0 ? IntegerToString(t.first20RSeconds) : "";
   v[56] = t.first25RSeconds > 0 ? IntegerToString(t.first25RSeconds) : "";
   v[57] = t.first30RSeconds > 0 ? IntegerToString(t.first30RSeconds) : "";
   v[58] = t.firstMinus05RSeconds > 0 ? IntegerToString(t.firstMinus05RSeconds) : "";
   v[59] = t.firstMinus10RSeconds > 0 ? IntegerToString(t.firstMinus10RSeconds) : "";
   v[60] = finalStop > 0 ? TN_Num(finalStop, dg) : "";
   v[61] = finalTakeProfit > 0 ? TN_Num(finalTakeProfit, dg) : "";
   v[62] = IntegerToString(t.stopChangeCount);
   v[63] = TN_DateTime(t.firstStopChangeTime);
   v[64] = TN_DateTime(t.breakEvenTime);
   v[65] = IntegerToString(t.takeProfitChangeCount);
   v[66] = IntegerToString(t.favorableSeconds);
   v[67] = IntegerToString(t.adverseSeconds);
   v[68] = TN_Num(favorablePct, 2);
   v[69] = TN_Num(t.plannedRR, 4);
   v[70] = TN_Num(t.maxLockedR, 4);
   v[71] = TN_Num(t.maxRiskR, 4);
   v[72] = TN_Num(t.maxGivebackR, 4);
   v[73] = IntegerToString(t.slTightenCount);
   v[74] = IntegerToString(t.slWidenCount);
   v[75] = TN_Num(t.entryAtrPoints, 2);
   v[76] = TN_Num(t.entryAdx, 2);
   v[77] = TN_Num(t.entryEmaGapPoints, 2);
   v[78] = TN_Num(t.entryPreviousDayPositionPct, 2);
   v[79] = TN_Num(t.balanceAtEntry, 2);
   v[80] = TN_Num(t.equityAtEntry, 2);
   v[81] = TN_Num(t.freeMarginAtEntry, 2);
   v[82] = TN_Num(t.riskPctEquity, 4);
   v[83] = IntegerToString(t.openTradesAtEntry);
   v[84] = IntegerToString(t.sameSymbolTradesAtEntry);
   v[85] = t.obtrProfile;
   v[86] = t.obtrDayET;
   v[87] = t.obtrState;
   v[88] = TN_Num(t.obtrPercentile,2);
   v[89] = t.obtrRisk;
   v[90] = t.obtrSource;
   v[91] = t.obtrPhase;
   v[92] = t.obtrValidation;
   v[93] = TN_Date(t.obtrCapturedAt)+" "+TN_Time(t.obtrCapturedAt);
   v[94] = t.obtrCaptureQuality;

   string line = v[0];
   for(int i = 1; i < ArraySize(v); i++)
      line += "\t" + v[i];
   if(!TN_AppendJournal(line+"\t"+t.v6Context+"\t"+t.v6Execution))
      return false;
   TN_AddExported(ticket);
   Print("TradingNote: exported closed ticket ", ticket, " to ", TN_JournalPath());
   return true;
  }

void TN_Remove(int index)
  {
   int count = ArraySize(tnTrackers);
   for(int i = index; i < count - 1; i++)
      tnTrackers[i] = tnTrackers[i + 1];
   ArrayResize(tnTrackers, count - 1);
  }

void TN_SaveState()
  {
   int handle = FileOpen(TN_StatePath(), FILE_WRITE | FILE_CSV | FILE_ANSI | FILE_SHARE_READ, '\t');
   if(handle == INVALID_HANDLE)
     {
      Print("TradingNote: cannot save open-state file. Error ", GetLastError());
      return;
     }
   FileWriteString(handle,"ticket\tposition_id\tsymbol\ttype\tlots\topen_time\topen_price\tinitial_stop\ttake_profit\trisk_price\trisk_money\tbest_exit\tworst_exit\ttracking_started\tlast_observed\tmfe_time\tmae_time\ttracking_delay\tmonitoring_gap\tmonitored_seconds\tfavorable_seconds\tadverse_seconds\tsample_count\tfirst_05r\tfirst_10r\tfirst_15r\tfirst_20r\tfirst_25r\tfirst_30r\tfirst_minus_05r\tfirst_minus_10r\tlast_stop\tlast_take_profit\tstop_change_count\ttake_profit_change_count\tfirst_stop_change_time\tbreakeven_time\tentry_spread\tmax_spread\tregime\tvolatility\thtf\tsession\tutc_offset\tcomment\tquality\tplanned_rr\tmax_locked_r\tmax_risk_r\tmax_giveback_r\tsl_tighten_count\tsl_widen_count\tentry_atr_points\tentry_adx\tentry_ema_gap_points\tentry_previous_day_position_pct\tbalance_at_entry\tequity_at_entry\tfree_margin_at_entry\trisk_pct_equity\topen_trades_at_entry\tsame_symbol_trades_at_entry\tobtr_profile\tobtr_day_et\tobtr_state\tobtr_percentile\tobtr_day_risk\tobtr_source\tobtr_phase\tobtr_validation\tobtr_captured_at\tobtr_capture_quality\t"+TN_V6Header()+"\tstate_schema\r\n");
   for(int i = 0; i < ArraySize(tnTrackers); i++)
     {
      TNTracker t = tnTrackers[i];
      string values[]={(string)(t.ticket),
         (string)(t.positionId),
         (string)(t.symbol),
         (string)(t.type),
         (string)(t.lots),
         (string)((long)t.openTime),
         (string)(t.openPrice),
         (string)(t.initialStop),
         (string)(t.takeProfit),
         (string)(t.initialRiskPrice),
         (string)(t.initialRiskMoney),
         (string)(t.bestExitPrice),
         (string)(t.worstExitPrice),
         (string)((long)t.trackingStartedAt),
         (string)((long)t.lastObservedAt),
         (string)((long)t.mfeTime),
         (string)((long)t.maeTime),
         (string)(t.trackingDelaySeconds),
         (string)(t.monitoringGapSeconds),
         (string)(t.monitoredSeconds),
         (string)(t.favorableSeconds),
         (string)(t.adverseSeconds),
         (string)(t.sampleCount),
         (string)(t.first05RSeconds),
         (string)(t.first10RSeconds),
         (string)(t.first15RSeconds),
         (string)(t.first20RSeconds),
         (string)(t.first25RSeconds),
         (string)(t.first30RSeconds),
         (string)(t.firstMinus05RSeconds),
         (string)(t.firstMinus10RSeconds),
         (string)(t.lastStop),
         (string)(t.lastTakeProfit),
         (string)(t.stopChangeCount),
         (string)(t.takeProfitChangeCount),
         (string)((long)t.firstStopChangeTime),
         (string)((long)t.breakEvenTime),
         (string)(t.entrySpreadPoints),
         (string)(t.maxSpreadPoints),
         (string)(t.regime),
         (string)(t.volatility),
         (string)(t.htfAlignment),
         (string)(t.session),
         (string)(t.brokerUtcOffset),
         (string)(TN_Clean(t.orderComment)),
         (string)(t.captureQuality),
         (string)(t.plannedRR),
         (string)(t.maxLockedR),
         (string)(t.maxRiskR),
         (string)(t.maxGivebackR),
         (string)(t.slTightenCount),
         (string)(t.slWidenCount),
         (string)(t.entryAtrPoints),
         (string)(t.entryAdx),
         (string)(t.entryEmaGapPoints),
         (string)(t.entryPreviousDayPositionPct),
         (string)(t.balanceAtEntry),
         (string)(t.equityAtEntry),
         (string)(t.freeMarginAtEntry),
         (string)(t.riskPctEquity),
         (string)(t.openTradesAtEntry),
         (string)(t.sameSymbolTradesAtEntry),
         (string)(t.obtrProfile),
         (string)(t.obtrDayET),
         (string)(t.obtrState),
         (string)(t.obtrPercentile),
         (string)(t.obtrRisk),
         (string)(t.obtrSource),
         (string)(t.obtrPhase),
         (string)(t.obtrValidation),
         (string)((long)t.obtrCapturedAt),
         (string)(t.obtrCaptureQuality)};
      string row=values[0];
      for(int c=1;c<ArraySize(values);c++) row+="\t"+values[c];
      FileWriteString(handle,row+"\t"+t.v6Context+"\t"+t.v6Execution+"\t6\r\n");
     }
   FileClose(handle);
  }

string TN_ReadV6Fields(int handle,int columns)
  {
   string line=FileReadString(handle);
   for(int i=1;i<columns;i++) line+="\t"+FileReadString(handle);
   return line;
  }

void TN_LoadState()
  {
   ArrayResize(tnTrackers, 0);
   string stateFile=TN_StatePath();
   if(TN_DefaultStatePath() && !FileIsExist(stateFile))
      stateFile=FileIsExist("TradingNote_MT5_OpenState_v5.tsv") ? "TradingNote_MT5_OpenState_v5.tsv" : "TradingNote_MT5_OpenState_v4.tsv";
   int handle = FileOpen(stateFile, FILE_READ | FILE_CSV | FILE_ANSI | FILE_SHARE_READ, '\t');
   if(handle == INVALID_HANDLE)
      return;
   int columns=0;
   if(!FileIsEnding(handle))
      do { FileReadString(handle); columns++; } while(!FileIsLineEnding(handle) && !FileIsEnding(handle));
   if(columns!=62 && columns!=72 && columns!=72+TN_V6_CONTEXT_FIELDS+TN_V6_EXEC_FIELDS+1)
     { Print("TradingNote: unsupported open-state schema: ",columns); FileClose(handle); return; }
   while(!FileIsEnding(handle))
     {
      TNTracker t;
      string ticketText = FileReadString(handle);
      if(ticketText == "")
         break;
      t.ticket = StringToInteger(ticketText);
      t.positionId = StringToInteger(FileReadString(handle));
      t.symbol = FileReadString(handle);
      t.type = (int)StringToInteger(FileReadString(handle));
      t.lots = StringToDouble(FileReadString(handle));
      t.openTime = (datetime)StringToInteger(FileReadString(handle));
      t.openPrice = StringToDouble(FileReadString(handle));
      t.initialStop = StringToDouble(FileReadString(handle));
      t.takeProfit = StringToDouble(FileReadString(handle));
      t.initialRiskPrice = StringToDouble(FileReadString(handle));
      t.initialRiskMoney = StringToDouble(FileReadString(handle));
      t.bestExitPrice = StringToDouble(FileReadString(handle));
      t.worstExitPrice = StringToDouble(FileReadString(handle));
      t.trackingStartedAt = (datetime)StringToInteger(FileReadString(handle));
      t.lastObservedAt = (datetime)StringToInteger(FileReadString(handle));
      t.mfeTime = (datetime)StringToInteger(FileReadString(handle));
      t.maeTime = (datetime)StringToInteger(FileReadString(handle));
      t.trackingDelaySeconds = (int)StringToInteger(FileReadString(handle));
      t.monitoringGapSeconds = (int)StringToInteger(FileReadString(handle));
      t.monitoredSeconds = (int)StringToInteger(FileReadString(handle));
      t.favorableSeconds = (int)StringToInteger(FileReadString(handle));
      t.adverseSeconds = (int)StringToInteger(FileReadString(handle));
      t.sampleCount = (int)StringToInteger(FileReadString(handle));
      t.first05RSeconds = (int)StringToInteger(FileReadString(handle));
      t.first10RSeconds = (int)StringToInteger(FileReadString(handle));
      t.first15RSeconds = (int)StringToInteger(FileReadString(handle));
      t.first20RSeconds = (int)StringToInteger(FileReadString(handle));
      t.first25RSeconds = (int)StringToInteger(FileReadString(handle));
      t.first30RSeconds = (int)StringToInteger(FileReadString(handle));
      t.firstMinus05RSeconds = (int)StringToInteger(FileReadString(handle));
      t.firstMinus10RSeconds = (int)StringToInteger(FileReadString(handle));
      t.lastStop = StringToDouble(FileReadString(handle));
      t.lastTakeProfit = StringToDouble(FileReadString(handle));
      t.stopChangeCount = (int)StringToInteger(FileReadString(handle));
      t.takeProfitChangeCount = (int)StringToInteger(FileReadString(handle));
      t.firstStopChangeTime = (datetime)StringToInteger(FileReadString(handle));
      t.breakEvenTime = (datetime)StringToInteger(FileReadString(handle));
      t.entrySpreadPoints = StringToDouble(FileReadString(handle));
      t.maxSpreadPoints = StringToDouble(FileReadString(handle));
      t.regime = FileReadString(handle);
      t.volatility = FileReadString(handle);
      t.htfAlignment = FileReadString(handle);
      t.session = FileReadString(handle);
      t.brokerUtcOffset = StringToDouble(FileReadString(handle));
      t.orderComment = FileReadString(handle);
      t.captureQuality = FileReadString(handle);
      t.plannedRR = StringToDouble(FileReadString(handle));
      t.maxLockedR = StringToDouble(FileReadString(handle));
      t.maxRiskR = StringToDouble(FileReadString(handle));
      t.maxGivebackR = StringToDouble(FileReadString(handle));
      t.slTightenCount = (int)StringToInteger(FileReadString(handle));
      t.slWidenCount = (int)StringToInteger(FileReadString(handle));
      t.entryAtrPoints = StringToDouble(FileReadString(handle));
      t.entryAdx = StringToDouble(FileReadString(handle));
      t.entryEmaGapPoints = StringToDouble(FileReadString(handle));
      t.entryPreviousDayPositionPct = StringToDouble(FileReadString(handle));
      t.balanceAtEntry = StringToDouble(FileReadString(handle));
      t.equityAtEntry = StringToDouble(FileReadString(handle));
      t.freeMarginAtEntry = StringToDouble(FileReadString(handle));
      t.riskPctEquity = StringToDouble(FileReadString(handle));
      t.openTradesAtEntry = (int)StringToInteger(FileReadString(handle));
      t.sameSymbolTradesAtEntry = (int)StringToInteger(FileReadString(handle));
      if(columns>=72)
        {
         t.obtrProfile=FileReadString(handle);
         t.obtrDayET=FileReadString(handle);
         t.obtrState=FileReadString(handle);
         t.obtrPercentile=StringToDouble(FileReadString(handle));
         t.obtrRisk=FileReadString(handle);
         t.obtrSource=FileReadString(handle);
         t.obtrPhase=FileReadString(handle);
         t.obtrValidation=FileReadString(handle);
         t.obtrCapturedAt=(datetime)StringToInteger(FileReadString(handle));
         t.obtrCaptureQuality=FileReadString(handle);
        }
      else TN_CaptureOBTR(t,true);
      if(columns>72)
        {
         t.v6Context=TN_ReadV6Fields(handle,TN_V6_CONTEXT_FIELDS);
         t.v6Execution=TN_ReadV6Fields(handle,TN_V6_EXEC_FIELDS);
         if(FileReadString(handle)!="6") { Print("TradingNote: incomplete v6 state row"); break; }
        }
      else
        {
         t.v6Context=TN_V6Blank(TN_V6_CONTEXT_FIELDS,"legacy_no_v6");
         t.v6Execution=TN_V6Blank(TN_V6_EXEC_FIELDS,"unavailable_no_ea_quote");
        }
      int restartGap = t.lastObservedAt > 0 ? (int)MathMax(0, TimeCurrent() - t.lastObservedAt) : 0;
      if(restartGap > MathMax(5, TN_TimerSeconds * 3))
        {
         t.monitoringGapSeconds += restartGap;
         t.captureQuality = TN_AppendQuality(t.captureQuality, "resumed_after_restart");
        }
      t.lastObservedAt = TimeCurrent();
      t.ctxTries = 0;
      if(t.ticket <= 0 || t.symbol!=_Symbol || TN_WasExported(t.ticket))
         continue;
      int count = ArraySize(tnTrackers);
      ArrayResize(tnTrackers, count + 1);
      tnTrackers[count] = t;
     }
   FileClose(handle);
  }

// ---------- main loop ----------
void TN_Scan()
  {
   uint now = GetTickCount();
   if(now - tnLastScanAt < 300)
      return;
   tnLastScanAt = now;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      if(PositionGetTicket(i) == 0 || !TN_PassesFilter())
         continue;
      long ticket = (long)PositionGetInteger(POSITION_TICKET);
      int index = TN_Find(ticket);
      if(index < 0)
        {
         TN_AddSelected();
         index = TN_Find(ticket);
        }
      if(index >= 0 && PositionSelectByTicket((ulong)ticket))
        {
         TN_Update(index);
         if(tnTrackers[index].ctxTries > 0)
            TN_FillContext(tnTrackers[index]);
        }
     }

   for(int i = ArraySize(tnTrackers) - 1; i >= 0; i--)
     {
      if(PositionSelectByTicket((ulong)tnTrackers[i].ticket))
         continue;                                      // still open
      if(TN_ExportClosed(i))
         TN_Remove(i);
     }
   if(now - tnLastStateSaveAt >= 5000)
     {
      TN_SaveState();
      tnLastStateSaveAt = now;
     }
  }

void TN_Init()
  {
   TN_LoadExported();
   TN_LoadState();
   TN_HandleIdx(_Symbol);                              // create the chart symbol's indicators early
   EventSetTimer(MathMax(1, TN_TimerSeconds));
   TN_Scan();
   Print("TradingNote MT5 journal started. Files: MQL5\\Files\\", TN_JournalPath());
  }

void TN_Deinit()
  {
   EventKillTimer();
   TN_SaveState();
   for(int i = 0; i < ArraySize(tnHSym); i++)
     {
      IndicatorRelease(tnHFast[i]);
      IndicatorRelease(tnHSlow[i]);
      IndicatorRelease(tnHAdx[i]);
      IndicatorRelease(tnHAtr[i]);
     }
   ArrayResize(tnHSym, 0);
  }
//+------------------------------------------------------------------+
