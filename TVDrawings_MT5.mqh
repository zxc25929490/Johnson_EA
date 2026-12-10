input group "TradingView 回測繪圖"
input bool InpTVDrawings=true;
input int InpTVUtcOffsetMinutes=0; // 測試日期的券商 UTC 偏移（分鐘）

struct TVShape { string id,row; bool zone; bool customRight; datetime lastBar; };
TVShape tvShapes[];
string tvVersion;
ulong tvLastPoll;
bool tvEnabled;

string TVKey(string id) { return "TN.import."+id+"."; }

string tvPlanRow[2];

void TVPlans(TVShape &batch[])
{
   int chosen[2]={-1,-1};
   long latest[2]={0,0};
   for(int i=0;i<ArraySize(batch);i++)
   {
      if(batch[i].zone) continue;
      string v[]; StringSplit(batch[i].row,'|',v);
      int side=v[0]=="longposition" ? 0 : 1;
      long t=StringToInteger(v[2]);
      if(t>=latest[side]) {chosen[side]=i; latest[side]=t;}
   }
   int active=-1;
   for(int side=0;side<2;side++)
   {
      if(chosen[side]<0)
      {
         if(tvPlanRow[side]!="")
         {
            g_planEntries[side]=0; g_planStops[side]=0; g_planTP[side]=0;
            g_planTouched[side]=false; g_planTPCustom[side]=false;
            g_planGroup[side]=false; tvPlanRow[side]="";
         }
         continue;
      }
      string row=batch[chosen[side]].row;
      if(row==tvPlanRow[side] && g_planMode) continue;
      string v[]; StringSplit(row,'|',v);
      double entry=TradePrice(StringToDouble(v[4])),stop=TradePrice(StringToDouble(v[5])),tp=TradePrice(StringToDouble(v[6]));
      if(entry<=0 || stop<=0 || tp<=0 || (side==0 ? stop>=entry || tp<=entry : stop<=entry || tp>=entry))
        { Print("TradingView: invalid P levels ",row); continue; }
      g_planEntries[side]=entry; g_planStops[side]=stop; g_planTP[side]=tp;
      g_planTPCustom[side]=true; g_planTouched[side]=true; tvPlanRow[side]=row;
      if(active<0 || latest[side]>=latest[active]) active=side;
   }
   if(active>=0)
   {
      g_tvPlanSession=true;
      PlanSetActive(active);
      if(!g_planMode) PlanOpen();
      else { PlanSelectSide(active,"TradingView"); PlanRefresh(); }
   }
   else if(g_tvPlanSession && tvPlanRow[0]=="" && tvPlanRow[1]=="") PlanCancel();
}

void TVDraw(string &v[])
{
   string key=TVKey(v[1]);
   datetime a=(datetime)(StringToInteger(v[2])+60*InpTVUtcOffsetMinutes);
   datetime b=(datetime)(StringToInteger(v[3])+60*InpTVUtcOffsetMinutes);
   datetime bar=iTime(_Symbol,_Period,0);
   datetime left=MathMin(MathMin(a,b),bar-3*PeriodSeconds());
   datetime right=MathMax(MathMax(a,b),bar+3*PeriodSeconds());
   double top=MathMax(StringToDouble(v[4]),StringToDouble(v[5]));
   double bot=MathMin(StringToDouble(v[4]),StringToDouble(v[5]));
   ObjectCreate(0,key+"fill",OBJ_RECTANGLE,0,left,top,right,bot);
   ObjectSetInteger(0,key+"fill",OBJPROP_FILL,true);
   ObjectSetInteger(0,key+"fill",OBJPROP_BACK,true);
   ObjectSetInteger(0,key+"fill",OBJPROP_COLOR,Blend(InpCol3,InpTr2));
   SetCommon(key+"fill");
   ObjectCreate(0,key+"border",OBJ_RECTANGLE,0,left,top,right,bot);
   ObjectSetInteger(0,key+"border",OBJPROP_COLOR,InpCol3);
   ObjectSetInteger(0,key+"border",OBJPROP_WIDTH,2);
   ObjectSetInteger(0,key+"border",OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,key+"border",OBJPROP_SELECTED,false);
   ObjectSetInteger(0,key+"border",OBJPROP_ZORDER,2);
   MakeText(key+"label",bar,top,"↕ TV "+DoubleToString(bot,_Digits)+" - "+DoubleToString(top,_Digits),InpCol3,ANCHOR_RIGHT_LOWER);
   ObjectSetInteger(0,key+"label",OBJPROP_SELECTABLE,false);
   ObjectSetInteger(0,key+"label",OBJPROP_SELECTED,false);
   ObjectSetInteger(0,key+"label",OBJPROP_ZORDER,3);
   ObjectSetString(0,key+"label",OBJPROP_TOOLTIP,"拖曳此標籤可移動整個 TV 區域");
}
void TVRead()
{
   int f=FileOpen("TN-"+_Symbol+".txt",FILE_READ|FILE_TXT|FILE_ANSI|FILE_COMMON|FILE_SHARE_READ|FILE_SHARE_WRITE);
   if(f==INVALID_HANDLE) return;
   string magic=FileReadString(f),symbol=FileReadString(f),version=FileReadString(f);
   int count=(int)StringToInteger(FileReadString(f));
   if(magic!="TN1" || symbol!=_Symbol || version=="" || version==tvVersion || count<0 || count>10000)
     { FileClose(f); return; }
   TVShape incoming[];
   ArrayResize(incoming,count);
   for(int i=0;i<count;i++)
   {
      string v[],row=FileReadString(f);
      if(StringSplit(row,'|',v)!=7 || v[1]=="" || (v[0]!="rectangle" && v[0]!="longposition" && v[0]!="shortposition"))
        { FileClose(f); return; }
      incoming[i].id=v[1]; incoming[i].row=row; incoming[i].zone=(v[0]=="rectangle");
   }
   bool complete=(FileReadString(f)=="END");
   FileClose(f);
   if(!complete) return;
   for(int i=0;i<ArraySize(tvShapes);i++)
   {
      bool keep=false;
      for(int j=0;j<count;j++) if(incoming[j].row==tvShapes[i].row) {keep=true; break;}
      if(!keep) ObjectsDeleteAll(0,TVKey(tvShapes[i].id));
   }
   for(int j=0;j<count;j++)
   {
      bool known=false;
      for(int i=0;i<ArraySize(tvShapes);i++) if(incoming[j].row==tvShapes[i].row)
        {incoming[j]=tvShapes[i]; known=true; break;}
      if(incoming[j].zone && !known) {string v[]; StringSplit(incoming[j].row,'|',v); TVDraw(v);}
   }
   TVPlans(incoming);
   ArrayResize(tvShapes,count);
   for(int j=0;j<count;j++) tvShapes[j]=incoming[j];
   tvVersion=version;
   ChartRedraw();
   PrintFormat("TradingView: %d drawings imported for %s",count,_Symbol);
}

string tvLayout="",tvSession="";
string TVEditPath(string id){return "TN-zone-"+_Symbol+"-"+id+".edit";}

void TVTick()
{
   if(!tvEnabled) return;
   ulong now=GetTickCount64();
   if(now-tvLastPoll<100) return;
   tvLastPoll=now;
   TVRead();
   datetime bar=iTime(_Symbol,_Period,0);
   int width=(int)ChartGetInteger(0,CHART_WIDTH_IN_PIXELS);
   int height=(int)ChartGetInteger(0,CHART_HEIGHT_IN_PIXELS,0);
   string layout=tvSession+"|"+tvVersion+"|"+(string)width+"|"+(string)height+"\r\n";
   int win=0; datetime t0,t1; double p0,p1;
   if(!ChartXYToTimePrice(0,width/2,height/2,win,t0,p0) || win!=0 ||
      !ChartXYToTimePrice(0,width/2+32,height/2+32,win,t1,p1) || win!=0) return;
   for(int i=0;i<ArraySize(tvShapes);i++)
   {
      if(!tvShapes[i].zone) continue;
      string id=tvShapes[i].id,key=TVKey(id),border=key+"border";
      if(ObjectFind(0,border)<0) continue;
      datetime a=(datetime)ObjectGetInteger(0,border,OBJPROP_TIME,0);
      datetime b=(datetime)ObjectGetInteger(0,border,OBJPROP_TIME,1);
      double top=ObjectGetDouble(0,border,OBJPROP_PRICE,0),bot=ObjectGetDouble(0,border,OBJPROP_PRICE,1);
      string edit=TVEditPath(id);
      if(FileIsExist(edit,FILE_COMMON))
      {
         int f=FileOpen(edit,FILE_READ|FILE_TXT|FILE_ANSI|FILE_COMMON);
         if(f!=INVALID_HANDLE)
         {
            string v[],line=FileReadString(f);
            FileClose(f);
            if(StringSplit(line,'|',v)==6 && v[0]==tvSession && v[1]==tvVersion)
            {
               datetime left=(datetime)StringToInteger(v[2]),right=(datetime)StringToInteger(v[3]);
               double hi=TradePrice(StringToDouble(v[4])),lo=TradePrice(StringToDouble(v[5]));
               if(left>0 && right>left && hi>lo && lo>0)
               {
                  a=left; b=right; top=hi; bot=lo;
                  tvShapes[i].customRight=true;
                  tvShapes[i].lastBar=bar;
                  ObjectMove(0,border,0,a,top);
               }
            }
            FileDelete(edit,FILE_COMMON);
         }
      }
      if(tvShapes[i].customRight)
      {
         if(bar>tvShapes[i].lastBar) b+=(int)(bar-tvShapes[i].lastBar);
      }
      else b=MathMax(b,bar+3*PeriodSeconds());
      tvShapes[i].lastBar=bar;
      ObjectMove(0,border,1,b,bot);
      ObjectMove(0,key+"fill",0,a,top);
      ObjectMove(0,key+"fill",1,b,bot);
      ObjectMove(0,key+"label",0,MathMax(a,MathMin(b,bar)),top);
      ObjectSetString(0,key+"label",OBJPROP_TEXT,"TV "+DoubleToString(bot,_Digits)+" - "+DoubleToString(top,_Digits));
      int x,y,r,s;
      if(ChartTimePriceToXY(0,0,a,top,x,y) && ChartTimePriceToXY(0,0,b,bot,r,s))
         layout+=id+"|"+(string)x+"|"+(string)y+"|"+(string)r+"|"+(string)s+"|"+(string)(long)a+"|"+(string)(long)b+
                 "|"+DoubleToString(top,10)+"|"+DoubleToString(bot,10)+"|"+DoubleToString((double)(t1-t0)/32,6)+"|"+DoubleToString((p1-p0)/32,12)+"\r\n";
   }
   if(layout==tvLayout) return;
   string path="TN-zone-"+_Symbol+".layout";
   int f=FileOpen(path+".tmp",FILE_COMMON|FILE_WRITE|FILE_TXT|FILE_ANSI);
   if(f==INVALID_HANDLE) return;
   FileWriteString(f,layout+"END"); FileClose(f);
   if(FileMove(path+".tmp",FILE_COMMON,path,FILE_COMMON|FILE_REWRITE)) tvLayout=layout;
}
void TVInit()
{
   tvEnabled=InpTVDrawings && MQLInfoInteger(MQL_VISUAL_MODE);
   if(!tvEnabled) return;
   tvSession=(string)ChartID()+"-"+(string)GetMicrosecondCount();
   // Start receiving after launch. Do not replay a snapshot from a previous test.
   int f=FileOpen("TN-"+_Symbol+".txt",FILE_READ|FILE_TXT|FILE_ANSI|FILE_COMMON|FILE_SHARE_READ|FILE_SHARE_WRITE);
   if(f!=INVALID_HANDLE) {FileReadString(f); FileReadString(f); tvVersion=FileReadString(f); FileClose(f);}
}
