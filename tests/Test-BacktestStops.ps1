# Backtest mode stop = P distance (InpManSL without P) + spread at send, like live FILL_DISTANCE; live code paths unchanged.
# Executes production BacktestStopLevels / SpreadOrderLevels; never connects to MT5 or sends orders.
$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot '..'
$source=[IO.File]::ReadAllText((Join-Path $root 'SpreadStops_MT5.mqh'))
$body=[regex]::Match($source,'(?s)bool SpreadOrderLevels\(.*').Value
if(!$body.Contains('bool BacktestStopLevels(')){throw 'Production BacktestStopLevels not found'}
$body=$body.Replace('bool SpreadOrderLevels(','public static bool SpreadOrderLevels(').Replace('void SpreadPreviewLevels(','public static void SpreadPreviewLevels(').Replace('bool BacktestStopLevels(','public static bool BacktestStopLevels(')
foreach($name in @('sl','tp','stopOffset','riskEntry','riskStop','distance')){$body=$body.Replace("double &$name","out double $name")}
$body=$body.Replace(',sl,tp,stopOffset)',',out sl,out tp,out stopOffset)')
$prefix=@'
using System;
public static class BacktestStopProbe {
 static bool MathIsValidNumber(double v){return !double.IsNaN(v)&&!double.IsInfinity(v);}
 static double MathFloor(double v){return Math.Floor(v);}
 static double MathCeil(double v){return Math.Ceiling(v);}
 static double MathAbs(double v){return Math.Abs(v);}
 static double MathRound(double v){return Math.Round(v,MidpointRounding.AwayFromZero);}
 static double NormalizeDouble(double v,int d){return Math.Round(v,d,MidpointRounding.AwayFromZero);}
'@
Add-Type -TypeDefinition ($prefix+$body+"`n}")
$checks=0
function Stop($buy,$bid,$ask,$entry,$stop,$fallback) {
 [double]$d=0;[double]$sl=0;[double]$off=0
 $ok=[BacktestStopProbe]::BacktestStopLevels($buy,$bid,$ask,$entry,$stop,$fallback,0.01,2,[ref]$d,[ref]$sl,[ref]$off)
 return @{ok=$ok;d=[Math]::Round($d,2);sl=[Math]::Round($sl,2);off=[Math]::Round($off,2)}
}
function Expect($name,$got,$ok,$d,$sl,$off) {
 $script:checks++
 if($got.ok -ne $ok -or $got.d -ne $d -or $got.sl -ne $sl -or $got.off -ne $off){
  throw "$name expected ok=$ok d=$d sl=$sl off=$off, got ok=$($got.ok) d=$($got.d) sl=$($got.sl) off=$($got.off)"
 }
}
# US30-like quote: Bid 44000.00, Ask 44002.00 (spread 2).
# With P: distance is the P box (entry - stop), BUY stops at Bid - D = fill(Ask) - D - spread.
Expect 'BUY with P' (Stop $true 44000 44002 44010 43980 40) $true 30 43970 2
# SELL with P: Bid + D + spread = fill(Bid) + D + spread.
Expect 'SELL with P' (Stop $false 44000 44002 43990 44015 40) $true 25 44027 2
# Without P: InpManSL (40) + spread.
Expect 'BUY without P' (Stop $true 44000 44002 0 0 40) $true 40 43960 2
Expect 'SELL without P' (Stop $false 44000 44002 0 0 40) $true 40 44042 2
# A P box drawn the wrong way round for the side is not a distance: fall back to InpManSL.
Expect 'BUY with reversed P' (Stop $true 44000 44002 43980 44010 40) $true 40 43960 2
# No P and InpManSL 0: no stop, as before (order may still be sent without SL).
Expect 'no distance' (Stop $true 44000 44002 0 0 0) $true 0 0 0
# Broken quote: refuse.
Expect 'bad quote' (Stop $true 0 44002 0 0 40) $false 40 0 0

# Wiring: only the backtest branch uses it; live branches and inputs stay as they were.
$ea=[IO.File]::ReadAllText((Join-Path $root 'MambaFx_SR_v9_EA.mq5'))
$panel=[IO.File]::ReadAllText((Join-Path $root 'TradingPanel_MT5.mqh'))
$manual=[regex]::Match($ea,'(?s)void ManualOpen\(.*?(?=void ManualBreakeven)').Value
foreach($required in @(
 'bool fixedRisk=InpFixedRisk && !InpBacktestMode;',
 'bool spreadStops=fixedRisk && InpSpreadStops;',
 'else if(InpBacktestMode)',
 'BacktestStopLevels(buy,quote.bid,quote.ask,g_planMode ? g_planEntries[side] : 0,g_planMode ? g_planStops[side] : 0,',
 'InpManSL,tick,_Digits,planDistance,sl,stopOffset)',
 'follow=sl>0;',
 'execution.targetRR=(fixedRisk || (InpBacktestMode && sl>0)) && rr>0 ? rr : 0;')) {
 $script:checks++
 if(!$manual.Contains($required)){throw "ManualOpen missing: $required"}
}
# Backtest branch comes after both live branches, so live never reaches it.
if($manual.IndexOf('else if(InpBacktestMode)') -lt $manual.IndexOf('else if(fixedRisk)')){throw 'Backtest branch must follow the live branches'}
if($manual.Contains('RiskLots(') -and [regex]::Match($manual,'(?s)else if\(InpBacktestMode\).*?else if\(InpManSL>0\)').Value.Contains('RiskLots(')){throw 'Backtest must keep fixed lots'}
# P is available in backtest; live keeps the old condition (fixed risk or a TradingView session).
if(!$panel.Contains('bool PlanAvailable() { return g_tvPlanSession || InpBacktestMode || InpFixedRisk; }')){throw 'P not available in backtest'}
# The P caption shows the fixed backtest lots, not risk-sized lots.
if(!$panel.Contains('if(InpBacktestMode) { lots=InpBacktestLots; valid=true; why=""; }')){throw 'P caption must show fixed backtest lots'}
$checks+=3
Write-Output "PASS: $checks backtest stop checks (P or InpManSL distance + spread, fixed lots, live paths unchanged)."
