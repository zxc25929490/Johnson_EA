#include <Canvas/Canvas.mqh>
input group "Dual replay | Visual tester only"
input string InpReplayPeer = ""; // 第二商品完整名稱，留空關閉雙圖
input double InpPeerLots = 1.0; // 第二商品固定手數
input group ""

CCanvas replayView;
bool replayActive=false;
int replayW=0,replayH=0,replayY=0;
string replayMsg="";
const string replayPrefix="Johnson.Replay.";

bool ReplayInit()
  {
   replayActive=false;
   if(InpReplayPeer=="") return true;
   if(!MQLInfoInteger(MQL_TESTER) || !MQLInfoInteger(MQL_VISUAL_MODE)) return true;
   if(!InpBacktestMode || InpReplayPeer==_Symbol || !SymbolSelect(InpReplayPeer,true))
     {
      Print("Dual replay requires InpBacktestMode and a different valid symbol: ",InpReplayPeer);
      return false;
     }
   replayActive=true;
   return true;
  }

void ReplayClear()
  {
   if(!replayActive) return;
   replayView.Destroy();
   ObjectsDeleteAll(0,replayPrefix);
   replayW=0;
  }

void ReplayButton(int id,int x,int y,string label,color bg,int size=68)
  {
   string n=replayPrefix+IntegerToString(id);
   ObjectCreate(0,n,OBJ_BUTTON,0,0,0);
   ObjectSetInteger(0,n,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,n,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,n,OBJPROP_XSIZE,size);
   ObjectSetInteger(0,n,OBJPROP_YSIZE,23);
   ObjectSetInteger(0,n,OBJPROP_BGCOLOR,bg);
   ObjectSetInteger(0,n,OBJPROP_BORDER_COLOR,bg);
   ObjectSetInteger(0,n,OBJPROP_COLOR,clrWhite);
   ObjectSetInteger(0,n,OBJPROP_ZORDER,500);
   ObjectSetInteger(0,n,OBJPROP_SELECTABLE,false);
   ObjectSetString(0,n,OBJPROP_TEXT,label);
  }

void ReplayPeerOrder(int action)
  {
   if(!replayActive || !MQLInfoInteger(MQL_TESTER) || !MQLInfoInteger(MQL_VISUAL_MODE)) return;
   string s=InpReplayPeer;
   CTrade trade;
   trade.SetExpertMagicNumber(InpMagic+2);
   trade.SetTypeFillingBySymbol(s);
   int count=0;
   replayMsg="No peer position";
   for(int i=PositionsTotal()-1;i>=0;i--)
     {
      ulong ticket=PositionGetTicket(i);
      if(!ticket || PositionGetString(POSITION_SYMBOL)!=s) continue;
      count++;
      if(action==2 && PositionGetInteger(POSITION_MAGIC)==InpMagic+2)
        {
         bool ok=trade.PositionClose(ticket);
         replayMsg=trade.ResultRetcodeDescription();
         if(!ok || trade.ResultRetcode()!=TRADE_RETCODE_DONE) return;
        }
     }
   if(action==2) return;
   if(InpManMaxPos>0 && count>=InpManMaxPos) { replayMsg="Position limit"; return; }
   bool buy=action==0;
   if(!DailyLockAllow(buy)) { replayMsg="Daily lock"; return; }
   MqlTick q;
   double tick=SymbolInfoDouble(s,SYMBOL_TRADE_TICK_SIZE);
   if(tick<=0 || !SymbolInfoTick(s,q) || q.bid<=0 || q.ask<=0 ||
      q.time>TimeCurrent() || TimeCurrent()-q.time>=PeriodSeconds())
     { replayMsg="No current quote"; return; }
   double px=buy?q.ask:q.bid, dir=buy?1:-1;
   double sl=InpManSL>0 ? MathRound((px-dir*InpManSL)/tick)*tick : 0;
   double tp=sl>0 && InpManRR>0 ? MathRound((px+dir*MathAbs(px-sl)*InpManRR)/tick)*tick : 0;
   if(InpManSL>0 && (sl<=0 || (buy ? sl>=q.bid : sl<=q.ask)))
     { replayMsg="Invalid stop"; return; }
   bool sent=trade.PositionOpen(s,buy?ORDER_TYPE_BUY:ORDER_TYPE_SELL,InpPeerLots,px,sl,tp,"Replay peer");
   replayMsg=(sent?"":"Rejected: ")+trade.ResultRetcodeDescription();
   Print(s," ",replayMsg);
  }
