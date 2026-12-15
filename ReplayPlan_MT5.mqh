// Per-pane price plans. Editing these never submits or modifies a position.
struct ReplayLevels
  {
   double entry,sl,tp;
   long stamp;
   bool customTP;
  };
class ReplayPlanner
  {
public:
   ReplayLevels levels[2];
   bool shown,fit,nas;
   double tick;
   int digits;
   int direction,field;
   string symbol,revision,epoch,gesture,lastEdit;
   ReplayLevels dragOrigin;
   int dragSide,dragPart;
   double previousHigh,previousScale;
   int previousHeight,previousStep;
   datetime previousBar;
   bool keepFrame;
   ulong holdUntil;
   void Init(ReplayFeed &feed)
     {
      symbol=feed.symbol; revision=feed.version;
      previousScale=0;
      NewEpoch();
      shown=false; fit=false; direction=0; field=1;
      nas=symbol==_Symbol?g_isNas:ReplayPeer::g_isNas;
      tick=SymbolInfoDouble(symbol,SYMBOL_TRADE_TICK_SIZE);
      if(tick<=0) tick=SymbolInfoDouble(symbol,SYMBOL_POINT);
      digits=(int)SymbolInfoInteger(symbol,SYMBOL_DIGITS);
      ZeroMemory(levels);
     }
   double Price(double p)
     {
      if(!MathIsValidNumber(p) || tick<=0) return 0;
      return NormalizeDouble(MathRound(p/tick)*tick,digits);
     }
   double Target(int d,double entry,double sl)
     {
      double rr=InpPTP?InpTP3_R:InpManRR;
      return rr>0 ? Price(entry+(d==0?1:-1)*MathAbs(entry-sl)*rr) : 0;
     }
   void Import(ReplayFeed &feed)
     {
      if(revision==feed.version) return;
      revision=feed.version;
      NewEpoch();
      ZeroMemory(levels);
      long newest=-1;
      for(int i=0;i<ArraySize(feed.rows);i++)
        {
         ReplayShape row=feed.rows[i];
         if(row.kind=="rectangle") continue;
         int d=row.kind=="longposition"?0:1;
         row.p=Price(row.p); row.q=Price(row.q); row.tp=Price(row.tp);
         if(row.p<=0 || row.q<=0 || row.tp<=0 || (d==0 ? row.q>=row.p || row.tp<=row.p : row.q<=row.p || row.tp>=row.p)) continue;
         if(row.stamp<levels[d].stamp) continue;
         levels[d].entry=row.p; levels[d].sl=row.q; levels[d].tp=row.tp;
         levels[d].stamp=row.stamp; levels[d].customTP=true;
         if(row.stamp>=newest){newest=row.stamp; direction=d;}
        }
      shown=newest>=0; fit=shown; field=1;
      if(shown) Seed(1-direction); // PlanOpen supplies the missing side of a one-way import.
     }
   void Seed(int d)
     {
      if(levels[d].entry>0) return;
      MqlTick q;
      bool quoted=SymbolInfoTick(symbol,q) && q.bid>0 && q.ask>0;
      double last=quoted?0:iClose(symbol,_Period,0);
      double quote=quoted?(d==0?q.ask:q.bid):last;
      double risk=InpManSL>0?InpManSL:(nas?20:50),sign=d==0?1:-1;
      double a=0,b=0;
      if(symbol==_Symbol){a=g_planSeedTop[d];b=g_planSeedBot[d];}
      else {a=ReplayPeer::g_planSeedTop[d];b=ReplayPeer::g_planSeedBot[d];}
      // Match PlanEnsure: one tick beyond the zone, or straddle the market.
      bool zone=a>b && b>0;
      if(!zone && quote<=0) return;
      double entry=Price(zone?(d==0?a:b):quote+sign*risk/2);
      double stop=Price(zone?(d==0?b-tick:a+tick):quote-sign*risk/2);
      if(entry<=0 || stop<=0 || entry==stop) return;
      levels[d].entry=entry; levels[d].sl=stop;
      levels[d].tp=Target(d,entry,stop);
     }
   // Fields 0,1,2,3 are entry, stop, target and whole plan. The origin is
   // the mouse-down snapshot so dropped intermediate frames cannot add drift.
   bool Move(const ReplayLevels &origin,int d,int part,double delta)
     {
      if(d<0 || d>1 || part<0 || part>3 || tick<=0 || !MathIsValidNumber(delta)) return false;
      ReplayLevels p=origin;
      delta=MathRound(delta/tick)*tick;
      if(part==0 || part==3) p.entry=Price(p.entry+delta);
      if(part==1 || part==3) p.sl=Price(p.sl+delta);
      if(part==2 && delta!=0) p.customTP=true;
      if(!p.customTP) p.tp=Target(d,p.entry,p.sl);
      else if(part==2 || part==3) p.tp=Price(p.tp+delta);
      if(p.entry<=0 || p.sl<=0 || (d==0 ? p.sl>=p.entry : p.sl<=p.entry)) return false;
      if((p.customTP && p.tp<=0) || (p.tp>0 && (d==0 ? p.tp<=p.entry : p.tp>=p.entry))) return false;
      levels[d]=p;
      return true;
     }
   void Action(int op)
     {
      if(op==0)
        {
         shown=!shown; fit=shown;
         if(shown){Seed(0); Seed(1);}
         return;
        }
      if(op==1){fit=!fit; shown=true; Seed(0); Seed(1); return;}
      if(!shown) { shown=true; fit=true; } // Editing an open plan preserves the chosen price scale.
      if(op==2) {direction=1-direction; field=1;}
      Seed(0); Seed(1);
      if(op==3) field=field==0?1:0;
      if(op==4) field=field==3?1:3;
      if(op==7) field=2;
      if(op!=5 && op!=6) return;
      if(tick<=0) return;
      double step=InpNudge>0?InpNudge:(nas?2:5);
      double delta=(op==5?-1:1)*MathMax(1,MathRound(step/tick))*tick;
      Move(levels[direction],direction,field,delta);
     }
   void Range(double &hi,double &lo)
     {
      if(!shown || !fit) return;
      for(int i=0;i<2;i++)
        {
         if(levels[i].entry<=0) continue;
         hi=MathMax(hi,MathMax(levels[i].entry,levels[i].sl));
         lo=MathMin(lo,MathMin(levels[i].entry,levels[i].sl));
         if(levels[i].tp>0){hi=MathMax(hi,levels[i].tp); lo=MathMin(lo,levels[i].tp);}
        }
     }
   // P0 header (even for a closed planner) and P1 rows share the rectangle
   // layout's absolute canvas coordinates. No live orders use this channel.
   string Handles(int left,int right,int top,int bottom,double high,double scale)
     {
      string data="P0|"+epoch+"|"+(string)top+"|"+(string)bottom+"\r\n";
      if(!shown || scale<=0) return data;
      for(int d=0;d<2;d++)
        {
         ReplayLevels p=levels[d];
         if(p.entry<=0) continue;
         int en=top+(int)MathRound((high-p.entry)*scale);
         int sl=top+(int)MathRound((high-p.sl)*scale);
         int tp=p.tp>0 ? top+(int)MathRound((high-p.tp)*scale) : en;
         data+="P1|"+(string)d+"|"+(d==direction?"1":"0")+"|"+(string)left+"|"+(string)right+"|"+
               (string)en+"|"+(string)sl+"|"+(string)tp+"|"+DoubleToString(1.0/scale,14)+"|"+
               DoubleToString(p.entry,digits)+"|"+DoubleToString(p.sl,digits)+"|"+DoubleToString(p.tp,digits)+"\r\n";
        }
      return data;
     }

   // A confirmed order consumes the plan, as PlanCancel() does for live orders.
   void Hide() { shown=false; fit=false; }
   void NewEpoch()
     {
      epoch=(string)GetMicrosecondCount();
      gesture=""; lastEdit=""; holdUntil=0; keepFrame=false;
     }
   bool PollDrag(ReplayFeed &feed)
     {
      // Atomic replace, no read/delete race with a newer mouse-up.
      string path="TN-plan-"+symbol+".edit";
      if(!FileIsExist(path,FILE_COMMON)) return false;
      int f=FileOpen(path,FILE_COMMON|FILE_READ|FILE_TXT|FILE_ANSI|FILE_SHARE_READ|FILE_SHARE_WRITE);
      if(f==INVALID_HANDLE) return false;
      string line=FileReadString(f);
      FileClose(f);
      if(line==lastEdit) return false;
      lastEdit=line;
      string v[];
      if(StringSplit(line,'|',v)!=9 || v[0]!="P1" || v[1]!=feed.session || v[2]!=feed.version ||
         v[3]!=epoch || v[4]=="" || (v[8]!="up" && v[8]!="move")) return false;
      if(v[6]=="toggle" || v[6]=="fit")
        {
         if(v[8]!="up") return false;
         Action(v[6]=="toggle" ? 0 : 1);
         NewEpoch();
         return true;
        }
      if(!shown || (v[5]!="0" && v[5]!="1") || (v[6]!="0" && v[6]!="1" && v[6]!="2" && v[6]!="3")) return false;
      int d=(int)StringToInteger(v[5]),part=(int)StringToInteger(v[6]);
      if(gesture!=v[4])
        {
         gesture=v[4]; dragOrigin=levels[d]; dragSide=d; dragPart=part;
        }
      if(d!=dragSide || part!=dragPart || dragOrigin.entry<=0) return false;
      bool done=v[8]=="up";
      holdUntil=done ? 0 : GetTickCount64()+1500;
      double delta=StringToDouble(v[7]);
      bool valid=Move(dragOrigin,d,part,delta);
      direction=d; field=part;
      if(done)
        {
         gesture="";
         keepFrame=valid && fit;
         PrintFormat("Dual P %s %s part=%d %s E=%s SL=%s TP=%s",symbol,d==0?"BUY":"SELL",part,
                     valid?"applied":"invalid",DoubleToString(levels[d].entry,digits),
                     DoubleToString(levels[d].sl,digits),DoubleToString(levels[d].tp,digits));
        }
      return true;
     }
   // Fitting an extreme TP immediately after a drag would put it right
   // back against the edge. Keep the frame while the same bar still fits.
   void KeepScale(double &high,double &scale,double hi,double lo,int height,int step,datetime bar)
     {
      bool same=previousScale>0 && previousHeight==height && previousStep==step;
      bool inside=same && hi<=previousHigh && lo>=previousHigh-height/previousScale;
      if(same && (holdUntil>GetTickCount64() || (keepFrame && previousBar==bar && inside)))
        {
         high=previousHigh; scale=previousScale;
         return;
        }
      keepFrame=false;
      previousHigh=high; previousScale=scale;
      previousHeight=height; previousStep=step; previousBar=bar;
     }
  };
ReplayPlanner planners[2];
int replayFocus=0,replayZoom=0,replayNativeScale=-1;
int ReplayBarStep(int span,int zoom)
  {
   // Nine base pixels keep -3 and -4 distinct even on the narrowest pane.
   int base=(int)MathMax(9,MathMin(16,span/54));
   return (int)MathMax(3,MathMin(span/12,MathRound(base*MathPow(1.35,zoom))));
  }
void ReplayZoom(int move)
  {
   replayZoom=(int)MathMax(-4,MathMin(4,replayZoom+move));
  }
bool ReplayKey(int key,bool repeat)
  {
   if(replayActive && (key=='B' || key=='S')) return true; // DualDNA owns B/S, never fall through to the main chart.
   if(!replayActive || replayW<=0) return false;
   if(key=='P')
     {
      if(!repeat){planners[replayFocus].Action(0); planners[replayFocus].NewEpoch();}
      return true;
     }
   if(key==37 || key==39){replayFocus=key==37?0:1; return true;}
   if(!planners[replayFocus].shown) return false;
   int op=key=='1'?3:key=='2'?2:key=='3'?4:key=='4'?7:key==38?6:key==40?5:-1;
   if(op<0) return false;
   if(!repeat || op==5 || op==6) planners[replayFocus].Action(op);
   return true;
  }
void ReplayTools(int side,int width)
  {
   int x=side*width+5;
   ReplayButton(10+2*side,x,26,"-",C'30,86,119',28);
   ReplayButton(11+2*side,x+30,26,"+",C'30,86,119',28);
   if(tvEnabled) ReplayButton(30+side,side*width+width-41,26,"TV",C'43,72,103',36);
  }
void ReplayControls()
  {
   for(int side=0;tvEnabled && side<2;side++)
     {
      string name=replayPrefix+(string)(30+side);
      if(!ObjectGetInteger(0,name,OBJPROP_STATE)) continue;
      ObjectSetInteger(0,name,OBJPROP_STATE,false);
      replayFocus=side;
      string previous=feeds[side].version;
      feeds[side].version="";
      feeds[side].Read(iTime(_Symbol,_Period,0));
      if(feeds[side].version=="") feeds[side].version=previous;
      else {planners[side].revision=""; planners[side].Import(feeds[side]);}
     }
   int scale=(int)ChartGetInteger(0,CHART_SCALE);
   if(replayNativeScale>=0 && scale!=replayNativeScale) ReplayZoom(scale-replayNativeScale);
   replayNativeScale=scale;
   for(int i=0;i<4;i++)
     {
      string n=replayPrefix+(string)(10+i);
      if(!ObjectGetInteger(0,n,OBJPROP_STATE)) continue;
      ObjectSetInteger(0,n,OBJPROP_STATE,false);
      replayFocus=i/2;
      ReplayZoom(i%2==0?-1:1);
     }
  }
