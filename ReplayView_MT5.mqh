#include "ReplayFeed_MT5.mqh"
#include "ReplayPlan_MT5.mqh"
// Accessors for code included before the dual replay (price tape, breakout simulation).
string ReplayPeerSymbol() { return replayActive ? InpReplayPeer : ""; }
bool ReplayPlanLevels(int pane,int d,double &entry,double &sl,double &tp,bool &custom)
  {
   entry=0; sl=0; tp=0; custom=false;
   if(!replayActive || pane<0 || pane>1 || d<0 || d>1) return false;
   ReplayLevels p=planners[pane].levels[d];
   if(p.entry<=0 || p.sl<=0) return false;
   entry=p.entry; sl=p.sl; tp=p.tp; custom=p.customTP;
   return true;
  }
// Dual visual tester only. Each command is bound to the visible plan and expires.
string ReplaySubmit(int side,int d,double expectedSL)
  {
   if(!replayActive || !InpKeys || !InpBacktestMode || !MQLInfoInteger(MQL_TESTER) ||
      !MQLInfoInteger(MQL_VISUAL_MODE) || side<0 || side>1 || d<0 || d>1) return "Disabled";
   string s=side==0?_Symbol:InpReplayPeer;
   ReplayLevels p=planners[side].levels[d];
   if(!planners[side].shown || planners[side].symbol!=s || p.entry<=0 || p.sl<=0 ||
      MathAbs(expectedSL-p.sl)>planners[side].tick/2) return "Check P / SL";
   MqlTick q;
   if(!SymbolInfoTick(s,q) || q.bid<=0 || q.ask<q.bid || q.time>TimeCurrent() ||
      TimeCurrent()-q.time>=PeriodSeconds()) return "No current quote";
   bool buy=d==0;
   double px=buy?q.ask:q.bid, sl=p.sl, tp=planners[side].Target(d,px,sl);
   double gap=SymbolInfoInteger(s,SYMBOL_TRADE_STOPS_LEVEL)*SymbolInfoDouble(s,SYMBOL_POINT);
   if(tp<=0 || (buy ? sl>=q.bid || q.bid-sl<gap || tp<=px || tp-q.bid<gap :
                      sl<=q.ask || sl-q.ask<gap || tp>=px || q.ask-tp<gap)) return "Invalid SL / TP";
   double lots=side==0?InpBacktestLots:InpPeerLots;
   double step=SymbolInfoDouble(s,SYMBOL_VOLUME_STEP);
   if(step<=0 || lots<SymbolInfoDouble(s,SYMBOL_VOLUME_MIN) || lots>SymbolInfoDouble(s,SYMBOL_VOLUME_MAX) ||
      MathAbs(lots/step-MathRound(lots/step))>1e-7) return "Invalid lots";
   int count=0;
   for(int i=PositionsTotal()-1;i>=0;i--) if(PositionGetSymbol(i)==s) count++;
   if(count>0 && (AccountInfoInteger(ACCOUNT_MARGIN_MODE)!=ACCOUNT_MARGIN_MODE_RETAIL_HEDGING ||
      (InpManMaxPos>0 && count>=InpManMaxPos))) return "Position limit";
   if(!DailyLockAllow(buy) || !GuardAllow(buy,side==1)) return "Order blocked";
   CTrade order;
   order.SetExpertMagicNumber(InpMagic+1+side);
   order.SetTypeFillingBySymbol(s);
   if(!order.PositionOpen(s,buy?ORDER_TYPE_BUY:ORDER_TYPE_SELL,lots,px,sl,tp,"Replay P") ||
      (order.ResultRetcode()!=TRADE_RETCODE_DONE && order.ResultRetcode()!=TRADE_RETCODE_DONE_PARTIAL))
      return order.ResultRetcodeDescription();
   planners[side].Hide();
   ulong deal=order.ResultDeal();
   if(deal && HistoryDealSelect(deal))
     {
      long id=HistoryDealGetInteger(deal,DEAL_POSITION_ID);
      for(int i=PositionsTotal()-1;i>=0;i--)
        {
         ulong ticket=PositionGetTicket(i);
         if(!ticket || PositionGetInteger(POSITION_IDENTIFIER)!=id || PositionGetString(POSITION_SYMBOL)!=s) continue;
         double filled=PositionGetDouble(POSITION_PRICE_OPEN);
         double exact=planners[side].Target(d,filled,sl);
         if(MathAbs(tp-exact)>planners[side].tick/2 &&
            (!order.PositionModify(ticket,sl,exact) || order.ResultRetcode()!=TRADE_RETCODE_DONE))
            return "Filled - check TP";
         return StringFormat("%s 1R %.2f TP %.2f",buy?"B":"S",MathAbs(filled-sl),exact);
        }
     }
   return "Filled - check position";
  }

void ReplayReadOrder(int side)
  {
   string path="TN-replay-"+feeds[side].symbol+".key";
   if(!FileIsExist(path,FILE_COMMON)) return;
   int f=FileOpen(path,FILE_READ|FILE_COMMON|FILE_ANSI|FILE_TXT);
   if(f==INVALID_HANDLE) return;
   string line=FileReadString(f);
   FileClose(f);
   if(!FileDelete(path,FILE_COMMON)) return;
   string v[];
   if(StringSplit(line,'|',v)!=7 || v[0]!="K1" || v[1]!=feeds[side].session ||
      v[2]!=feeds[side].version || v[3]!=planners[side].epoch || (v[4]!="B" && v[4]!="S")) return;
   replayFocus=side;
   ulong at=(ulong)StringToInteger(v[6]),now=GetTickCount64();
   replayMsg=now<at || now-at>1500 ? "Expired - press again" :
             ReplaySubmit(side,v[4]=="B"?0:1,StringToDouble(v[5]));
   Print("Replay ",feeds[side].symbol," ",replayMsg);
  }

bool replayWasVisible,replayTimeAxis,replayPriceAxis;
void ReplayRestore()
  {
   if(!replayActive) return;
   ChartSetInteger(0,CHART_SHOW,replayWasVisible);
   ChartSetInteger(0,CHART_SHOW_PRICE_SCALE,replayPriceAxis);
   ChartSetInteger(0,CHART_SHOW_DATE_SCALE,replayTimeAxis);
  }
void ReplayStart()
  {
   if(!replayActive) return;
   replayWasVisible=(bool)ChartGetInteger(0,CHART_SHOW);
   replayTimeAxis=(bool)ChartGetInteger(0,CHART_SHOW_DATE_SCALE);
   replayPriceAxis=(bool)ChartGetInteger(0,CHART_SHOW_PRICE_SCALE);
   ReplayPeer::Init();
   if(!tvEnabled) tvSession=(string)ChartID()+"-"+(string)GetMicrosecondCount();
   feeds[0].Init(_Symbol); feeds[1].Init(InpReplayPeer);
   for(int i=0;i<2;i++) planners[i].Init(feeds[i]);
  }
struct ReplayAxis
  {
   int x,r,y,b,step,sec,dec;
   double high,scale;
   datetime end;
   int X(datetime t){return r-8*step+(int)MathRound((double)(t-end)*step/sec);}
   int Y(double p){return y+(int)MathRound((high-p)*scale);}
   void Level(double price,string label,uint c)
     {
      int py=Y(price);
      if(price<=0 || py<y || py>b) return;
      for(int k=x;k<r-4;k+=8) replayView.LineHorizontal(k,k+4,py,c);
      replayView.TextOut(x+6,MathMax(y,py-14),label+" "+DoubleToString(price,dec),c);
     }
   void Box(datetime a,datetime z,double hi,double lo,color col,string label)
     {
      int l=MathMax(x,X(a)),right=MathMin(r,X(z)),t=MathMax(y,Y(hi)),bottom=MathMin(b,Y(lo));
      if(l>=right || t>bottom) return;
      uint c=ColorToARGB(col);
      replayView.FillRectangle(l,t,right,bottom,0xFF000000|((c>>2)&0x003F3F3F));
      replayView.Rectangle(l,t,right,bottom,c);
      if(label!="" && right-l>150) replayView.TextOut(right-4,(t+bottom)/2,label,c,TA_RIGHT|TA_VCENTER);
     }
   void Zones(string &items[],bool peer)
     {
      for(int j=0;j<ArraySize(items);j++)
        {
         string n=items[j];
         if(peer)
           {
            string v[];
            if(StringSplit(n,'|',v)>=5)
               Box((datetime)StringToInteger(v[0]),end+3*sec,StringToDouble(v[1]),StringToDouble(v[2]),(color)StringToInteger(v[3]),v[4]);
           }
         else
           {
            string id=n+"b";
            Box((datetime)ObjectGetInteger(0,id,OBJPROP_TIME,0),end+3*sec,ObjectGetDouble(0,id,OBJPROP_PRICE,0),
                ObjectGetDouble(0,id,OBJPROP_PRICE,1),(color)ObjectGetInteger(0,id,OBJPROP_COLOR),ObjectGetString(0,n+"t",OBJPROP_TEXT));
           }
        }
     }
   void DNA(ReplayFeed &feed,ReplayPlanner &plan,bool publish,int right)
     {
      string map=feed.session+"|"+feed.version+"|"+(string)replayW+"|"+(string)replayH+"\r\n";
      if(publish) map+=plan.Handles(right-PlanBoxWidth(replayW/2),right,y,b,high,scale);
      for(int i=0;i<ArraySize(feed.rows);i++)
        {
         ReplayShape item=feed.rows[i];
         if(item.kind!="rectangle") continue;
         datetime z=item.edited?end+item.b:MathMax(item.b,end+3*sec);
         double hi=MathMax(item.p,item.q),lo=MathMin(item.p,item.q);
         Box(item.a,z,hi,lo,InpCol3,"TV "+DoubleToString(lo,dec)+" - "+DoubleToString(hi,dec));
         if(publish && Y(hi)<=b && Y(lo)>=y && X(z)>x && X(item.a)<r)
            map+=item.id+"|"+(string)X(item.a)+"|"+(string)Y(hi)+"|"+(string)X(z)+"|"+(string)Y(lo)+"|"+
                 (string)(long)item.a+"|"+(string)(long)z+"|"+DoubleToString(hi,10)+"|"+DoubleToString(lo,10)+"|"+
                 DoubleToString((double)sec/step,6)+"|"+DoubleToString(-1.0/scale,12)+"\r\n";
        }
      if(publish && map!=feed.layout && feed.Publish("TN-zone-"+feed.symbol+".layout",map+"END")) feed.layout=map;
     }
  };

void ReplayCard(int left,bool peer,int width)
  {
   if(!InpDayShow) return;
   string keys[4]={"OBTR","DAY","DAY RISK","LOCAL"};
   int x=left+12,w=MathMin(335,width-25);
   replayView.FontSet("Microsoft YaHei UI Bold",17);
   for(int j=0;j<(InpLocalShow?4:3);j++)
     {
      string id=PFX+"dv"+(string)j;
      string val=peer?ReplayPeer::cells[j]:ObjectGetString(0,id+"_tx",OBJPROP_TEXT);
      color bg=peer?ReplayPeer::backgrounds[j]:(color)ObjectGetInteger(0,id+"_bg",OBJPROP_BGCOLOR);
      color ink=peer?ReplayPeer::inks[j]:(color)ObjectGetInteger(0,id+"_tx",OBJPROP_COLOR);
      int y=89+j*26;
      replayView.FillRectangle(x,y,x+89,y+23,0xFF1E222D);
      replayView.FillRectangle(x+90,y,x+w,y+23,val==""?0xFF383838:ColorToARGB(bg));
      replayView.Rectangle(x,y,x+w,y+23,0xFF434651);
      replayView.TextOut(x+8,y+3,keys[j],0xFFD5D9E5);
      replayView.TextOut(x+98,y+3,val==""?"N/A":val,val==""?0xFFFFFFFF:ColorToARGB(ink));
     }
   replayView.FontSet("Segoe UI",13);
  }

MqlTick replayPrev;
double replayRate=0;
int replayDirection=0;
// The canvas covers the chart, so the live speed overlay is hidden here; the newest candle
// takes the same colour by the same strict threshold while its latest tick is fast.
int ReplaySpeedHighlight(bool current,double speed,int direction)
  {
   if(!current || !InpSpeedShow || speed==EMPTY_VALUE) return 0;
   return SpeedHighlightDirection(speed,InpSpeedThr,direction);
  }
void ReplayPane(int side,int width,datetime end)
  {
   bool peer=side==1;
   string s=peer?InpReplayPeer:_Symbol;
   int left=side*width;
   ReplayAxis ax;
   ax.x=left+5; ax.r=left+width-61; ax.y=52;
   bool publish=feeds[side].Poll(end);
   if(tvEnabled) planners[side].Import(feeds[side]);
   if(planners[side].PollDrag(feeds[side])) {replayFocus=side; publish=true;}
   ax.b=replayH-52;
   ax.step=ReplayBarStep(ax.r-ax.x,replayZoom);
   ax.end=end; ax.sec=PeriodSeconds(); ax.dec=(int)SymbolInfoInteger(s,SYMBOL_DIGITS);
   int bars=(ax.r-ax.x)/ax.step-8;
   datetime start=end-(bars-1)*ax.sec;
   MqlRates rates[];
   int n=CopyRates(s,_Period,start,TimeCurrent(),rates);
   replayView.FontSet("Segoe UI",14);
   replayView.FillRectangle(left,0,left+width-2,24,side!=replayFocus?0xFFF0F0F0:0xFFE0F1FC);
   string tf=StringSubstr(EnumToString(_Period),7);
   replayView.TextOut(left+10,4,s+","+tf,0xFF101820);
   replayView.TextOut(left+width-12,4,TimeToString(end,TIME_DATE|TIME_MINUTES),0xFF27394B,TA_RIGHT);
   if(n<1){ replayView.TextOut(left+15,45,"Waiting for "+s,0xFFFFFFFF); return; }
   double hi=rates[0].high,lo=rates[0].low;
   for(int i=1;i<n;i++){hi=MathMax(hi,rates[i].high);lo=MathMin(lo,rates[i].low);}
   planners[side].Range(hi,lo);
   double pad=MathMax((hi-lo)*0.045,SymbolInfoDouble(s,SYMBOL_POINT)*5);
   ax.high=hi+pad; ax.scale=(ax.b-ax.y)/(hi-lo+2*pad);
   planners[side].KeepScale(ax.high,ax.scale,hi,lo,ax.b-ax.y,ax.step,end);
   replayView.FontSet("Segoe UI",12);
   if(peer){ax.Zones(ReplayPeer::g_all,true);ax.Zones(ReplayPeer::g_prov,true);}
   else {ax.Zones(g_all,false);ax.Zones(g_prov,false);}
   ax.DNA(feeds[side],planners[side],publish,left+width-PLAN_RIGHT);
   for(int y=ax.y+13;y<ax.b;y+=32)
     {
      for(int k=ax.x;k<ax.r-2;k+=6) replayView.LineHorizontal(k,k+2,y,0xFF71869A);
      replayView.TextOut(ax.r+3,y-7,DoubleToString(ax.high-(y-ax.y)/ax.scale,ax.dec),0xFFE4E8EC);
     }
   for(int i=-bars+1;i<=7;i++)
     {
      datetime t=end+i*ax.sec;
      int x=ax.X(t);
      if((t/ax.sec)%MathMax(2,32/ax.step)==0)
         for(int k=ax.y;k<ax.b-2;k+=6) replayView.LineVertical(x,k,k+2,0xFF71869A);
      if((t/ax.sec)%MathMax(4,58/ax.step)==0 && x>ax.x+18)
         replayView.TextOut(x,ax.b+1,TimeToString(t,TIME_MINUTES),0xFFFFFFFF,TA_CENTER);
     }
   double speed=peer?replayRate:g_lastSpeed;
   for(int i=0;i<n;i++)
     {
      int x=ax.X(rates[i].time),d=MathMax(1,ax.step/3);
      int a=ax.Y(rates[i].open),b=ax.Y(rates[i].close);
      int hot=ReplaySpeedHighlight(i==n-1 && rates[i].time==end,speed,peer?replayDirection:g_lastDir);
      uint edge=hot!=0 ? ColorToARGB(SpeedDirectionColor(hot)) : 0xFF00FF00;
      uint fill=hot!=0 ? edge : (a<b?0xFFFFFFFF:0xFF000000);
      replayView.LineVertical(x,ax.Y(rates[i].high),ax.Y(rates[i].low),edge);
      int top=MathMin(a,b),bt=MathMax(a,b);
      replayView.FillRectangle(x-d,top,x+d,bt,fill);
      replayView.Rectangle(x-d,top,x+d,bt,edge);
     }
   replayView.Rectangle(ax.x,ax.y,ax.r,ax.b,0xFFE3EBF1);
   int py=ax.Y(rates[n-1].close);
   replayView.LineHorizontal(ax.x,ax.r,py,0xFF8096AB);
   replayView.FillRectangle(ax.r,py-7,ax.r+56,py+7,0xFF8096AB);
   replayView.TextOut(ax.r+3,py-7,DoubleToString(rates[n-1].close,ax.dec),0xFF000000);
   replayView.TextOut(ax.x+5,ax.y+3,s+","+tf+"   "+SymbolInfoString(s,SYMBOL_DESCRIPTION),0xFFFFFFFF);
   replayView.TextOut(ax.r-6,ax.y+3,"MambaFx_SR_v9_EA",0xFFFFFFFF,TA_RIGHT);
   if(InpSpeedShow && speed!=EMPTY_VALUE)
     {
      replayView.FontSet("Segoe UI Bold",18);
      replayView.TextOut(ax.X(end)+10,py-11,((peer?replayDirection:g_lastDir)>0?"▲ ":"▼ ")+DoubleToString(speed,2),0xFFFFFFFF);
     }
   replayView.FontSet("Segoe UI",13);
   double profit=0;int count=0;
   for(int j=PositionsTotal()-1;j>=0;j--)
     {
      if(PositionGetSymbol(j)!=s) continue;
      count++; profit+=PositionGetDouble(POSITION_PROFIT);
      ax.Level(PositionGetDouble(POSITION_PRICE_OPEN),PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY?"BUY":"SELL",0xFF45DB80);
      ax.Level(PositionGetDouble(POSITION_SL),"SL",0xFFF65252);
      ax.Level(PositionGetDouble(POSITION_TP),"TP",0xFF52CFAC);
     }
   ReplayCard(left,peer,width);
   ReplayPaintPlan(ax,side,left,width);
   string status=StringFormat("%d open   %+.2f",count,profit);
   if(rates[n-1].time!=end) status="No current bar";
   if(side==replayFocus) status+="   "+replayMsg;
   if(tvEnabled && ArraySize(feeds[side].rows)>0) status+="   TV "+(string)ArraySize(feeds[side].rows);
   if(width>385) replayView.TextOut(left+10,replayH-25,status,0xFFDFE9F3);
  }
void ReplayTick()
  {
   if(!replayActive) return;
   ReplayPeer::UpdateBars();
   if(InpDayShow && InpLocalShow) ReplayPeer::LocalTick(true);
   MqlTick q;
   if(SymbolInfoTick(InpReplayPeer,q) && q.time_msc>replayPrev.time_msc)
     {
      if(replayPrev.time_msc>0)
        {
         replayRate=MathAbs(q.bid-replayPrev.bid)*1000.0/((q.time_msc-replayPrev.time_msc)*(InpSpeedPoint>0?InpSpeedPoint:1));
         replayDirection=SpeedTickDirection(q.bid,replayPrev.bid,replayDirection);
        }
      replayPrev=q;
     }
   static datetime prev=0;
   static ulong last=0;
   datetime bar=iTime(_Symbol,_Period,0);
   ulong now=GetTickCount64();
   if(bar<=0 || (last && now-last<70 && prev==bar)) return;
   last=now; prev=bar;
   int w=(int)ChartGetInteger(0,CHART_WIDTH_IN_PIXELS);
   int h=(int)ChartGetInteger(0,CHART_HEIGHT_IN_PIXELS,0);
   if(w<800 || h<270)
     {
      if(replayW>0) {ReplayClear(); ReplayRestore();}
      return;
     }

   if(w!=replayW || h!=replayH || ObjectFind(0,replayPrefix+"View")<0)
     {
      ReplayClear();
      if(!replayView.CreateBitmapLabel(0,0,replayPrefix+"View",0,0,w,h,COLOR_FORMAT_XRGB_NOALPHA))
        {ReplayRestore(); return;}
      ObjectSetString(0,replayPrefix+"View",OBJPROP_TOOLTIP,"\n");
      ChartSetInteger(0,CHART_SHOW,false);
      ChartSetInteger(0,CHART_SHOW_PRICE_SCALE,false);
      ChartSetInteger(0,CHART_SHOW_DATE_SCALE,false);
      replayW=w; replayH=h;
      for(int i=0;i<2;i++) ReplayTools(i,w/2);
     }
   ReplayControls();
   replayView.Erase(0xFF000000);
   ReplayPane(0,w/2,bar); ReplayPane(1,w/2,bar);
   ReplayReadOrder(0); ReplayReadOrder(1);
   replayView.LineVertical(w/2-1,0,h-1,0xFFBBBBBB);
   replayView.Update();
  }
// The replay canvas is XRGB. Blend over the existing candles and grid just as
// the native planner's separate ARGB bitmaps do.
uint ReplayBlend(uint src,uint dst,uint alpha)
  {
   uint inv=255-alpha;
   uint r=(GETRGBR(src)*alpha+GETRGBR(dst)*inv+127)/255;
   uint g=(GETRGBG(src)*alpha+GETRGBG(dst)*inv+127)/255;
   uint b=(GETRGBB(src)*alpha+GETRGBB(dst)*inv+127)/255;
   return XRGB(r,g,b);
  }

void ReplayPlanZone(ReplayAxis &ax,int left,int right,double entry,double edge,color col,bool active)
  {
   if(edge<=0 || edge==entry) return;
   int y0=ax.Y(entry),y1=ax.Y(edge);
   int top=MathMax(ax.y,MathMin(y0,y1)),bottom=MathMin(ax.b,MathMax(y0,y1));
   if(top>=bottom) return;
   int stroke=PlanStroke(active);
   uint src=ColorToARGB(col),outline=PlanOutline(active);
   for(int y=top;y<bottom;y++)
     {
      bool rim=y<top+stroke || y>=bottom-stroke;
      for(int x=left;x<right;x++)
        {
         uint alpha=(rim || x<left+stroke || x>=right-stroke)?outline:PLAN_TINT;
         replayView.PixelSet(x,y,ReplayBlend(src,replayView.PixelGet(x,y),alpha));
        }
     }
  }

void ReplayPlanLine(ReplayAxis &ax,int left,int right,double level,color col,bool selected)
  {
   if(level<=0) return;
   int y=ax.Y(level);
   if(y<ax.y || y>ax.b) return;
   replayView.FillRectangle(left,y,right-1,MathMin(ax.b,y+PlanStroke(selected)-1),ColorToARGB(col));
  }

void ReplayPaintPlan(ReplayAxis &ax,int side,int left,int width)
  {
   replayView.FontSet("Segoe UI",13);
   replayView.TextOut(left+72,30,"Zoom "+(string)replayZoom,0xFFB6CAE2);
   if(!planners[side].shown) return;
   int x2=left+width-PLAN_RIGHT,x1=x2-PlanBoxWidth(width);
   string symbol=planners[side].symbol;
   double spread=PlanSpread(symbol);
   int field=planners[side].field;
   for(int i=0;i<2;i++)
     {
      ReplayLevels p=planners[side].levels[i];
      if(p.entry<=0) continue;
      bool active=planners[side].direction==i;
      ReplayPlanZone(ax,x1,x2,p.entry,p.sl,PLAN_RISK,active);
      ReplayPlanZone(ax,x1,x2,p.entry,p.tp,PLAN_REWARD,active);
      ReplayPlanLine(ax,x1,x2,p.entry,PLAN_ENTRY,active && (field==0 || field==3));
      ReplayPlanLine(ax,x1,x2,p.sl,PLAN_STOP,active && (field==1 || field==3));
      ReplayPlanLine(ax,x1,x2,p.tp,PLAN_TARGET,false);

      color ink;
      string why;
      string text=PlanCaption(symbol,planners[side].nas,i==0,active,p.entry,p.sl,spread,InpRiskMoney,ink,why);
      replayView.FontSet("Microsoft YaHei UI Bold",-10*PLAN_FONT_SIZE);
      int y=replayH-PlanLabelOffset(i);
      if(replayH<330) y+=23;
      replayView.TextOut(left+10,y,text,ColorToARGB(ink),TA_BOTTOM);
     }
   replayView.FontSet("Segoe UI",13);
  }
