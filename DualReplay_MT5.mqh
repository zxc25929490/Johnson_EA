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
