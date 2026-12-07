// Chart-local numeric Entry and shared SL editor. Trading commands keep their original priority.
bool g_planEntryEditing=false,g_planEntryReplace=true;
int g_planEntrySide=-1,g_planEntryX=0,g_planEntryY=0; // -1 edits both SL distances while open.
string g_planEntryText="",g_planEntryError="";
ulong g_planEntryClickAt=0;
int g_planEntryClickTarget=-1,g_planEntryClickX=0,g_planEntryClickY=0;

bool PlanEntryDoubleClick(int target,int x,int y,ulong now)
  {
   if(target<0 || target>3) { g_planEntryClickTarget=-1; return false; }
   bool nearby=MathAbs(x-g_planEntryClickX)<=6 && MathAbs(y-g_planEntryClickY)<=6;
   // Some chart objects also emit a chart-click event for the same physical release.
   if(nearby && now-g_planEntryClickAt<40) return false;
   bool twice=nearby && target==g_planEntryClickTarget && now-g_planEntryClickAt<=400;
   g_planEntryClickAt=now; g_planEntryClickTarget=twice ? -1 : target;
   g_planEntryClickX=x; g_planEntryClickY=y;
   return twice;
  }

bool PlanPositiveNumber(string text,double &value)
  {
   value=0;
   int length=StringLen(text),dots=0,digits=0;
   if(length<=0 || length>20) return false;
   for(int i=0;i<length;i++)
     {
      ushort c=StringGetCharacter(text,i);
      if(c=='.') { dots++; if(dots>1) return false; }
      else if(c>='0' && c<='9') digits++;
      else return false;
     }
   if(digits==0) return false;
   value=StringToDouble(text);
   return MathIsValidNumber(value) && value>0;
  }

bool PlanEntryParse(string text,double &price)
  {
   price=0;
   double value=0;
   if(!PlanPositiveNumber(text,value)) return false;
   price=TradePrice(value);
   return MathIsValidNumber(price) && price>0;
  }

bool PlanEntryApply(int side,string text,string &why)
  {
   why="";
   double price=0;
   if(side<0 || side>1 || !PlanEntryParse(text,price))
     { why="請輸入有效的正數價位"; return false; }
   // A typed Entry relocates the whole position, independent of the arrow/drag lock.
   // Comparing it to the old SL/TP would prevent moving SELL above its old stop.
   if(!PlanMoveSide(side,0,true,price-g_planEntries[side]))
     { why="此價位無法套用"; return false; }
   PlanFreezeDefaults();
   return true;
  }

bool PlanSharedSLApply(string text,string &why)
  {
   why="";
   double pips=0;
   if(!PlanPositiveNumber(text,pips))
     { why="請輸入有效的正數 pips"; return false; }
   double rawDistance=pips*PlanPipSize();
   if(!MathIsValidNumber(rawDistance) || rawDistance>=g_planEntries[0])
     { why="停損距離超出規劃價位範圍"; return false; }
   // Round the distance once, so both sides use the same number of ticks.
   double distance=TradePrice(rawDistance);
   double buySL=TradePrice(g_planEntries[0]-distance);
   double sellSL=TradePrice(g_planEntries[1]+distance);
   if(!MathIsValidNumber(buySL) || !MathIsValidNumber(sellSL) || g_planEntries[1]<=0 ||
      buySL<=0 || buySL>=g_planEntries[0] || sellSL<=g_planEntries[1])
     { why="此距離無法套用至兩側停損"; return false; }
   g_planStops[0]=buySL;
   g_planStops[1]=sellSL;
   PlanFreezeDefaults();
   return true;
  }

void PlanEntryDraw()
  {
   if(!g_planEntryEditing) return;
   string name=PFX+"entry_input_";
   PlanPixelBox(name+"card",g_planEntryX,g_planEntryY,280,88,C'17,24,39',C'250,204,21');
   string title=g_planEntrySide<0 ? "▲ / ▼ 共用 SL 距離 (pips)" : (g_planEntrySide==0 ? "▲" : "▼")+" Entry";
   CardText(name+"title",title,g_planEntryX+10,g_planEntryY+7,11,clrWhite);
   CardText(name+"value",g_planEntryText+" |",g_planEntryX+10,g_planEntryY+28,15,C'250,204,21');
   string hint=g_planEntrySide<0 && g_planEntryError=="" ? "Enter 套用兩側 / Esc 取消" : g_planEntryError;
   CardText(name+"error",hint,g_planEntryX+10,g_planEntryY+60,10,g_planEntryError=="" ? clrSilver : clrTomato);
   ChartRedraw();
  }

void PlanEntryClose()
  {
   g_planEntryEditing=false; g_planEntrySide=-1;
   g_planEntryClickTarget=-1; g_planEntryText=""; g_planEntryError="";
   ObjectsDeleteAll(0,PFX+"entry_input_");
   ChartRedraw();
  }

void PlanEntryOpen(int side,int x,int y)
  {
   if(InpBacktestMode || !InpFixedRisk || !g_planMode || side<-1 || side>1) return;
   PlanMouseRelease(); LiveDragCancel();
   g_dragOwner=0; g_dragButtonHeld=false;
   if(side>=0) PlanSelectSide(side,"entry-input");
   g_planEntrySide=side; g_planEntryEditing=true; g_planEntryReplace=true;
   g_planEntryText=side<0 ? "" : DoubleToString(g_planEntries[side],_Digits); g_planEntryError="";
   int width=(int)ChartGetInteger(0,CHART_WIDTH_IN_PIXELS);
   int height=(int)ChartGetInteger(0,CHART_HEIGHT_IN_PIXELS,0);
   g_planEntryX=(int)MathMax(8,MathMin(x-140,width-288));
   g_planEntryY=(int)MathMax(8,MathMin(y+12,height-96));
   MarkActive(); PlanEntryDraw();
  }

void PlanEntryKey(int key)
  {
   if(key==27) { PlanEntryClose(); return; }
   if(key==13)
     {
      bool applied=g_planEntrySide<0 ? PlanSharedSLApply(g_planEntryText,g_planEntryError) :
                                      PlanEntryApply(g_planEntrySide,g_planEntryText,g_planEntryError);
      if(applied)
        { PlanEntryClose(); PlanLoadActive(); PlanRefresh(); ChartRedraw(); }
      else PlanEntryDraw();
      return;
     }
   if(key==8 || key==46)
     {
      int length=StringLen(g_planEntryText);
      g_planEntryText=(g_planEntryReplace || key==46 || length==0) ? "" : StringSubstr(g_planEntryText,0,length-1);
      g_planEntryReplace=false; g_planEntryError=""; PlanEntryDraw(); return;
     }
   int digit=key>='0' && key<='9' ? key-'0' : (key>=96 && key<=105 ? key-96 : -1);
   bool dot=key==190 || key==110;
   if(digit<0 && !dot) return;
   if(g_planEntryReplace) g_planEntryText="";
   g_planEntryReplace=false;
   if(StringLen(g_planEntryText)>=20) return;
   if(dot)
     { if(StringFind(g_planEntryText,".")<0) g_planEntryText+="."; }
   else g_planEntryText+=IntegerToString(digit);
   g_planEntryError=""; PlanEntryDraw();
  }

bool PlanEntryEvent(int id,long lparam,double dparam,string name)
  {
   if(g_planEntryEditing)
     {
      if(InpBacktestMode || !g_planMode) { PlanEntryClose(); return false; }
      if(id==CHARTEVENT_KEYDOWN)
        {
         bool repeat=false; int key=ResolveKey(lparam,name,repeat);
         if(key=='B' || key=='S' || key=='E' || key=='C' || key=='R' || key=='P')
           { PlanEntryClose(); return false; }
         PlanEntryKey(key); return true;
        }
      if(id==CHARTEVENT_MOUSE_MOVE)
        { g_dragButtonHeld=(StringToInteger(name)&1)!=0; return true; }
      if(id==CHARTEVENT_CLICK || id==CHARTEVENT_OBJECT_CLICK)
        {
         int x=(int)lparam,y=(int)dparam;
         if(GetTickCount64()-g_planEntryClickAt<40 && MathAbs(x-g_planEntryClickX)<=6 && MathAbs(y-g_planEntryClickY)<=6) return true;
         if(x<g_planEntryX || x>g_planEntryX+280 || y<g_planEntryY || y>g_planEntryY+88) PlanEntryClose();
         return true;
        }
      if(id==CHARTEVENT_CHART_CHANGE) PlanEntryDraw();
      return false;
     }
   if(InpBacktestMode || !InpFixedRisk || !g_planMode) return false;
   if(id!=CHARTEVENT_CLICK && id!=CHARTEVENT_OBJECT_CLICK) return false;
   int x=(int)lparam,y=(int)dparam,side=-1,part=-1;
   if(id==CHARTEVENT_OBJECT_CLICK && name==PFX+"plan_buy_slline") { side=0; part=1; }
   else if(id==CHARTEVENT_OBJECT_CLICK && name==PFX+"plan_sell_slline") { side=1; part=1; }
   else if(id==CHARTEVENT_OBJECT_CLICK && (name==PFX+"plan_buy_enline" || name==PFX+"plan_buy_status")) side=0;
   else if(id==CHARTEVENT_OBJECT_CLICK && (name==PFX+"plan_sell_enline" || name==PFX+"plan_sell_status")) side=1;
   else PlanMouseHit(x,y,side,part);
   if(g_planDragging && MathAbs(y-g_planDragY)>6)
     {
      g_planEntryClickTarget=-1;
      return false;
     }
   bool stop=part==1;
   int target=stop && side>=0 ? side+2 : side;
   if(!PlanEntryDoubleClick(target,x,y,GetTickCount64())) return false;
   PlanEntryOpen(stop ? -1 : side,x,y);
   return true;
  }
