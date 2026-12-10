input group "TradingView 回測繪圖"
input bool InpTVDrawings=true;
input int InpTVUtcOffsetMinutes=0; // 測試日期的券商 UTC 偏移（分鐘）

struct TVShape { string id,row; bool zone; string side; double levels[3]; };
TVShape tvShapes[];
string tvVersion;
ulong tvLastPoll;
bool tvEnabled;

string TVKey(string id) { return "TN.import."+id+"."; }

void TVLevel(string name,datetime a,datetime b,double price,color col)
{
   MakeLine(name,a,b,price,col,STYLE_SOLID);
   ObjectSetInteger(0,name,OBJPROP_SELECTABLE,true);
   ObjectSetString(0,name,OBJPROP_TOOLTIP,name+"  "+DoubleToString(price,_Digits));
}

void TVDraw(string &v[])
{
   string key=TVKey(v[1]);
   datetime a=(datetime)(StringToInteger(v[2])+60*InpTVUtcOffsetMinutes);
   datetime b=(datetime)(StringToInteger(v[3])+60*InpTVUtcOffsetMinutes);
   double entry=StringToDouble(v[4]),edge=StringToDouble(v[5]);
   if(v[0]=="rectangle")
   {
      datetime left=MathMin(a,b);
      datetime right=MathMax(MathMax(a,b),iTime(_Symbol,_Period,0)+3*PeriodSeconds());
      ObjectCreate(0,key+"fill",OBJ_RECTANGLE,0,left,entry,right,edge);
      ObjectSetInteger(0,key+"fill",OBJPROP_FILL,true);
      ObjectSetInteger(0,key+"fill",OBJPROP_BACK,true);
      ObjectSetInteger(0,key+"fill",OBJPROP_COLOR,Blend(InpCol2,InpTr2));
      SetCommon(key+"fill");
      ObjectCreate(0,key+"border",OBJ_RECTANGLE,0,left,entry,right,edge);
      ObjectSetInteger(0,key+"border",OBJPROP_COLOR,InpCol2);
      ObjectSetInteger(0,key+"border",OBJPROP_SELECTABLE,true);
   }
   else
   {
      string side=(v[0]=="longposition" ? "Long " : "Short ");
      TVLevel(key+side+"Entry",a,b,entry,clrWhite);
      TVLevel(key+side+"SL",a,b,edge,C'251,146,60');
      TVLevel(key+side+"TP",a,b,StringToDouble(v[6]),C'74,222,128');
   }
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
      incoming[i].side=(v[0]=="longposition" ? "Long " : "Short ");
      for(int n=0;n<3;n++) incoming[i].levels[n]=StringToDouble(v[4+n]);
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
      if(!known) {string v[]; StringSplit(incoming[j].row,'|',v); TVDraw(v);}
   }
   ArrayResize(tvShapes,count);
   for(int j=0;j<count;j++) tvShapes[j]=incoming[j];
   tvVersion=version;
   ChartRedraw();
   PrintFormat("TradingView: %d drawings imported for %s",count,_Symbol);
}

void TVTick()
{
   if(!tvEnabled) return;
   ulong now=GetTickCount64();
   if(now-tvLastPoll<150) return;
   tvLastPoll=now;
   TVRead();
   datetime horizon=iTime(_Symbol,_Period,0)+3*PeriodSeconds();
   for(int i=0;i<ArraySize(tvShapes);i++)
   {
      if(!tvShapes[i].zone)
      {
         string labels[3]={"Entry","SL","TP"};
         for(int n=0;n<3;n++)
         {
            string line=TVKey(tvShapes[i].id)+tvShapes[i].side+labels[n];
            double a=ObjectGetDouble(0,line,OBJPROP_PRICE,0),b=ObjectGetDouble(0,line,OBJPROP_PRICE,1);
            double old=tvShapes[i].levels[n];
            if(a==old && b==old) continue;
            double moved=(MathAbs(a-old)>=MathAbs(b-old) ? a : b);
            ObjectSetDouble(0,line,OBJPROP_PRICE,0,moved);
            ObjectSetDouble(0,line,OBJPROP_PRICE,1,moved);
            ObjectSetString(0,line,OBJPROP_TOOLTIP,tvShapes[i].side+labels[n]+"  "+DoubleToString(moved,_Digits));
            tvShapes[i].levels[n]=moved;
         }
         continue;
      }
      string key=TVKey(tvShapes[i].id),border=key+"border",fill=key+"fill";
      datetime a=(datetime)ObjectGetInteger(0,border,OBJPROP_TIME,0);
      datetime end=(datetime)ObjectGetInteger(0,border,OBJPROP_TIME,1);
      datetime b=MathMax(end,horizon);
      if(b!=end) ObjectSetInteger(0,border,OBJPROP_TIME,1,b);
      ObjectMove(0,fill,0,a,ObjectGetDouble(0,border,OBJPROP_PRICE,0));
      ObjectMove(0,fill,1,b,ObjectGetDouble(0,border,OBJPROP_PRICE,1));
   }
}
void TVInit()
{
   tvEnabled=InpTVDrawings && MQLInfoInteger(MQL_VISUAL_MODE);
   if(!tvEnabled) return;
   // Start receiving after launch. Do not replay a snapshot from a previous test.
   int f=FileOpen("TN-"+_Symbol+".txt",FILE_READ|FILE_TXT|FILE_ANSI|FILE_COMMON|FILE_SHARE_READ|FILE_SHARE_WRITE);
   if(f!=INVALID_HANDLE) {FileReadString(f); FileReadString(f); tvVersion=FileReadString(f); FileClose(f);}
}
