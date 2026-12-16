#include <Canvas\Canvas.mqh>

// Shared chart controls and pre-trade fixed-money-risk planner.
input group "Trade Planner 下單規劃"
input double InpPlanPipSize = 0.0; // 顯示用 pip 大小，0=指數 1.0 / 外匯依位數

double g_planEntry=0, g_planSL=0, g_planRisk=0;
bool g_tvPlanSession=false; // Explicit TradingView import in the visual tester.
// Live: fixed risk or a TradingView session. Backtest: P only sets the stop distance (fixed lots).
bool PlanAvailable() { return g_tvPlanSession || InpBacktestMode || InpFixedRisk; }
bool g_planMode=false, g_planBuy=true;
CCanvas g_planZoneCanvas[4]; // BUY risk/reward, SELL risk/reward; genuine ARGB alpha
double g_planTP[2]; bool g_planTPCustom[2];
double g_planEntries[2], g_planStops[2]; // BUY=0, SELL=1
bool g_planTouched[2], g_planGroup[2];
string g_planMouseObject="";
bool g_planMouseOwned=false,g_planSavedMouseMove=false;
bool g_planScrollOwned=false,g_planSavedScroll=false;
bool g_planLeftDown=false,g_planDragging=false;
int g_planDragSide=-1,g_planDragSelected=1,g_planDragY=0;
bool g_planDragGroup=false;
double g_planDragBase=0,g_planDragPricePerPixel=0;
double g_planDragOtherEntry=0,g_planDragOtherStop=0;
int g_planSelected=1; // 0 Entry, 1 SL

// All monetary estimates exclude commission and execution slippage.
double TradePrice(double price)
  {
   double tick=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   if(tick<=0) tick=_Point;
   return NormalizeDouble(MathRound(price/tick)*tick,_Digits);
  }

void Card(string name,int x,int y,int w,int h,bool right=false)
  {
   if(ObjectFind(0,name)<0) ObjectCreate(0,name,OBJ_RECTANGLE_LABEL,0,0,0);
   ObjectSetInteger(0,name,OBJPROP_CORNER,right ? CORNER_RIGHT_UPPER : CORNER_LEFT_UPPER);
   ObjectSetInteger(0,name,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,name,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,name,OBJPROP_XSIZE,w);
   ObjectSetInteger(0,name,OBJPROP_YSIZE,h);
   ObjectSetInteger(0,name,OBJPROP_BGCOLOR,C'17,24,39');
   ObjectSetInteger(0,name,OBJPROP_BORDER_TYPE,BORDER_FLAT);
   ObjectSetInteger(0,name,OBJPROP_COLOR,C'100,116,139');
   ObjectSetInteger(0,name,OBJPROP_BACK,false);
   ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,name,OBJPROP_HIDDEN,true);
  }

void CardText(string name,string text,int x,int y,int size,color col,bool right=false,bool bottom=false)
  {
   if(ObjectFind(0,name)<0) ObjectCreate(0,name,OBJ_LABEL,0,0,0);
   ObjectSetInteger(0,name,OBJPROP_CORNER,bottom ? CORNER_LEFT_LOWER : (right ? CORNER_RIGHT_UPPER : CORNER_LEFT_UPPER));
   ObjectSetInteger(0,name,OBJPROP_ANCHOR,bottom ? ANCHOR_LEFT_LOWER : ANCHOR_LEFT_UPPER);
   ObjectSetInteger(0,name,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,name,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,name,OBJPROP_FONTSIZE,size);
   ObjectSetInteger(0,name,OBJPROP_COLOR,col);
   ObjectSetString(0,name,OBJPROP_FONT,"Microsoft YaHei UI Bold");
   ObjectSetString(0,name,OBJPROP_TEXT,text);
   ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,name,OBJPROP_HIDDEN,true);
  }

// Only this helper may change prices during manual movement.
// It commits one direction atomically and leaves the opposite direction untouched.
bool PlanMoveSide(int side,int selected,bool group,double delta)
  {
   if(side<0 || side>1 || selected<0 || selected>1 || !MathIsValidNumber(delta)) return false;
   double entry=g_planEntries[side],stop=g_planStops[side];
   if(group || selected==0) entry=TradePrice(entry+delta);
   if(group || selected==1) stop=TradePrice(stop+delta);
   if(entry<=0 || stop<=0) return false;
   double target=g_planTP[side];
   if(group && g_planTPCustom[side] && target>0)
     {
      target=TradePrice(target+entry-g_planEntries[side]);
      if(target<=0) return false;
     }
   g_planTP[side]=target;
   g_planEntries[side]=entry;
   g_planStops[side]=stop;
   g_planTouched[side]=true;
   return true;
  }

void PlanFreezeDefaults()
  {
   // Once manual editing starts, a later zone recalculation must not move either plan.
   g_planTouched[0]=true;
   g_planTouched[1]=true;
  }

void PlanLoadActive()
  {
   int active=g_planBuy ? 0 : 1;
   g_planEntry=g_planEntries[active];
   g_planSL=g_planStops[active];
  }

// Opening P and pressing 2 must establish exactly the same explicit selection state.
void PlanSetActive(int side)
  {
   if(side<0 || side>1) return;
   g_planDragging=false;
   g_planDragSide=-1;
   g_planDragGroup=false;
   g_planDragSelected=1;
   g_planDragBase=0;
   g_planDragPricePerPixel=0;
   g_planBuy=side==0;
   g_planEntry=g_planEntries[side];
   g_planSL=g_planStops[side];
  }

void PlanSelectSide(int side,string reason)
  {
   PlanMouseRelease();
   PlanFreezeDefaults();
   PlanSetActive(side);
   PlanFields();
   PrintFormat("[Mamba planner] select=%s reason=%s BUY=%.8f/%.8f SELL=%.8f/%.8f",
               side==0 ? "BUY" : "SELL",reason,g_planEntries[0],g_planStops[0],g_planEntries[1],g_planStops[1]);
  }

void PlanMoveTrace(string source,int side,double beforeEntry,double beforeStop)
  {
   int other=1-side;
   PrintFormat("[Mamba planner] %s side=%s otherBefore=%.8f/%.8f otherAfter=%.8f/%.8f active=%.8f/%.8f",
               source,side==0 ? "BUY" : "SELL",beforeEntry,beforeStop,g_planEntries[other],g_planStops[other],
               g_planEntries[side],g_planStops[side]);
  }
void PlanFields()
  {
   // Geometry is rendered from the model in pixel coordinates by PlanRefresh.
  }
bool PlanPriceY(double price,int &y)
  {
   int ignored;
   return ChartTimePriceToXY(0,0,iTime(_Symbol,_Period,0),price,ignored,y);
  }

void PlanPixelBox(string name,int x,int y,int width,int height,color fill,color border)
  {
   if(ObjectFind(0,name)<0) ObjectCreate(0,name,OBJ_RECTANGLE_LABEL,0,0,0);
   ObjectSetInteger(0,name,OBJPROP_CORNER,CORNER_LEFT_UPPER);
   ObjectSetInteger(0,name,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,name,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,name,OBJPROP_XSIZE,width);
   ObjectSetInteger(0,name,OBJPROP_YSIZE,MathMax(1,height));
   ObjectSetInteger(0,name,OBJPROP_BGCOLOR,fill);
   ObjectSetInteger(0,name,OBJPROP_COLOR,border);
   ObjectSetInteger(0,name,OBJPROP_BORDER_TYPE,BORDER_FLAT);
   ObjectSetInteger(0,name,OBJPROP_BACK,false);
   ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,name,OBJPROP_SELECTED,false);
   ObjectSetInteger(0,name,OBJPROP_HIDDEN,true);
   ObjectSetString(0,name,OBJPROP_TOOLTIP,"\n");
  }

// Transparent pixels blend with the actual chart, rather than a guessed background color.
// The native planner and the dual replay canvas use the same geometry and palette.
const color PLAN_RISK=C'239,68,68', PLAN_REWARD=C'34,197,94';
const color PLAN_ENTRY=clrWhite, PLAN_STOP=C'251,146,60', PLAN_TARGET=C'74,222,128';
const int PLAN_RIGHT=65, PLAN_FONT_SIZE=12;
const uchar PLAN_TINT=55;
int PlanBoxWidth(long width) {return (int)MathMax(120,MathMin(300,width*0.30));}
int PlanStroke(bool selected) {return selected ? 3 : 1;}
uchar PlanOutline(bool active) {return (uchar)(active ? 230 : 140);}
int PlanLabelOffset(int i) {return 108-i*26;}

void PlanAlphaBox(int slot,string name,int x,int y,int width,int height,color col,bool active)
  {
   if(ObjectFind(0,name)<0 || g_planZoneCanvas[slot].Width()!=width || g_planZoneCanvas[slot].Height()!=height)
     {
      g_planZoneCanvas[slot].Destroy();
      ObjectDelete(0,name);
      if(!g_planZoneCanvas[slot].CreateBitmapLabel(0,0,name,x,y,width,height,COLOR_FORMAT_ARGB_NORMALIZE)) return;
     }
   ObjectSetInteger(0,name,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,name,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,name,OBJPROP_BACK,false);
   ObjectSetInteger(0,name,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,name,OBJPROP_SELECTED,false);
   ObjectSetInteger(0,name,OBJPROP_HIDDEN,true);
   ObjectSetString(0,name,OBJPROP_TOOLTIP,"\n");
   g_planZoneCanvas[slot].Erase(ColorToARGB(col,PLAN_TINT)); // 22% tint; candles and grid remain visible
   int border=(int)MathMin(PlanStroke(active),MathMin(width,height));
   for(int inset=0;inset<border;inset++)
      g_planZoneCanvas[slot].Rectangle(inset,inset,width-1-inset,height-1-inset,ColorToARGB(col,PlanOutline(active)));
   g_planZoneCanvas[slot].Update(false);
  }

void PlanZone(int slot,string name,int left,int right,double entry,double edge,color col,bool active)
  {
   if(edge<=0 || MathAbs(edge-entry)<_Point/2)
     { g_planZoneCanvas[slot].Destroy(); ObjectsDeleteAll(0,name); return; }
   int enY,edgeY;
   if(!PlanPriceY(entry,enY) || !PlanPriceY(edge,edgeY)) return;
   int chartHeight=(int)ChartGetInteger(0,CHART_HEIGHT_IN_PIXELS,0);
   int top=MathMax(0,MathMin(enY,edgeY)),bottom=MathMin(chartHeight,MathMax(enY,edgeY));
   int height=bottom-top;
   if(height<=0) { g_planZoneCanvas[slot].Destroy(); ObjectsDeleteAll(0,name); return; }
   PlanAlphaBox(slot,name,left,top,right-left,height,col,active);
   ObjectsDeleteAll(0,name+"outline_");
  }

void PlanSegment(string name,int left,int right,double price,color col,bool active,bool editable)
  {
   int y;
   if(PlanPriceY(price,y)) PlanPixelBox(name,left,y,right-left,PlanStroke(active),col,col);
  }
double PlanTarget(int side)
  {
   if(g_planTPCustom[side]) return g_planTP[side];
   double rr=InpPTP ? InpTP3_R : InpManRR;
   bool valid=side==0 ? g_planStops[side]<g_planEntries[side] : g_planStops[side]>g_planEntries[side];
   return valid && rr>0 ? TradePrice(g_planEntries[side]+(side==0 ? 1 : -1)*MathAbs(g_planEntries[side]-g_planStops[side])*rr) : 0;
  }

bool PlanMoveTP(int side,double price)
  {
   price=TradePrice(price);
   if(price<=0 || (side==0 ? price<=g_planEntries[side] : price>=g_planEntries[side])) return false;
   g_planTP[side]=price; g_planTPCustom[side]=true;
   return true;
  }
void PlanDiagram(int i,bool active)
  {
   long width=ChartGetInteger(0,CHART_WIDTH_IN_PIXELS);
   int right=(int)width-PLAN_RIGHT,left=right-PlanBoxWidth(width);
   string p=PFX+"plan_"+(i==0 ? "buy_" : "sell_");
   double entry=g_planEntries[i],stop=g_planStops[i];
   double rr=InpPTP ? InpTP3_R : InpManRR;
   bool valid=i==0 ? stop<entry : stop>entry;
   double target=PlanTarget(i);
   PlanZone(i*2,p+"risk",left,right,entry,stop,PLAN_RISK,active);
   PlanZone(i*2+1,p+"reward",left,right,entry,target,PLAN_REWARD,active);
   PlanSegment(p+"enline",left,right,entry,PLAN_ENTRY,active && (g_planGroup[i] || g_planSelected==0),active);
   PlanSegment(p+"slline",left,right,stop,PLAN_STOP,active && (g_planGroup[i] || g_planSelected==1),active);
   if(target>0) PlanSegment(p+"target",left,right,target,PLAN_TARGET,false,false);
   else ObjectDelete(0,p+"target");
   ObjectSetInteger(0,p+"target",OBJPROP_SELECTABLE,false);
   ObjectDelete(0,p+"title");
  }

void PlanOpen()
  {
   if(!PlanAvailable()) return;
   PlanEnsure();
   if(g_planEntries[0]<=0 || g_planEntries[1]<=0)
     { GuardMessage("P 暫無報價與 K 棒資料，請等圖表載入",clrTomato); return; }
   if(!g_planMouseOwned)
     {
      g_planSavedMouseMove=(bool)ChartGetInteger(0,CHART_EVENT_MOUSE_MOVE);
      g_planMouseOwned=true;
     }
   ChartSetInteger(0,CHART_EVENT_MOUSE_MOVE,true);
   g_planLeftDown=false;
   // Finish layout and both defaults before accepting the first input.
   ChartRedraw();
   PlanFreezeDefaults();
   // Pixel-based previews do not need to change chart scale or right margin.
   // Keep the user's viewport identical through P, B/S completion and cancellation.
   g_planMode=true;
   // Create both objects before applying the same selection transition as the 2 key.
   PlanRefresh();
   ChartRedraw();
   PlanSelectSide(g_planBuy ? 0 : 1,"P-open");
   PlanRefresh();
   ChartRedraw();
  }
// Round DOWN to the broker's volume step. Never round up to minimum volume.
// Smallest whole-number volume that is also a multiple of the broker's lot step.
// Examples: 0.01 -> 1 lot, 0.3 -> 3 lots, 2.5 -> 5 lots.
double IntegerLotUnit(double step)
  {
   if(!MathIsValidNumber(step) || step<=0) return 0;
   long scaled=(long)MathRound(step*100000000.0);
   if(scaled<=0) return 0;
   long a=scaled,b=100000000;
   while(b!=0) { long remainder=a%b; a=b; b=remainder; }
   return (double)(scaled/a);
  }
bool RiskLots(bool buy,double entry,double stop,double budget,double &lots,double &loss,string &why,string symbol="")
  {
   if(symbol=="") symbol=_Symbol;
   lots=0; loss=0; why="";
   if(!MathIsValidNumber(entry) || !MathIsValidNumber(stop) || !MathIsValidNumber(budget) ||
      entry<=0 || stop<=0 || budget<=0 || (buy ? stop>=entry : stop<=entry))
     { why="Entry / SL / risk 無效"; return false; }
   double minVol=SymbolInfoDouble(symbol,SYMBOL_VOLUME_MIN);
   double maxVol=SymbolInfoDouble(symbol,SYMBOL_VOLUME_MAX);
   double step=SymbolInfoDouble(symbol,SYMBOL_VOLUME_STEP);
   double unit=IntegerLotUnit(step);
   if(!MathIsValidNumber(minVol) || !MathIsValidNumber(maxVol) || minVol<=0 || maxVol<minVol || unit<=0)
     { why="券商手數單位無效"; return false; }
   // Search whole broker-valid volumes using their actual calculated SL loss.
   // Scaling a rounded minimum-volume result can underestimate the final risk.
   long low=(long)MathCeil(minVol/unit),high=(long)MathFloor(maxVol/unit);
   long best=0;
   double bestLoss=0;
   ENUM_ORDER_TYPE side=buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   while(low<=high)
     {
      long count=low+(high-low)/2;
      double candidate=count*unit,calculated=0;
      if(!OrderCalcProfit(side,symbol,candidate,entry,stop,calculated) ||
         !MathIsValidNumber(calculated) || calculated>=0)
        { why="無法計算 SL 金額"; return false; }
      double candidateLoss=-calculated;
      if(candidateLoss<=budget)
        { best=count; bestLoss=candidateLoss; low=count+1; }
      else high=count-1;
     }
   if(best==0) { why="預算不足以使用整數手數"; return false; }
   lots=best*unit; loss=bestLoss;
   return true;
  }

double PlanPipSize(string symbol="",bool nas=false)
  {
   if(InpPlanPipSize>0) return InpPlanPipSize;
   if(symbol=="") { symbol=_Symbol; nas=g_isNas; }
   string upper=symbol;
   StringToUpper(upper);
   if(nas || StringFind(upper,"US30")>=0 || StringFind(upper,"DJ30")>=0 || StringFind(upper,"DOW")>=0) return 1.0;
   int digits=(int)SymbolInfoInteger(symbol,SYMBOL_DIGITS);
   double point=SymbolInfoDouble(symbol,SYMBOL_POINT);
   return (digits==3 || digits==5) ? 10*point : point;
  }

// Default placement is allowed only before a planning session starts.
// Subsequent redraws/ticks must never rewrite either initialized position.
void PlanApplyDefault(int side,double entry,double stop,bool refresh)
  {
   if(side<0 || side>1 || entry<=0 || stop<=0) return;
   if(g_planEntries[side]>0 && (!refresh || g_planTouched[side])) return;
   g_planEntries[side]=TradePrice(entry);
   g_planStops[side]=TradePrice(stop);
  }
void PlanEnsure()
  {
   MqlTick quote;
   // A preview can be built before quotes resume. Market orders still require a live quote.
   bool haveQuote=SymbolInfoTick(_Symbol,quote) && quote.ask>0 && quote.bid>0;
   double fallback=haveQuote ? 0 : iClose(_Symbol,_Period,0);
   double ask=haveQuote ? quote.ask : fallback, bid=haveQuote ? quote.bid : fallback;
   double dist=InpManSL>0 ? InpManSL : (g_isNas ? 20 : 50);
   double tick=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   if(tick<=0) tick=_Point;
   for(int i=0;i<2;i++)
     {
      if(g_planSeedTop[i]>g_planSeedBot[i] && g_planSeedBot[i]>0)
         PlanApplyDefault(i,i==0 ? g_planSeedTop[i] : g_planSeedBot[i],
                          i==0 ? g_planSeedBot[i]-tick : g_planSeedTop[i]+tick,!g_planMode);
      else
        {
         if(ask<=0 || bid<=0) continue;
         double entry=i==0 ? ask+dist/2.0 : bid-dist/2.0;
         PlanApplyDefault(i,entry,entry+(i==0 ? -dist : dist),!g_planMode);
        }
     }
   int active=g_planBuy ? 0 : 1;
   g_planEntry=g_planEntries[active];
   g_planSL=g_planStops[active];
   g_planRisk=InpRiskMoney;
  }

void PlanResetDefaults()
  {
   ArrayInitialize(g_planEntries,0); ArrayInitialize(g_planStops,0);
   ArrayInitialize(g_planTP,0); ArrayInitialize(g_planTPCustom,false);
   ArrayInitialize(g_planTouched,false); ArrayInitialize(g_planGroup,false);
   g_planBuy=true; g_planSelected=1;
   g_planEntry=0; g_planSL=0; g_planRisk=InpRiskMoney;
   g_planLeftDown=false; g_planMouseObject="";
  }

void PlanClear()
  {
   for(int i=0;i<4;i++) if(g_planZoneCanvas[i].Width()>0) g_planZoneCanvas[i].Destroy();
   if(ObjectFind(0,PFX+"plan_buy_status")>=0 || ObjectFind(0,PFX+"plan_buy_enline")>=0)
      ObjectsDeleteAll(0,PFX+"plan_");
  }

double PlanSpread(string symbol)
  {
   MqlTick quote;
   return InpSpreadStops && SymbolInfoTick(symbol,quote) && quote.ask>quote.bid && quote.bid>0 ? quote.ask-quote.bid : 0;
  }

string PlanCaption(string symbol,bool nas,bool buy,bool active,double entry,double stop,double spread,
                   double budget,color &ink,string &why)
  {
   double lots,loss,riskEntry,riskStop;
   SpreadPreviewLevels(buy,entry,stop,spread,riskEntry,riskStop);
   bool valid=RiskLots(buy,riskEntry,riskStop,budget,lots,loss,why,symbol);
   if(valid) { double baseLots=lots; valid=DayScaleLots(baseLots,true,lots,why); }
   if(InpBacktestMode) { lots=InpBacktestLots; valid=true; why=""; }
   ink=valid ? (active ? C'250,204,21' : clrWhite) : C'255,105,120';
   string text=(active ? "> " : "  ")+(buy ? "▲" : "▼")+StringFormat("  SL %.1f pips  |  ",MathAbs(entry-stop)/PlanPipSize(symbol,nas));
   return text+(valid ? DoubleToString(lots,InpBacktestMode ? 2 : 0)+" lots" : why);
  }

void PlanRefresh()
  {
   if(!PlanAvailable() || !g_planMode) { PlanClear(); return; }
   PlanEnsure();
   if(g_planEntry<=0) return;
   double spread=PlanSpread(_Symbol);
   for(int i=0;i<2;i++)
     {
      bool buy=i==0,active=buy==g_planBuy;
      string side=buy ? "buy_" : "sell_";
      string p=PFX+"plan_"+side;
      PlanDiagram(i,active);
      color ink;
      string why;
      string text=PlanCaption(_Symbol,g_isNas,buy,active,g_planEntries[i],g_planStops[i],spread,g_planRisk,ink,why);
      CardText(p+"status",text,10,PlanLabelOffset(i),PLAN_FONT_SIZE,ink,false,true);
      ObjectSetString(0,p+"status",OBJPROP_TOOLTIP,why=="" ? "\n" : why);
     }
  }

void PlanMouseScroll(bool hold)
  {
   if(hold && !g_planScrollOwned)
     {
      g_planSavedScroll=(bool)ChartGetInteger(0,CHART_MOUSE_SCROLL);
      g_planScrollOwned=true;
      ChartSetInteger(0,CHART_MOUSE_SCROLL,false);
     }
   else if(!hold && g_planScrollOwned)
     {
      ChartSetInteger(0,CHART_MOUSE_SCROLL,g_planSavedScroll);
      g_planScrollOwned=false;
     }
  }

// Returns line (Entry=0, SL=1) or body (2); line hit area is widened to 10 pixels.
bool PlanMouseHit(int x,int y,int &side,int &part)
  {
   long width=ChartGetInteger(0,CHART_WIDTH_IN_PIXELS);
   int total=(int)MathMax(120,MathMin(300,width*0.30));
   int x1=(int)width-65-total,x2=x1+total;
   if(x<x1-10 || x>x2+10) return false;
   int active=g_planBuy ? 0 : 1;
   int nearest=11,body=-1;
   // Compare both sides before falling back to a filled body.
   for(int k=0;k<2;k++)
     {
      int i=k==0 ? active : 1-active;
      int enY,slY,targetY;
      if(!PlanPriceY(g_planEntries[i],enY) || !PlanPriceY(g_planStops[i],slY)) continue;
      int enDist=(int)MathAbs(y-enY),slDist=(int)MathAbs(y-slY);
      int distance=MathMin(enDist,slDist),line=enDist<=slDist ? 0 : 1;
      int top=MathMin(enY,slY),bottom=MathMax(enY,slY);
      double target=PlanTarget(i);
      if(target>0 && PlanPriceY(target,targetY))
        {
         int tpDist=(int)MathAbs(y-targetY);
         if(tpDist<distance) { distance=tpDist; line=3; }
         top=MathMin(top,targetY); bottom=MathMax(bottom,targetY);
        }
      if(distance<nearest) { nearest=distance; side=i; part=line; }
      if(body<0 && y>=top && y<=bottom && x>=x1 && x<=x2) body=i;
     }
   if(nearest<=10) return true;
   if(body>=0) { side=body; part=2; return true; }
   return false;
  }

void PlanMouseRelease(string keep="")
  {
   g_planMouseObject="";
   g_planDragging=false;
   g_planDragSide=-1;
   PlanMouseScroll(false);
  }

bool PlanMouseMove(int x,int y,const string flags,bool allowStart=false)
  {
   bool down=(StringToInteger(flags)&1)!=0;
   int side=-1,part=-1;
   bool hit=PlanMouseHit(x,y,side,part);
   if(allowStart && down && hit)
     {
      // Lock one direction and the chart's price scale for this gesture.
      int window=0;
      datetime t;
      double p0,p1;
      int height=(int)ChartGetInteger(0,CHART_HEIGHT_IN_PIXELS,0);
      int probe=y+16<height ? y+16 : y-16;
      if(probe!=y && ChartXYToTimePrice(0,x,y,window,t,p0) && window==0 &&
         ChartXYToTimePrice(0,x,probe,window,t,p1) && window==0)
        {
         g_planBuy=side==0;
         PlanLoadActive();
         PlanFreezeDefaults();
         g_planDragSide=side;
         g_planDragOtherEntry=g_planEntries[1-side]; g_planDragOtherStop=g_planStops[1-side];
         g_planDragSelected=part==3 ? 2 : (part==0 ? 0 : 1);
         g_planDragGroup=part!=3 && (part==2 || g_planGroup[side]);
         if(part!=3) g_planSelected=g_planDragSelected;
         g_planDragBase=part==3 ? PlanTarget(side) : (g_planDragSelected==0 ? g_planEntries[side] : g_planStops[side]);
         g_planDragY=y;
         g_planDragPricePerPixel=(p0-p1)/(probe-y);
         g_planDragging=g_planDragPricePerPixel>0;
         MarkActive();
        }
     }
   if(g_planDragging)
     {
      int dragSide=g_planDragSide;
      double target=TradePrice(g_planDragBase+(g_planDragY-y)*g_planDragPricePerPixel);
      double current=g_planDragSelected==0 ? g_planEntries[dragSide] : g_planStops[dragSide];
      if(g_planDragSelected==2)
        { if(MathAbs(target-PlanTarget(dragSide))>_Point/2) PlanMoveTP(dragSide,target); }
      else PlanMoveSide(dragSide,g_planDragSelected,g_planDragGroup,target-current);
      PlanLoadActive();
      PlanFields(); PlanRefresh(); ChartRedraw();
     }
   bool handled=g_planDragging || hit;
   if(!down && g_planDragging)
     {
      PlanMoveTrace("mouse-release",g_planDragSide,g_planDragOtherEntry,g_planDragOtherStop);
      g_planDragging=false;
      g_planDragSide=-1;
      ChartRedraw();
     }
   // Disable chart panning on hover, before the initial button press can pan the chart.
   PlanMouseScroll(hit || g_planDragging);
   g_planLeftDown=down;
   return handled;
  }

bool PlanEvent(int id,const long &lparam,const double &dparam,const string &name)
  {
   if(!PlanAvailable() || !g_planMode) return false;
   // Mouse movement is dispatched exclusively by DragMouseEvent.
   if(id==CHARTEVENT_OBJECT_CLICK)
     {
      if(name==PFX+"plan_buy_status" || name==PFX+"plan_sell_status")
        {
         PlanMouseRelease();
         g_planBuy=name==PFX+"plan_buy_status";
         PlanLoadActive(); PlanFreezeDefaults(); PlanRefresh(); ChartRedraw();
         return true;
        }
     }
   return false;
  }
bool PlanKey(int key,bool repeat)
  {
   if(!PlanAvailable())
     {
      if(key!='P') return false;
      if(!repeat) GuardMessage("請先開啟固定資金風險才能使用 P",clrTomato);
      return true;
     }
   if(key=='P')
     {
      if(!repeat)
        {
         if(g_planMode) PlanCancel(); else PlanOpen();
         PlanRefresh(); ChartRedraw();
        }
      return true;
     }
   if(!g_planMode) return false;
   if(key=='1' || key=='2' || key=='3' || key==38 || key==40) PlanMouseRelease();
   if(key=='1')
     { if(!repeat) { g_planGroup[g_planBuy ? 0 : 1]=false; g_planSelected=1-g_planSelected; } }
   else if(key=='3')
     { if(!repeat) { PlanFreezeDefaults(); int active=g_planBuy ? 0 : 1; g_planGroup[active]=!g_planGroup[active]; } }
   else if(key=='2')
     {
      if(!repeat)
        {
         PlanSelectSide(g_planBuy ? 1 : 0,"key-2");
        }
     }
   else if(key==38 || key==40)
     {
      double step=InpNudge>0 ? InpNudge : (g_isNas ? 2 : 5);
      double tick=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
      step=MathMax(step,tick);
      int active=g_planBuy ? 0 : 1;
      double from=g_planSelected==0 ? g_planEntries[active] : g_planStops[active];
      double price=TradePrice(from+(key==38 ? step : -step));
      PlanFreezeDefaults();
      double otherEntry=g_planEntries[1-active],otherStop=g_planStops[1-active];
      PlanMoveSide(active,g_planSelected,g_planGroup[active],price-from);
      PlanMoveTrace("key-move",active,otherEntry,otherStop);
      PlanLoadActive();     }
   else return false;
   PlanFields(); PlanRefresh(); ChartRedraw();
   return true;
  }

void PlanCancel()
  {
   PlanEntryClose();
   PlanMouseRelease();
   g_tvPlanSession=false;
   g_planMode=false;
   if(g_planMouseOwned)
     {
      ChartSetInteger(0,CHART_EVENT_MOUSE_MOVE,g_planSavedMouseMove);
      g_planMouseOwned=false;
     }
   PlanClear();
   ChartRedraw();
  }
// Keep initial R across SL moves and EA restarts. Position identifiers survive netting ticket changes.
double InitialRisk(double entry,double stop)
  {
   string key="MV9_R_"+(string)AccountInfoInteger(ACCOUNT_LOGIN)+"_"+(string)PositionGetInteger(POSITION_IDENTIFIER);
   if(GlobalVariableCheck(key)) return GlobalVariableGet(key);
   double risk=stop>0 ? MathAbs(entry-stop) : 0;
   if(risk>0) GlobalVariableSet(key,risk);
   return risk;
  }

void CaptureInitialRisks()
  {
   for(int i=PositionsTotal()-1;i>=0;i--)
     {
      if(PositionGetSymbol(i)!=_Symbol) continue;
      long magic=PositionGetInteger(POSITION_MAGIC);
      if(magic!=InpMagic && magic!=InpMagic+1) continue;
      InitialRisk(PositionGetDouble(POSITION_PRICE_OPEN),PositionGetDouble(POSITION_SL));
     }
  }
