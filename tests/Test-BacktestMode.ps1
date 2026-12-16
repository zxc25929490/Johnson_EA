$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot '..'
$ea=[IO.File]::ReadAllText((Join-Path $root 'MambaFx_SR_v9_EA.mq5'))
$panel=[IO.File]::ReadAllText((Join-Path $root 'TradingPanel_MT5.mqh'))
if($ea -notmatch 'input bool InpBacktestMode = false;'){throw 'Mode must default OFF'}
if($ea -notmatch 'input double InpBacktestLots = 1.0;'){throw 'Missing independent fixed lots'}
# All journal lifecycle entrypoints must be gated, including shutdown state writes.
$calls=[regex]::Matches($ea,'TN_(Init|Deinit|Scan)\(\);')
if($calls.Count -ne 4){throw 'Audit journal entrypoints: count changed'}
foreach($call in $calls) {
 $prefix=$ea.Substring([Math]::Max(0,$call.Index-70),[Math]::Min(70,$call.Index))
 if($prefix -notmatch 'if\(TN_Enable && !InpBacktestMode\)\s*$'){throw "Ungated journal call: $($call.Value)"}
}
# Backtest opens P for the stop distance only; live keeps fixed risk or a TradingView session (Test-BacktestStops.ps1).
if(!$panel.Contains('return g_tvPlanSession || InpBacktestMode || InpFixedRisk;')){throw 'Unexpected planner availability'}
foreach($name in @('PlanRefresh','PlanEvent','PlanKey','PlanOpen')) {
 $fn=[regex]::Match($panel,"(?s)(?:void|bool) $name\(.*?(?=\r?\n  \})").Value
 if(!$fn -or $fn -notmatch 'if\(!PlanAvailable\(\)'){throw "Planner route $name not disabled"}
}
if($ea -notmatch 'if\(!InpBacktestMode && InpFixedRisk && reopenPlan\)'){throw 'Saved P state can reopen in mode'}
$manual=[regex]::Match($ea,'(?s)void ManualOpen\(.*?(?=void ManualBreakeven)').Value
foreach($required in @('bool fixedRisk=InpFixedRisk && !InpBacktestMode;',
 'lots=InpBacktestMode ? InpBacktestLots : InpManLots',
 'if(fixedRisk)', 'tp=ManualRiskTarget(buy,px,sl,rr,',
 'MathAbs(lots/step-MathRound(lots/step))>1e-7', 'if(!GuardAllow(buy)) return;')) {
 if(!$manual.Contains($required)){throw "Missing trading mode behavior: $required"}
}
Write-Output 'PASS: mode defaults OFF; all 4 journal calls gated in mode, planner entrypoints check availability, saved P cannot reopen, fixed lot selection/validation and order guards remain.'
