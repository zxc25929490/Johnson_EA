// A market order is submitted with a protective SL. The optional second step
// reanchors that SL to the fill of this exact order, never to a symbol's first ticket.
struct ManualExecution
  {
   ulong order,deal,positionId,started;
   long fillMsc;
   bool buy,follow,pending,owned;
   double distance,stopOffset,pipSize,planEntry,planSL,planTP;
   double bid,ask,reference,requestedSL,requestedTP,lots;
   double fillPrice,expectedSL,finalSL;
   string mode,status,context;
  };
ManualExecution g_manualExec[];

// Round a non-tick-aligned weighted fill toward the entry, never widening the gap.
double ManualDistanceStop(bool buy,double entry,double distance,double tick,int digits)
  {
   if(!MathIsValidNumber(entry) || !MathIsValidNumber(distance) || entry<=0 || distance<=0 || tick<=0) return 0;
   double raw=(entry+(buy ? -distance : distance))/tick;
   if(!MathIsValidNumber(raw)) return 0;
   double sl=NormalizeDouble((buy ? MathCeil(raw-1e-8) : MathFloor(raw+1e-8))*tick,digits);
   return sl>0 && (buy ? sl<entry : sl>entry) ? sl : 0;
  }

int ManualExecForPosition(ulong positionId)
  {
   for(int i=ArraySize(g_manualExec)-1;i>=0;i--)
      if(g_manualExec[i].owned && g_manualExec[i].positionId==positionId) return i;
   return -1;
  }

// 1: isolated entry synchronized; 0: wait for terminal position state;
// -1: other entries/exits already changed the position, so do not touch it.
int ManualExecEntryReady(ulong positionId,ulong order,double volume)
  {
   if(!HistorySelectByPosition(positionId)) return 0;
   double filled=0;
   for(int i=0;i<HistoryDealsTotal();i++)
     {
      ulong deal=HistoryDealGetTicket(i);
      if(deal==0) return 0;
      long kind=HistoryDealGetInteger(deal,DEAL_TYPE);
      if(kind!=DEAL_TYPE_BUY && kind!=DEAL_TYPE_SELL) continue;
      if(HistoryDealGetInteger(deal,DEAL_ENTRY)!=DEAL_ENTRY_IN || (ulong)HistoryDealGetInteger(deal,DEAL_ORDER)!=order) return -1;
      filled+=HistoryDealGetDouble(deal,DEAL_VOLUME);
     }
   double step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   return filled>0 && MathAbs(filled-volume)<MathMax(1e-8,step/10.0) ? 1 : 0;
  }

void ManualExecWarn(string message)
  {
   GuardMessage(message,clrTomato);
   Print("[Mamba fill SL] ",message);
  }

bool ManualExecMatches(ManualExecution &e)
  {
   return (ulong)PositionGetInteger(POSITION_IDENTIFIER)==e.positionId &&
          PositionGetString(POSITION_SYMBOL)==_Symbol && PositionGetInteger(POSITION_MAGIC)==InpMagic+1 &&
          PositionGetInteger(POSITION_TYPE)==(e.buy ? POSITION_TYPE_BUY : POSITION_TYPE_SELL);
  }

void ManualExecApply(ManualExecution &e)
  {
   if(!e.pending) return;
   if(GetTickCount64()-e.started>30000)
     {
      e.pending=false; e.status="fill_not_confirmed";
      if(e.follow) ManualExecWarn("未能確認成交後 SL，請核對持倉原保護 SL");
      return;
     }
   if(e.positionId==0 && e.deal>0 && HistoryDealSelect(e.deal) &&
      HistoryDealGetString(e.deal,DEAL_SYMBOL)==_Symbol && HistoryDealGetInteger(e.deal,DEAL_MAGIC)==InpMagic+1 &&
      HistoryDealGetInteger(e.deal,DEAL_ENTRY)==DEAL_ENTRY_IN)
     {
      ulong order=(ulong)HistoryDealGetInteger(e.deal,DEAL_ORDER);
      if(e.order==0) e.order=order;
      if(order==e.order)
        { e.positionId=(ulong)HistoryDealGetInteger(e.deal,DEAL_POSITION_ID); e.fillMsc=HistoryDealGetInteger(e.deal,DEAL_TIME_MSC); }
     }
   if(e.positionId==0 || e.order==0) return;
   ulong ticket=0;
   for(int i=PositionsTotal()-1;i>=0;i--)
     {
      ulong p=PositionGetTicket(i);
      if(p>0 && ManualExecMatches(e))
        { ticket=p; break; }
     }
   if(ticket==0) return;
   double volume=PositionGetDouble(POSITION_VOLUME);
   int ready=ManualExecEntryReady(e.positionId,e.order,volume);
   if(ready==0 || !PositionSelectByTicket(ticket) || !ManualExecMatches(e) || PositionGetDouble(POSITION_VOLUME)!=volume) return;
   e.pending=false;
   if(ready<0)
     {
      e.status="position_already_changed";
      if(e.follow) ManualExecWarn("持倉已有其他成交，未自動移動 SL");
      return;
     }
   e.owned=true;
   e.fillPrice=PositionGetDouble(POSITION_PRICE_OPEN);
   double current=PositionGetDouble(POSITION_SL);
   e.finalSL=current;
   e.status=e.follow ? "initial_sl_retained" : "not_requested";
   if(e.follow)
     {
      double tick=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
      if(tick<=0) tick=_Point;
      // stopOffset = spread at send: keeps the planned room on the Bid chart after re-anchoring.
      double desired=ManualDistanceStop(e.buy,e.fillPrice,e.distance+e.stopOffset,tick,_Digits);
      if(desired>0 && MathAbs(current-desired)<tick/2)
        { e.status="distance_already_set"; e.expectedSL=current; }
      else if(MathAbs(current-e.expectedSL)>=tick/2)
        { e.status="sl_changed_before_adjustment"; ManualExecWarn("SL 已變更，未覆蓋現有 SL"); }
      else
        {
         MqlTick quote;
         double minDistance=MathMax(SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL),
                                    SymbolInfoInteger(_Symbol,SYMBOL_TRADE_FREEZE_LEVEL))*_Point;
         if(desired<=0 || !SymbolInfoTick(_Symbol,quote) || quote.bid<=0 || quote.ask<=0 ||
            (e.buy ? desired>=quote.bid || quote.bid-desired<minDistance : desired<=quote.ask || desired-quote.ask<minDistance))
           { e.status="broker_distance_or_quote"; ManualExecWarn("成交後 SL 不符合券商距離，保留原 SL"); }
         else
           {
            CTrade t;
            t.SetExpertMagicNumber(InpMagic+1);
            bool sent=t.PositionModify(ticket,desired,PositionGetDouble(POSITION_TP));
            if(sent && (t.ResultRetcode()==TRADE_RETCODE_DONE || t.ResultRetcode()==TRADE_RETCODE_NO_CHANGES))
              { e.status="reanchored_to_fill"; e.expectedSL=desired; e.finalSL=desired; }
            else
              { e.status="modify_rejected_"+IntegerToString(t.ResultRetcode()); ManualExecWarn("成交後 SL 調整失敗，保留原 SL："+t.ResultRetcodeDescription()); }
           }
        }
     }
   if(TN_Enable && !InpBacktestMode) TN_SyncExecution(ticket,e);
  }

void ManualExecRegister(ManualExecution &e,ulong order,ulong deal)
  {
   if(!e.follow && (!TN_Enable || InpBacktestMode)) return;
   if(order==0 && deal==0)
     { if(e.follow) ManualExecWarn("未取得成交識別，保留原保護 SL"); return; }
   e.order=order; e.deal=deal; e.started=GetTickCount64(); e.pending=true; e.expectedSL=e.requestedSL;
   if(ArraySize(g_manualExec)>=128) ArrayRemove(g_manualExec,0,1);
   int at=ArraySize(g_manualExec);
   ArrayResize(g_manualExec,at+1);
   g_manualExec[at]=e;
   ManualExecApply(g_manualExec[at]);
  }

void ManualExecDeal(ulong deal,ulong order,ulong positionId,long fillMsc)
  {
   for(int i=ArraySize(g_manualExec)-1;i>=0;i--)
      if((g_manualExec[i].order>0 && g_manualExec[i].order==order) || g_manualExec[i].deal==deal)
        {
         if(g_manualExec[i].positionId>0 && g_manualExec[i].positionId!=positionId) return;
         if(g_manualExec[i].deal==deal && g_manualExec[i].owned && !g_manualExec[i].pending) return;
         g_manualExec[i].order=order; g_manualExec[i].deal=deal; g_manualExec[i].positionId=positionId;
         if(fillMsc>g_manualExec[i].fillMsc) g_manualExec[i].fillMsc=fillMsc;
         g_manualExec[i].pending=true;
         ManualExecApply(g_manualExec[i]);
         return;
        }
  }

void ManualExecPoll()
  {
   for(int i=ArraySize(g_manualExec)-1;i>=0;i--)
      if(g_manualExec[i].pending) ManualExecApply(g_manualExec[i]);
  }
