# TN7 initial_risk_money / net_r must be in the account's real money per point, read from the trade's own P/L.
# Run 216638953 wrote 47.75 for a 1-lot US30 stop worth 4775 (100 per point), giving -104.92R. Never touches MT5.
$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot '..'
$source=[IO.File]::ReadAllText((Join-Path $root 'TradeJournal_MT5.mqh'))
$fn=[regex]::Match($source,'(?s)double TJ_RiskMoney\(.*?\r?\n  \}').Value
if(!$fn){throw 'Production TJ_RiskMoney not found'}
$probe=@'
using System;
public static class JournalRiskProbe {
 static bool MathIsValidNumber(double v){return !double.IsNaN(v)&&!double.IsInfinity(v);}
 static double MathAbs(double v){return Math.Abs(v);}
'@+$fn.Replace('double TJ_RiskMoney(','public static double TJ_RiskMoney(')+"`n}"
Add-Type -TypeDefinition $probe
$checks=0
function Expect($name,$got,$want){
 $script:checks++
 if([Math]::Abs($got-$want) -gt 1e-6){throw "$name expected $want, got $got"}
}
# riskUnits = sum |fill - first SL| x lots (price units x lots); move = (exit value - entry x exited lots) x side.
# US30 1 lot, 47.75 risk, stopped 50.1 lower for -5010 => 100 per point => 4775.
Expect 'tester 100 per point' ([JournalRiskProbe]::TJ_RiskMoney(47.75,-50.1,-5010,47.75)) 4775
# US100 at 1 per point: the stored fallback is already right and stays.
Expect 'tester 1 per point' ([JournalRiskProbe]::TJ_RiskMoney(42.77,82.5,82.5,42.77)) 42.77
# Too little P/L to read the contract size (cent rounding): fallback.
Expect 'tiny move' ([JournalRiskProbe]::TJ_RiskMoney(47.75,0.01,0.01,47.75)) 47.75
# Exit at entry, or no stop: fallback / 0.
Expect 'flat exit' ([JournalRiskProbe]::TJ_RiskMoney(47.75,0,0,47.75)) 47.75
Expect 'no stop' ([JournalRiskProbe]::TJ_RiskMoney(0,-50.1,-5010,0)) 0
# P/L against the move (swap/fees are not in gross; a sign mismatch is not a contract size): fallback.
Expect 'sign mismatch' ([JournalRiskProbe]::TJ_RiskMoney(47.75,-50.1,12,47.75)) 47.75
# Wiring: the row uses it for both initial_risk_money and net_r, and riskUnits is accumulated per entry fill.
$row=[regex]::Match($source,'(?s)string TJ_Row\(.*?\r?\n  \}').Value
foreach($need in @('double riskMoney=TJ_RiskMoney(t.riskUnits,(t.exitValue-entry*t.exited)*t.first.side,t.profit,t.riskMoney);',
                   'TJ_Positive(riskMoney)+"\t"+','TJ_Ratio(net,riskMoney)+"\t"')){
 $checks++
 if(!$row.Contains($need)){throw "TJ_Row missing: $need"}
}
$checks++
if(!$source.Contains('t.riskUnits+=MathAbs(d.price-t.first.sl)*d.lots;')){throw 'riskUnits not accumulated on entry'}
Write-Output "PASS: $checks journal risk checks (risk money from the trade's own P/L per point, fallback when unreadable)."
