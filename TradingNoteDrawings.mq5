#property strict
input int BrokerUtcOffsetMinutes = 0; // Broker offset for the tested date
string filename, lastVersion;
ulong lastPoll;

void Box(string name,datetime a,datetime b,double p,double q,color shade)
{
   ObjectCreate(0,name,OBJ_RECTANGLE,0,a,p,b,q);
   ObjectSetInteger(0,name,OBJPROP_COLOR,shade);
   ObjectSetInteger(0,name,OBJPROP_FILL,true);
   ObjectSetInteger(0,name,OBJPROP_BACK,true);
}

void Poll(bool baseline)
{
   int f=FileOpen(filename,FILE_READ|FILE_TXT|FILE_ANSI|FILE_COMMON|FILE_SHARE_READ|FILE_SHARE_WRITE);
   if(f==INVALID_HANDLE) return;
   string magic=FileReadString(f), symbol=FileReadString(f), version=FileReadString(f);
   int count=(int)StringToInteger(FileReadString(f));
   if(magic!="TN1" || symbol!=_Symbol || version=="" || version==lastVersion || count<0 || count>10000)
   { FileClose(f); return; }
   string rows[];
   ArrayResize(rows,count);
   for(int i=0;i<count;i++)
   {
      rows[i]=FileReadString(f);
      string parts[];
      if(StringSplit(rows[i],'|',parts)!=7) {FileClose(f); return;}
   }
   bool complete=(FileReadString(f)=="END");
   FileClose(f);
   if(!complete) return;
   lastVersion=version;
   if(baseline) return;
   ObjectsDeleteAll(0,"TN.draw.");
   for(int i=0;i<count;i++)
   {
      string v[];
      StringSplit(rows[i],'|',v);
      datetime a=(datetime)(StringToInteger(v[2])+60*BrokerUtcOffsetMinutes);
      datetime b=(datetime)(StringToInteger(v[3])+60*BrokerUtcOffsetMinutes);
      double entry=StringToDouble(v[4]), edge=StringToDouble(v[5]);
      string key="TN.draw."+v[1]+".";
      if(v[0]=="rectangle") Box(key+"zone",a,b,entry,edge,clrSlateBlue);
      else
      {
         Box(key+v[0]+".SL",a,b,entry,edge,clrIndianRed);
         Box(key+v[0]+".TP",a,b,entry,StringToDouble(v[6]),clrSeaGreen);
      }
   }
   ChartRedraw();
   PrintFormat("TradingNote: imported %d drawings at %s",count,TimeToString(TimeCurrent(),TIME_SECONDS));
}
int OnInit()
{
   if(!MQLInfoInteger(MQL_VISUAL_MODE)) return INIT_FAILED;
   filename="TN-"+_Symbol+".txt";
   Poll(true); // Old snapshots belong to a previous run.
   return INIT_SUCCEEDED;
}
void OnTick()
{
   ulong now=GetTickCount64();
   if(now-lastPoll<200) return;
   lastPoll=now;
   Poll(false);
}
