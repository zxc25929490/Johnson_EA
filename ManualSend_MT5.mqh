// One manual market request at a time per EA chart.
struct ManualSendState
  {
   bool active,uncertain,partial;
   uint requestId;
   ulong started,nextPoll,order,deal;
   datetime serverTime;
   long account,magic;
   string symbol,comment;
   ManualExecution execution;
  };
ManualSendState g_manualSend;
ulong g_manualSendReadyAt=0;

void ManualSendStatus()
  {
   if(!g_manualSend.active) return;
   string name=PFX+"manual_send";
   string text=g_manualSend.uncertain ? "結果待確認，請核對委託與成交紀錄" :
                                       (g_manualSend.execution.buy ? "買單送出中" : "賣單送出中");
   if(ObjectFind(0,name)>=0 && ObjectGetString(0,name,OBJPROP_TEXT)==text) return;
   CardText(name,text,12,184,12,g_manualSend.uncertain ? clrTomato : clrGold);
   ChartRedraw();
  }

void ManualSendFinish(bool filled,string detail)
  {
   g_manualSend.active=false;
   ObjectDelete(0,PFX+"manual_send");
   if(!filled)
      GuardMessage("下單未成交："+detail,clrTomato);
   else
     {
      GuardMessage(g_manualSend.execution.buy ? "買單已成交" : "賣單已成交",clrSpringGreen);
      if(g_manualSend.symbol==_Symbol && g_manualSend.magic==InpMagic+1)
        {
         PlanCancel();
         ManualExecRegister(g_manualSend.execution,g_manualSend.order,g_manualSend.deal);
         ShowRR();
         if(InpDragLines) SyncLines();
        }
     }
   // Drop key events already waiting behind the final trade event.
   g_manualSendReadyAt=GetTickCount64()+300;
  }

bool ManualSendRejected(uint code)
  {
   switch(code)
     {
      case TRADE_RETCODE_REQUOTE:
      case TRADE_RETCODE_REJECT:
      case TRADE_RETCODE_CANCEL:
      case TRADE_RETCODE_INVALID:
      case TRADE_RETCODE_INVALID_VOLUME:
      case TRADE_RETCODE_INVALID_PRICE:
      case TRADE_RETCODE_INVALID_STOPS:
      case TRADE_RETCODE_TRADE_DISABLED:
      case TRADE_RETCODE_MARKET_CLOSED:
      case TRADE_RETCODE_NO_MONEY:
      case TRADE_RETCODE_PRICE_CHANGED:
      case TRADE_RETCODE_PRICE_OFF:
      case TRADE_RETCODE_TOO_MANY_REQUESTS:
      case TRADE_RETCODE_SERVER_DISABLES_AT:
      case TRADE_RETCODE_CLIENT_DISABLES_AT:
      case TRADE_RETCODE_INVALID_FILL:
      case TRADE_RETCODE_ONLY_REAL:
      case TRADE_RETCODE_LIMIT_ORDERS:
      case TRADE_RETCODE_LIMIT_VOLUME:
      case TRADE_RETCODE_INVALID_ORDER:
      case TRADE_RETCODE_LONG_ONLY:
      case TRADE_RETCODE_SHORT_ONLY:
      case TRADE_RETCODE_CLOSE_ONLY:
      case TRADE_RETCODE_HEDGE_PROHIBITED:
         return true;
     }
   return false;
  }

void ManualSendResult(const MqlTradeResult &result)
  {
   if(result.order>0) g_manualSend.order=result.order;
   if(result.deal>0) g_manualSend.deal=result.deal;
   if(result.retcode==TRADE_RETCODE_DONE && g_manualSend.deal>0)
     { ManualSendFinish(true,""); return; }
   if(result.retcode==TRADE_RETCODE_DONE_PARTIAL) g_manualSend.partial=true;
   if(ManualSendRejected(result.retcode) && g_manualSend.order==0 && g_manualSend.deal==0)
     { ManualSendFinish(false,result.comment+" ("+IntegerToString(result.retcode)+")"); return; }
   if(result.retcode==TRADE_RETCODE_TIMEOUT || result.retcode==TRADE_RETCODE_CONNECTION)
      g_manualSend.uncertain=true;
   ManualSendStatus();
  }

void ManualSendPoll(bool force=false)
  {
   if(!g_manualSend.active) return;
   ulong now=GetTickCount64();
   if(!force && now<g_manualSend.nextPoll) return;
   g_manualSend.nextPoll=now+1000;
   if(now-g_manualSend.started>=5000) g_manualSend.uncertain=true;
   ManualSendStatus();

   ulong order=g_manualSend.order;
   if(order==0 && g_manualSend.deal>0 && HistoryDealSelect(g_manualSend.deal))
      order=(ulong)HistoryDealGetInteger(g_manualSend.deal,DEAL_ORDER);
   datetime from=g_manualSend.serverTime-60;
   datetime to=(datetime)MathMax(TimeCurrent(),TimeTradeServer())+60;
   // The request event can be missed during chart reinitialization. Only recover an exact comment match.
   if(order==0 && g_manualSend.uncertain && HistorySelect(from,to))
      for(int i=HistoryOrdersTotal()-1;i>=0;i--)
        {
         ulong ticket=HistoryOrderGetTicket(i);
         if(ticket>0 && HistoryOrderGetString(ticket,ORDER_COMMENT)==g_manualSend.comment &&
            HistoryOrderGetString(ticket,ORDER_SYMBOL)==g_manualSend.symbol &&
            HistoryOrderGetInteger(ticket,ORDER_MAGIC)==g_manualSend.magic)
           { order=ticket; break; }
        }
   if(order==0) return;
   g_manualSend.order=order;
   if(!HistoryOrderSelect(order)) return;
   long state=HistoryOrderGetInteger(order,ORDER_STATE);
   bool filled=state==ORDER_STATE_FILLED;
   if(!filled && state!=ORDER_STATE_CANCELED && state!=ORDER_STATE_REJECTED && state!=ORDER_STATE_EXPIRED) return;
   bool hasFill=filled || g_manualSend.partial ||
                HistoryOrderGetDouble(order,ORDER_VOLUME_CURRENT)<HistoryOrderGetDouble(order,ORDER_VOLUME_INITIAL);
   if(g_manualSend.deal==0 && HistorySelect(from,to))
      for(int i=HistoryDealsTotal()-1;i>=0;i--)
        {
         ulong deal=HistoryDealGetTicket(i);
         if(deal>0 && (ulong)HistoryDealGetInteger(deal,DEAL_ORDER)==order &&
            HistoryDealGetInteger(deal,DEAL_TYPE)==(g_manualSend.execution.buy ? DEAL_TYPE_BUY : DEAL_TYPE_SELL))
           { g_manualSend.deal=deal; break; }
        }
   if(g_manualSend.deal>0) ManualSendFinish(true,"");
   else if(!hasFill) ManualSendFinish(false,EnumToString((ENUM_ORDER_STATE)state));
  }

void ManualSendTransaction(const MqlTradeTransaction &trans,const MqlTradeRequest &request,const MqlTradeResult &result)
  {
   if(!g_manualSend.active) return;
   if(trans.type==TRADE_TRANSACTION_REQUEST)
     {
      if(g_manualSend.requestId==0 || result.request_id!=g_manualSend.requestId ||
         request.action!=TRADE_ACTION_DEAL || request.symbol!=g_manualSend.symbol ||
         request.magic!=(ulong)g_manualSend.magic || request.comment!=g_manualSend.comment) return;
      ManualSendResult(result);
      ManualSendPoll(true);
      return;
     }
   if(g_manualSend.order==0 || trans.order!=g_manualSend.order) return;
   if(trans.type==TRADE_TRANSACTION_DEAL_ADD || trans.type==TRADE_TRANSACTION_HISTORY_ADD)
      ManualSendPoll(true);
  }

void ManualSendStart(ManualExecution &execution)
  {
   ZeroMemory(g_manualSend);
   g_manualSend.active=true;
   g_manualSend.started=GetTickCount64();
   g_manualSend.serverTime=TimeCurrent();
   g_manualSend.account=AccountInfoInteger(ACCOUNT_LOGIN);
   g_manualSend.magic=InpMagic+1;
   g_manualSend.symbol=_Symbol;
   g_manualSend.comment=StringFormat("MambaManual%08X%08X",(uint)ChartID(),(uint)g_manualSend.started);
   g_manualSend.execution=execution;
   ManualSendStatus();

   CTrade trade;
   trade.SetExpertMagicNumber(InpMagic+1);
   trade.SetTypeFillingBySymbol(_Symbol);
   bool async=!MQLInfoInteger(MQL_TESTER);
   trade.SetAsyncMode(async);
   bool sent=execution.buy ? trade.Buy(execution.lots,_Symbol,execution.reference,execution.requestedSL,execution.requestedTP,g_manualSend.comment) :
                             trade.Sell(execution.lots,_Symbol,execution.reference,execution.requestedSL,execution.requestedTP,g_manualSend.comment);
   MqlTradeResult result;
   trade.Result(result);
   g_manualSend.requestId=result.request_id;
   if(!sent && result.request_id==0 && result.order==0 && result.deal==0 &&
      (async || (result.retcode!=TRADE_RETCODE_TIMEOUT && result.retcode!=TRADE_RETCODE_CONNECTION)))
     { ManualSendFinish(false,trade.ResultRetcodeDescription()); return; }
   // Live async PLACED is the terminal's immediate response, before broker confirmation.
   if(!async || !sent) ManualSendResult(result);
  }
