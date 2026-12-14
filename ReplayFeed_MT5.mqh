// TN1 tester transport. Each instrument owns its own revision, edits and ACK.
struct ReplayShape
  {
   string id,kind;
   datetime a,b; long stamp;
   double p,q,tp;
   bool edited;
  };
class ReplayFeed
  {
public:
   string symbol,path,version,session,pending,layout;
   ulong pulse,poll;
   ReplayShape rows[];
   void Init(string s)
     {
      symbol=s; path="TN-"+s+".txt"; session=tvSession+"-"+s;
      pulse=0; poll=0; version=""; pending=""; layout=""; ArrayFree(rows);
      if(!tvEnabled) return;
      int f=FileOpen(path,FILE_COMMON|FILE_READ|FILE_TXT|FILE_ANSI|FILE_SHARE_READ|FILE_SHARE_WRITE);
      if(f!=INVALID_HANDLE)
        {
         FileReadString(f); FileReadString(f); version=FileReadString(f); FileClose(f);
        }
     }
   bool Publish(string name,string data)
     {
      string tmp=name+"."+(string)ChartID()+".tmp";
      int f=FileOpen(tmp,FILE_COMMON|FILE_WRITE|FILE_TXT|FILE_ANSI);
      if(f==INVALID_HANDLE) return false;
      uint wrote=FileWriteString(f,data); FileClose(f);
      return wrote>0 && FileMove(tmp,FILE_COMMON,name,FILE_COMMON|FILE_REWRITE);
     }
   void Read(datetime bar)
     {
      int f=FileOpen(path,FILE_COMMON|FILE_READ|FILE_ANSI|FILE_TXT|FILE_SHARE_READ|FILE_SHARE_WRITE);
      if(f==INVALID_HANDLE) return;
      string magic=FileReadString(f),s=FileReadString(f),rev=FileReadString(f);
      int n=(int)StringToInteger(FileReadString(f));
      if(magic!="TN1" || s!=symbol || rev=="" || rev==version || n<0 || n>10000)
        {FileClose(f); return;}
      ReplayShape batch[];
      ArrayResize(batch,n);
      for(int i=0;i<n;i++)
        {
         string v[],line=FileReadString(f);
         if(StringSplit(line,'|',v)!=7 || v[1]=="" || StringFind(v[1],"\\")>=0 || StringFind(v[1],"/")>=0 ||
            (v[0]!="rectangle" && v[0]!="longposition" && v[0]!="shortposition"))
           {FileClose(f); return;}
         batch[i].id=v[1]; batch[i].kind=v[0]; batch[i].edited=false;
         datetime a=(datetime)(StringToInteger(v[2])+InpTVUtcOffsetMinutes*60);
         datetime b=(datetime)(StringToInteger(v[3])+InpTVUtcOffsetMinutes*60);
         batch[i].a=MathMin(MathMin(a,b),bar-3*PeriodSeconds());
         batch[i].b=MathMax(MathMax(a,b),bar+3*PeriodSeconds());
         batch[i].p=StringToDouble(v[4]); batch[i].q=StringToDouble(v[5]); batch[i].tp=StringToDouble(v[6]);
         if(batch[i].p<=0 || batch[i].q<=0) {FileClose(f); return;}
         batch[i].stamp=StringToInteger(v[2]);
        }
      bool complete=FileReadString(f)=="END"; FileClose(f);
      if(!complete) return;
      ArraySwap(rows,batch); version=rev; pending=rev;

      PrintFormat("Dual replay: TN1 %s received %d shapes",symbol,n);
     }
   bool Poll(datetime bar)
     {
      ulong now=GetTickCount64();
      if(poll!=0 && now-poll<100) return false;
      poll=now;
      if(!tvEnabled) return true;
      if(pulse==0 || now-pulse>=2000)
        {
         if(Publish("TradingNoteStatus\\tester-"+symbol+".pulse","ready\r\n")) pulse=now;
        }
      Read(bar);
      if(pending!="" && Publish(path+".ack","TN-ACK1|"+symbol+"|"+pending)) pending="";
      for(int i=0;i<ArraySize(rows);i++)
        {
         if(rows[i].kind!="rectangle") continue;
         string name="TN-zone-"+symbol+"-"+rows[i].id+".edit";
         if(!FileIsExist(name,FILE_COMMON)) continue;
         int f=FileOpen(name,FILE_COMMON|FILE_READ|FILE_TXT|FILE_ANSI);
         if(f==INVALID_HANDLE) continue;
         string v[],line=FileReadString(f); FileClose(f);
         if(StringSplit(line,'|',v)!=6 || v[0]!=session || v[1]!=version) continue;
         datetime a=(datetime)StringToInteger(v[2]),b=(datetime)StringToInteger(v[3]);
         double hi=StringToDouble(v[4]),lo=StringToDouble(v[5]);
         if(a>0 && b>a && hi>lo && lo>0)
           {
            rows[i].a=a; rows[i].b=b-bar; rows[i].edited=true;
            rows[i].p=hi; rows[i].q=lo;
           }
         FileDelete(name,FILE_COMMON);
        }
      return true;
     }
  };
ReplayFeed feeds[2];
