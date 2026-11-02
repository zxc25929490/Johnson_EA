// Display-only overlay. EA supplies threshold events; this indicator never trades.
#property version "1.02"
#property indicator_chart_window
#property indicator_buffers 5
#property indicator_plots 1
#property indicator_type1 DRAW_COLOR_CANDLES
#property indicator_color1 C'0,230,150',C'255,90,90',clrWhite
#property indicator_label1 "Speed Open;Speed High;Speed Low;Speed Close"
#include "TickSpeedStyle_MT5.mqh"
input string InpOverlayName="Mamba Tick Candles";
input double InpOverlayPoint=1.0;
input double InpOverlayThreshold=10.0;
double O[],H[],L[],C[],Colors[];
datetime g_stateBar=0,g_paintedBar=0;
int g_stateDirection=0;
long g_testerLastMsc=0;
double g_testerLastPx=0;
int g_testerLastDirection=0;

// Tester indicators cannot receive OnChartEvent, so sample simulated ticks here.
// Match the EA's timestamps, bid price, strict threshold and unchanged-price rule.
void SpeedTesterUpdate(datetime stamp)
  {
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol,tk)) return;
   if(g_testerLastMsc!=0 && tk.time_msc==g_testerLastMsc) return;
   double speed=0;
   bool has=g_testerLastMsc>0;
   if(has)
     {
      g_testerLastDirection=SpeedTickDirection(tk.bid,g_testerLastPx,g_testerLastDirection);
      double pts=MathAbs(tk.bid-g_testerLastPx)/(InpOverlayPoint>0 ? InpOverlayPoint : 1.0);
      double seconds=MathMax((tk.time_msc-g_testerLastMsc)/1000.0,0.001);
      speed=pts/seconds;
     }
   g_testerLastMsc=tk.time_msc; g_testerLastPx=tk.bid;
   g_stateBar=stamp;
   g_stateDirection=has ? SpeedHighlightDirection(speed,InpOverlayThreshold,g_testerLastDirection) : 0;
  }

void SpeedClearPaint()
  {
   if(g_paintedBar<=0) return;
   int index=iBarShift(_Symbol,_Period,g_paintedBar,true);
   if(index>=0 && index<ArraySize(O))
     { O[index]=EMPTY_VALUE; H[index]=EMPTY_VALUE; L[index]=EMPTY_VALUE; C[index]=EMPTY_VALUE; }
   g_paintedBar=0;
  }
void SpeedSetBar(int i,double open,double high,double low,double close)
  {
   O[i]=open; H[i]=high; L[i]=low; C[i]=close;
   int direction=g_stateDirection;
   g_paintedBar=g_stateBar;
   Colors[i]=direction>0 ? 0 : (direction<0 ? 1 : 2);
  }
int OnInit()
  {
   SetIndexBuffer(0,O,INDICATOR_DATA); SetIndexBuffer(1,H,INDICATOR_DATA);
   SetIndexBuffer(2,L,INDICATOR_DATA); SetIndexBuffer(3,C,INDICATOR_DATA);
   SetIndexBuffer(4,Colors,INDICATOR_COLOR_INDEX);
   ArraySetAsSeries(O,true); ArraySetAsSeries(H,true); ArraySetAsSeries(L,true);
   ArraySetAsSeries(C,true); ArraySetAsSeries(Colors,true);
   PlotIndexSetDouble(0,PLOT_EMPTY_VALUE,EMPTY_VALUE);
   PlotIndexSetInteger(0,PLOT_SHOW_DATA,false);
   PlotIndexSetInteger(0,PLOT_LINE_COLOR,0,SpeedDirectionColor(1));
   PlotIndexSetInteger(0,PLOT_LINE_COLOR,1,SpeedDirectionColor(-1));
   PlotIndexSetInteger(0,PLOT_LINE_COLOR,2,SpeedDirectionColor(0));
   IndicatorSetString(INDICATOR_SHORTNAME,InpOverlayName);
   IndicatorSetInteger(INDICATOR_DIGITS,_Digits);
   return INIT_SUCCEEDED;
  }
int OnCalculate(const int rates_total,const int prev_calculated,const datetime &time[],
                const double &open[],const double &high[],const double &low[],const double &close[],
                const long &tick_volume[],const long &volume[],const int &spread[])
  {
   ArraySetAsSeries(time,true); ArraySetAsSeries(open,true); ArraySetAsSeries(high,true);
   ArraySetAsSeries(low,true); ArraySetAsSeries(close,true);
   if(prev_calculated==0)
     {
      ArrayInitialize(O,EMPTY_VALUE); ArrayInitialize(H,EMPTY_VALUE);
      ArrayInitialize(L,EMPTY_VALUE); ArrayInitialize(C,EMPTY_VALUE);
     }
   // Remove the prior overlay even after a bar rollover shifts it into history.
   SpeedClearPaint();
   if(MQLInfoInteger(MQL_TESTER) && rates_total>0) SpeedTesterUpdate(time[0]);
   if(rates_total>0 && g_stateBar==time[0] && g_stateDirection!=0)
      SpeedSetBar(0,open[0],high[0],low[0],close[0]);
   return rates_total;
  }
void OnChartEvent(const int id,const long &lparam,const double &dparam,const string &sparam)
  {
   if(id!=CHARTEVENT_CUSTOM+MAMBA_SPEED_EVENT || sparam!=MAMBA_SPEED_TAG || lparam<=0) return;
   datetime stamp=(datetime)lparam;
   // A queued event for a closed bar must never paint historical candles.
   if(stamp!=iTime(_Symbol,_Period,0)) return;
   SpeedClearPaint();
   g_stateBar=stamp;
   g_stateDirection=(int)dparam;
   MqlRates bar[1];
   if(g_stateDirection!=0 && ArraySize(O)>0 && CopyRates(_Symbol,_Period,0,1,bar)==1 && bar[0].time==stamp)
      SpeedSetBar(0,bar[0].open,bar[0].high,bar[0].low,bar[0].close);
   ChartRedraw();
  }
