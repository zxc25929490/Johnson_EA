#include "TickSpeedStyle_MT5.mqh"
#resource "TickSpeedCandles.ex5"
int g_speedIndicator=INVALID_HANDLE;
string g_speedIndicatorName="";
ulong g_speedLastCheck=0;
uint g_speedInstance=0;
void SpeedOverlayDeinit()
  {
   if(g_speedIndicatorName!="") ChartIndicatorDelete(0,0,g_speedIndicatorName);
   if(g_speedIndicator!=INVALID_HANDLE) IndicatorRelease(g_speedIndicator);
   g_speedIndicator=INVALID_HANDLE;
   g_speedIndicatorName="";
  }
void SpeedOverlayInit()
  {
   SpeedOverlayDeinit();
   g_speedLastCheck=GetTickCount64();
   if(!InpSpeedShow || (MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE))) return;
   // ChartPeriod is the current chart target; _Period can lag while MT5 switches periods.
   string symbol=ChartSymbol(0);
   ENUM_TIMEFRAMES period=ChartPeriod(0);
   g_speedInstance++;
   // A fresh parameter signature avoids reusing a prior timeframe's cached calculation block.
   g_speedIndicatorName="Mamba Tick Candles "+(string)ChartID()+" "+(string)g_speedLastCheck+"_"+(string)g_speedInstance;
   ResetLastError();
   g_speedIndicator=iCustom(symbol,period,"::TickSpeedCandles.ex5",g_speedIndicatorName,InpSpeedPoint,InpSpeedThr);
   if(g_speedIndicator==INVALID_HANDLE || !ChartIndicatorAdd(0,0,g_speedIndicator))
     {
      int error=GetLastError();
      PrintFormat("[Mamba speed] overlay retry pending: error=%d symbol=%s period=%s",error,symbol,EnumToString(period));
      SpeedOverlayDeinit();
     }
  }
void SpeedOverlayEnsure()
  {
   if(!InpSpeedShow || (MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE))) return;
   ulong now=GetTickCount64();
   if(now-g_speedLastCheck<2000) return;
   g_speedLastCheck=now;
   bool attached=false;
   if(g_speedIndicator!=INVALID_HANDLE)
      for(int i=ChartIndicatorsTotal(0,0)-1;i>=0;i--)
         if(ChartIndicatorName(0,0,i)==g_speedIndicatorName) { attached=true; break; }
   if(!attached) SpeedOverlayInit();
  }
