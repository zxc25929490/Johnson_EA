# Execute production BreakSimStep (with production SpreadOrderLevels) on synthetic ticks; never sends orders.
$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot '..'
$sim=[IO.File]::ReadAllText((Join-Path $root 'BreakoutSim_MT5.mqh'))
$spread=[IO.File]::ReadAllText((Join-Path $root 'SpreadStops_MT5.mqh'))
$levels=[regex]::Match($spread,'(?s)bool SpreadOrderLevels\(.*?(?=\r?\nvoid SpreadPreviewLevels)').Value
$levels=$levels.Replace('bool SpreadOrderLevels(','public static bool SpreadOrderLevels(').Replace('double &sl','out double sl').Replace('double &tp','out double tp').Replace('double &stopOffset','out double stopOffset')
$record=[regex]::Match($sim,'(?s)struct BreakSim\s*\{(.*?)\};').Groups[1].Value
$record=[regex]::Replace($record,'(?m)^\s*(long|bool|double|int|string) ',' public $1 ')
$body=[regex]::Match($sim,'(?s)int BreakSimExit\(.*?(?=\r?\n// ---------- MT5 side)').Value
if(!$levels -or !$record -or !$body){throw 'Production simulation code not found'}
$body=$body.Replace('BreakSim &s','BreakSim s').Replace('s.digits,sl,tp,off)','s.digits,out sl,out tp,out off)')
$body=[regex]::Replace($body,'(?m)^int (BreakSim\w+)\(','public static int $1(')
$shim=@'
using System;
public static class SimProbe {
 public class BreakSim { RECORD }
 const int BS_NONE=0,BS_ENTRY=1,BS_BE=2,BS_EXIT=3,BS_NOTRIGGER=4;
 static bool MathIsValidNumber(double v){return !double.IsNaN(v)&&!double.IsInfinity(v);}
 static double MathFloor(double v){return Math.Floor(v);}
 static double MathCeil(double v){return Math.Ceiling(v);}
 static double MathRound(double v){return Math.Round(v,MidpointRounding.AwayFromZero);}
 static double NormalizeDouble(double v,int d){return Math.Round(v,d,MidpointRounding.AwayFromZero);}
'@
Add-Type -TypeDefinition ($shim.Replace('RECORD',$record)+$levels+"`n"+$body+"`n}")
$checks=0
$END=1800000; $CLOSE=20000000
function New-Sim([bool]$follow=$true){
 $s=New-Object 'SimProbe+BreakSim'
 # US30-like plan: BUY above 52000 (stop 51950), SELL below 51900 (stop 51950). 3R, BE at 1R.
 $s.buyEntry=52000; $s.buyStop=51950; $s.sellEntry=51900; $s.sellStop=51950
 $s.rr=3; $s.beR=1; $s.beOff=0; $s.tick=0.01; $s.digits=2; $s.follow=$follow; $s.side=-1; $s.reason=''
 return $s
}
function Step($s,$bid,$ask,$msc){ return [SimProbe]::BreakSimStep($s,$bid,$ask,$msc,$END,$CLOSE) }
function Expect($name,$cond){ $script:checks++; if(!$cond){throw "Failed: $name"} }
function Near($a,$b){ [Math]::Abs($a-$b) -lt 1e-6 }

# 1. BUY breakout, breakeven at 1R, then 3R target. Spread 2: risk = 50 + 2 (lots sized from the stop sent).
$s=New-Sim
Expect 'Inside the range: nothing' ((Step $s 51990 51992 1000) -eq 0)
Expect 'BUY trigger on Bid crossing the line' ((Step $s 52000 52002 2000) -eq 1)
Expect 'BUY fill at Ask, SL on the chart line, TP 3x chart distance' ($s.side -eq 0 -and (Near $s.fill 52002) -and (Near $s.sl 51950) -and (Near $s.tp 52150) -and (Near $s.risk 52))
Expect 'No exit on the entry tick' (-not $s.done)
Expect 'Breakeven at +1R measured on Bid from the fill' ((Step $s 52054 52056 3000) -eq 2 -and (Near $s.sl 52002) -and $s.be)
Expect 'Target' ((Step $s 52150 52152 4000) -eq 3 -and $s.reason -eq 'target' -and (Near $s.r ((52150-52002)/52)))
Expect 'MFE recorded' ($s.mfe -gt 2.8)
Expect 'Done ignores later ticks' ((Step $s 51000 51002 5000) -eq 0)

# 2. SELL breakout stopped: SL is on Ask (chart stop + spread), loss is exactly -1R.
$s=New-Sim
Expect 'SELL trigger' ((Step $s 51900 51902 1000) -eq 1 -and $s.side -eq 1 -and (Near $s.fill 51900) -and (Near $s.sl 51952) -and (Near $s.risk 52))
Expect 'SELL TP on Ask' (Near $s.tp 51752)
Expect 'Bid at the chart stop with the same spread triggers the stop' ((Step $s 51950 51952 2000) -eq 3 -and $s.reason -eq 'stop' -and (Near $s.r -1))

# 3. Breakeven exit after 1R.
$s=New-Sim
[void](Step $s 52000 52002 1000); [void](Step $s 52054 52056 2000)
Expect 'Breakeven exit is 0R' ((Step $s 52002 52004 3000) -eq 3 -and $s.reason -eq 'breakeven' -and (Near $s.r 0))
Expect 'MAE stays at 0 or above the stop' ($s.mae -ge -1)

# 4. Gap through the stop exits at the worse Bid.
$s=New-Sim
[void](Step $s 52000 52002 1000)
Expect 'Gap stop' ((Step $s 51930 51932 2000) -eq 3 -and $s.r -lt -1 -and (Near $s.r ((51930-52002)/52)))

# 5. No breakout before the trigger window ends.
$s=New-Sim
Expect 'No trigger' ((Step $s 51950 51952 ($END+1)) -eq 4 -and $s.reason -eq 'no_trigger' -and $s.side -lt 0)

# 6. Time exit.
$s=New-Sim
[void](Step $s 52000 52002 1000)
Expect 'Time exit at market' ((Step $s 52030 52032 $CLOSE) -eq 3 -and $s.reason -eq 'time' -and (Near $s.r (28/52)))

# 7. Crossed plan (both lines satisfied by one quote) is refused.
$s=New-Sim; $s.sellEntry=52100; $s.sellStop=52150
Expect 'Both sides' ((Step $s 52050 52052 1000) -eq 4 -and $s.reason -eq 'both_sides')

# 8. Absolute stop mode keeps the planned stop when the breakout tick is past the line.
$s=New-Sim $false
[void](Step $s 52010 52012 1000)
Expect 'Absolute stop' ((Near $s.sl 51950) -and (Near $s.risk 62) -and (Near $s.tp (52010+3*60)))

# 9. Custom P target is used as drawn (BUY on Bid).
$s=New-Sim; $s.buyCustom=$true; $s.buyTP=52100
[void](Step $s 52000 52002 1000)
Expect 'Custom TP' (Near $s.tp 52100)

# 10. A missing side never triggers; invalid quotes are ignored.
$s=New-Sim; $s.sellEntry=0
Expect 'Missing SELL side' ((Step $s 51800 51802 1000) -eq 0 -and $s.side -lt 0)
Expect 'Ask below Bid ignored' ((Step $s 52000 51999 1000) -eq 0)
Expect 'NaN ignored' ((Step $s ([double]::NaN) 52002 1000) -eq 0)

# 11. BE disabled: a 1R excursion back to entry is not an exit.
$s=New-Sim; $s.beR=0
[void](Step $s 52000 52002 1000); [void](Step $s 52054 52056 2000)
Expect 'No breakeven when off' ((Step $s 52002 52004 3000) -eq 0 -and -not $s.be)

# File layout: 39 columns and the restore reads the plan columns it writes.
$header=[regex]::Match($sim,'(?s)string BreakSimHeader\(\)\s*\{\s*return (.*?);').Groups[1].Value
$names=([regex]::Matches($header,'"([^"]*)"')|%{$_.Groups[1].Value}) -join '' -split '\\t'
Expect 'Header has 39 columns' ($names.Count -eq 39)
$map=@{7='buy_entry';8='buy_sl';9='buy_tp';10='sell_entry';11='sell_sl';12='sell_tp';13='rr';14='sl_mode';15='be_r';6='capture'}
foreach($k in $map.Keys){ Expect "Restore column $k is $($map[$k])" ($names[$k] -eq $map[$k]) }
Expect 'Restore requires 39 fields' ($sim.Contains("StringSplit(FileReadString(h),'\t',f)<39"))
# Wiring
$ea=[IO.File]::ReadAllText((Join-Path $root 'MambaFx_SR_v9_EA.mq5'))
Expect 'Included' ($ea.Contains('#include "BreakoutSim_MT5.mqh"'))
$tick=[regex]::Match($ea,'(?s)void OnTick\(\).*?\n  \}').Value
Expect 'Runs after LOCAL in OnTick' ($tick.IndexOf('BreakSimTick();') -gt $tick.IndexOf('LocalTick('))
Expect 'Live, plus tester runs that export TN7' ($sim.Contains('InpBreakSim && ((!InpBacktestMode && !MQLInfoInteger(MQL_TESTER)) || TJContextOn())'))
$live=[regex]::Match($sim,'(?s)string BreakSimPath\(\).*?\n  \}').Value
Expect 'Live sim path unchanged' ($live.Contains('return "TradingNote_MT5_BreakoutSim_"+symbol+".tsv";'))
Expect 'Tester sim goes to the per-run context file' ($sim.Contains('TJContextOn() ? TJContextPath("sim",_Symbol) : BreakSimPath()'))
Expect 'Every sim file open uses the switched path' (([regex]::Matches($sim,'FileOpen\(BreakSimPath\(\)')).Count -eq 0 -and ([regex]::Matches($sim,'FileOpen\(BreakSimFile\(\)')).Count -eq 2)
$capture=[regex]::Match($sim,'(?s)void BreakSimCapture\(string how\).*?\n  \}').Value
Expect 'Dual replay captures the left pane P' ($capture.Contains('ReplayPlanLevels(0,0,') -and $capture.Contains('ReplayPlanLevels(0,1,'))
Expect 'Default ON' ($sim -match 'input bool InpBreakSim=true;')
Expect 'Never trades' (-not ($sim -match 'CTrade|OrderSend|PositionModify|\.Buy\(|\.Sell\('))
Write-Output "PASS: $checks breakout simulation checks; BUY/SELL trigger on the Bid chart, spread-aware SL/TP from production SpreadOrderLevels, breakeven, target, stop, gap, time exit, no trigger, crossed plan, absolute mode, custom TP, 39-column file and restore columns, live plus tester context wiring. No orders sent."
