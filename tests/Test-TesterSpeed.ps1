$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot '..'
$style=[IO.File]::ReadAllText((Join-Path $root 'TickSpeedStyle_MT5.mqh'))
$direction=[regex]::Match($style,'(?s)int SpeedTickDirection\(.*?(?=\r?\ncolor SpeedDirectionColor)').Value.Replace('int SpeedTickDirection(', 'static int SpeedTickDirection(')
$threshold=[regex]::Match($style,'(?s)int SpeedHighlightDirection\(.*?(?=\r?\n#endif)').Value.Replace('int SpeedHighlightDirection(', 'static int SpeedHighlightDirection(')
$indicator=[IO.File]::ReadAllText((Join-Path $root 'TickSpeedCandles.mq5'))
$sample=[regex]::Match($indicator,'(?s)void SpeedTesterUpdate\(.*?(?=\r?\nvoid SpeedClearPaint)').Value
if(!$sample){throw 'Missing production tester sampler'}
$sample=$sample.Replace('void SpeedTesterUpdate(datetime stamp)','public static void SpeedTesterUpdate(long stamp)').Replace('_Symbol,tk)','_Symbol,out tk)')
$shim=@'
using System;
public static class TesterSpeedProbe {
 struct MqlTick { public long time_msc; public double bid; }
 const string _Symbol="TEST";
 public static long g_testerLastMsc=0,g_stateBar=0,Clock=1000;
 public static double g_testerLastPx=0,Price=100,InpOverlayPoint=1,InpOverlayThreshold=10;
 public static int g_testerLastDirection=0,g_stateDirection=0;
 static bool SymbolInfoTick(string s,out MqlTick t){t=new MqlTick{time_msc=Clock,bid=Price};return true;}
 static double MathAbs(double v){return Math.Abs(v);}
 static double MathMax(double a,double b){return Math.Max(a,b);}
'@
Add-Type -TypeDefinition ($shim+$direction+$threshold+$sample+'}')
$cases=@(
 @(1000,100,600,0), # first tick must stay native
 @(1100,102,600,1), # 20 pts/s up
 @(1200,100,600,-1), # 20 pts/s down in same candle
 @(2200,110,600,0), # equals threshold: native
 @(3200,119,600,0), # below threshold: native
 @(3300,121,600,1),
 @(3400,119,900,-1), # new candle only
 @(4400,119,900,0), # no price change clears color, remembers direction
 @(4400,130,900,0) # repeated timestamp must match EA and ignore duplicate
)
foreach($case in $cases) {
 [TesterSpeedProbe]::Clock=$case[0];[TesterSpeedProbe]::Price=$case[1]
 [TesterSpeedProbe]::SpeedTesterUpdate($case[2])
 if([TesterSpeedProbe]::g_stateDirection -ne $case[3]){throw "Wrong tester color at $($case[0])"}
 if([TesterSpeedProbe]::g_stateBar -ne $case[2]){throw 'Wrong candle timestamp'}
}
[TesterSpeedProbe]::InpOverlayPoint=2
[TesterSpeedProbe]::Clock=4500;[TesterSpeedProbe]::Price=121
[TesterSpeedProbe]::SpeedTesterUpdate(900)
if([TesterSpeedProbe]::g_stateDirection -ne 0){throw 'Custom point size ignored'}
[TesterSpeedProbe]::InpOverlayThreshold=5
[TesterSpeedProbe]::Clock=4600;[TesterSpeedProbe]::Price=123
[TesterSpeedProbe]::SpeedTesterUpdate(900)
if([TesterSpeedProbe]::g_stateDirection -ne 1){throw 'Custom threshold ignored'}
if(!$indicator.Contains('if(MQLInfoInteger(MQL_TESTER) && rates_total>0) SpeedTesterUpdate(time[0]);')){throw 'Sampler not connected to tester OnCalculate'}
$overlay=[IO.File]::ReadAllText((Join-Path $root 'TickSpeedOverlay_MT5.mqh'))
if(!$overlay.Contains('g_speedIndicatorName,InpSpeedPoint,InpSpeedThr)')){throw 'EA threshold/point not passed to indicator'}
# Dual replay draws its own candles on a canvas over the chart, so the overlay indicator is hidden there.
# The newest candle in each pane takes the same up/down colour by the same strict threshold.
$view=[IO.File]::ReadAllText((Join-Path $root 'ReplayView_MT5.mqh'))
$pick=[regex]::Match($view,'(?s)int ReplaySpeedHighlight\(.*?(?=\r?\nvoid ReplayPane)').Value
if(!$pick){throw 'Missing replay candle highlight rule'}
$pick=$pick.Replace('int ReplaySpeedHighlight(','public static int ReplaySpeedHighlight(')
$replayShim=@'
public static class ReplaySpeedProbe {
 public static bool InpSpeedShow=true;
 public static double InpSpeedThr=10;
 const double EMPTY_VALUE=double.MaxValue;
'@
Add-Type -TypeDefinition ($replayShim+$threshold+$pick+'}')
$replayCases=@(
 @($true,20.0,1,1), @($true,20.0,-1,-1), @($true,10.0,1,0), @($true,5.0,-1,0),
 @($false,20.0,1,0) # an older candle, or a pane without its current bar, keeps the native colours
)
foreach($case in $replayCases){
 if([ReplaySpeedProbe]::ReplaySpeedHighlight($case[0],$case[1],$case[2]) -ne $case[3]){throw "Wrong replay candle highlight for $($case -join ',')"}
}
if([ReplaySpeedProbe]::ReplaySpeedHighlight($true,[double]::MaxValue,1) -ne 0){throw 'No tick yet must stay native'}
[ReplaySpeedProbe]::InpSpeedShow=$false
if([ReplaySpeedProbe]::ReplaySpeedHighlight($true,20.0,1) -ne 0){throw 'Speed display off must stay native'}
if(!$view.Contains('int hot=ReplaySpeedHighlight(i==n-1 && rates[i].time==end,speed,peer?replayDirection:g_lastDir);')){throw 'Replay candles do not use the highlight rule'}
if(!$view.Contains('ColorToARGB(SpeedDirectionColor(hot))')){throw 'Replay highlight must use the live overlay colours'}
Write-Output 'PASS: production tester sampler works without chart events; up/down, strict threshold, reset, rollover, duplicate timestamps and custom inputs match EA rules; dual replay candles highlight like live. No orders sent.'
