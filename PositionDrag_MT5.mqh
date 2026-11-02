// Direct SL/TP dragging for existing EA positions. Preview during the gesture;
// submit exactly one modification on mouse release, preserving the other current level.
bool g_liveMouseOwned=false,g_liveSavedMouseMove=false;
bool g_liveDragging=false,g_liveLeftDown=false,g_liveDragSL=true;
ulong g_liveDragTicket=0;
string g_liveDragName="";
int g_liveDragY=0;
double g_liveDragBase=0,g_liveDragScale=0,g_liveDragPreview=0;

void LiveDragInit()
  {
   if(!InpDragLines) return;
   g_liveSavedMouseMove=(bool)ChartGetInteger(0,CHART_EVENT_MOUSE_MOVE);
   g_liveMouseOwned=true;
   ChartSetInteger(0,CHART_EVENT_MOUSE_MOVE,true);
  }

void LiveDragCancel()
  {
   bool was=g_liveDragging;
   g_liveDragging=false; g_liveDragTicket=0; g_liveDragName="";
   PlanMouseScroll(false);
   if(was) { SyncLines(); ChartRedraw(); }
  }

void LiveDragDeinit()
  {
   LiveDragCancel();
   if(g_liveMouseOwned)
     { ChartSetInteger(0,CHART_EVENT_MOUSE_MOVE,g_liveSavedMouseMove); g_liveMouseOwned=false; }
  }

bool LiveDragHit(int x,int y,ulong &ticket,bool &isSL,double &level)
  {
   int width=(int)ChartGetInteger(0,CHART_WIDTH_IN_PIXELS);
   int height=(int)ChartGetInteger(0,CHART_HEIGHT_IN_PIXELS,0);
   if(x<0 || x>width-60 || y<0 || y>=height) return false;
   if(x>=width-390 && y>=24 && y<=106) return false; // position information card
   datetime time=iTime(_Symbol,_Period,0);
   int best=11;
   ticket=0;
   for(int i=PositionsTotal()-1;i>=0;i--)
     {
      if(PositionGetSymbol(i)!=_Symbol) continue;
      long magic=PositionGetInteger(POSITION_MAGIC);
      if(magic!=InpMagic && magic!=InpMagic+1) continue;
      ulong current=(ulong)PositionGetInteger(POSITION_TICKET);
      for(int k=0;k<2;k++)
        {
         double price=PositionGetDouble(k==0 ? POSITION_SL : POSITION_TP);
         int ignored,py;
         if(price<=0 || !ChartTimePriceToXY(0,0,time,price,ignored,py)) continue;
         int distance=(int)MathAbs(y-py);
         if(distance<best || (distance==best && current>ticket))
           { best=distance; ticket=current; isSL=k==0; level=price; }
        }
     }
   return ticket!=0 && best<=10;
  }

void LiveDragCommit()
  {
   ulong ticket=g_liveDragTicket;
   bool isSL=g_liveDragSL;
   double price=TradePrice(g_liveDragPreview),original=g_liveDragBase;
   g_liveDragging=false; g_liveDragName=""; g_liveDragTicket=0;
   if(!PositionSelectByTicket(ticket))
     { GuardMessage("持倉已結束，取消調整",clrTomato); return; }
   double sl=PositionGetDouble(POSITION_SL),tp=PositionGetDouble(POSITION_TP);
   double tick=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   if(tick<=0) tick=_Point;
   // Do not overwrite an automatic breakeven or a change from another terminal.
   if(MathAbs((isSL ? sl : tp)-original)>tick/2)
     { GuardMessage("此價位已更新，請重新拖曳",clrTomato); SyncLines(); return; }
   if(MathAbs(price-original)<tick/2) { SyncLines(); return; }
   MqlTick quote;
   if(!SymbolInfoTick(_Symbol,quote)) { SyncLines(); return; }
   bool buy=PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY;
   double distance=MathMax(SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL),SymbolInfoInteger(_Symbol,SYMBOL_TRADE_FREEZE_LEVEL))*_Point;
   bool valid=price>0 && (isSL ? (buy ? price<quote.bid && quote.bid-price>=distance : price>quote.ask && price-quote.ask>=distance) :
                                               (buy ? price>quote.bid && price-quote.bid>=distance : price<quote.ask && quote.ask-price>=distance));
   if(!valid)
     { GuardMessage("SL / TP 方向錯誤或距現價太近，已還原",clrTomato); SyncLines(); return; }
   CTrade trade;
   bool sent=trade.PositionModify(ticket,isSL ? price : sl,isSL ? tp : price);
   uint code=trade.ResultRetcode();
   if(!sent || (code!=TRADE_RETCODE_DONE && code!=TRADE_RETCODE_NO_CHANGES))
      GuardMessage("調整失敗："+trade.ResultRetcodeDescription(),clrTomato);
   else GuardMessage((isSL ? "SL " : "TP ")+DoubleToString(price,_Digits),clrSpringGreen);
   SyncLines(); ShowRR(); ChartRedraw();
  }

bool LiveDragEvent(int id,long xarg,double yarg,string flags,bool allowStart=false)
  {
   if(!InpDragLines || id!=CHARTEVENT_MOUSE_MOVE) return false;
   int x=(int)xarg,y=(int)yarg;
   bool down=(StringToInteger(flags)&1)!=0;
   ulong ticket=0;
   bool isSL=true;
   double level=0;
   bool hit=LiveDragHit(x,y,ticket,isSL,level);
   if(allowStart && down && hit && !g_planDragging)
     {
      int window=0;
      datetime time;
      double p0,p1;
      int height=(int)ChartGetInteger(0,CHART_HEIGHT_IN_PIXELS,0);
      int probe=y+16<height ? y+16 : y-16;
      if(ChartXYToTimePrice(0,x,y,window,time,p0) && window==0 &&
         ChartXYToTimePrice(0,x,probe,window,time,p1) && window==0)
        {
         g_liveDragScale=(p0-p1)/(probe-y);
         if(g_liveDragScale>0)
           {
            PlanMouseRelease();
            g_liveDragging=true; g_liveDragTicket=ticket; g_liveDragSL=isSL;
            g_liveDragY=y; g_liveDragBase=level; g_liveDragPreview=level;
            g_liveDragName=PFX+"lv_"+(string)ticket+(isSL ? "_sl" : "_tp");
            MarkActive();
           }
        }
     }
   bool handled=g_liveDragging || hit;
   if(g_liveDragging)
     {
      double price=TradePrice(g_liveDragBase+(g_liveDragY-y)*g_liveDragScale);
      if(price>0) g_liveDragPreview=price;
      ObjectSetDouble(0,g_liveDragName,OBJPROP_PRICE,g_liveDragPreview);
      ChartRedraw();
      if(!down)
        { LiveDragCommit(); g_planLeftDown=false; }
     }
   PlanMouseScroll(hit || g_liveDragging);
   g_liveLeftDown=down;
   return handled;
  }
