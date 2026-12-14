$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot '..'
$panel=[IO.File]::ReadAllText((Join-Path $root 'TradingPanel_MT5.mqh'))
$ea=[IO.File]::ReadAllText((Join-Path $root 'MambaFx_SR_v9_EA.mq5'))
$helpers=[regex]::Match($panel,'(?s)void PlanApplyDefault\(.*?(?=\r?\nvoid PlanClear)').Value
$helpers=[regex]::Replace($helpers,'(?m)^void (\w+)\(', 'public static void $1(')
$helpers=$helpers.Replace('SymbolInfoTick(_Symbol,quote)','SymbolInfoTick(_Symbol,out quote)')
$shim=@'
using System;
public static class PlanResetProbe {
 struct MqlTick { public double bid,ask; }
 const string _Symbol="TEST";
 const int _Period=5;
 const int SYMBOL_TRADE_TICK_SIZE=0;
 const double _Point=0.01;
 public static double[] g_planEntries=new double[2],g_planStops=new double[2],g_planTP=new double[2],g_planSeedTop=new double[2],g_planSeedBot=new double[2];
 public static bool[] g_planTPCustom=new bool[2],g_planTouched=new bool[2],g_planGroup=new bool[2];
 public static bool g_planMode=false,g_planBuy=true,g_isNas=false,g_planLeftDown=false;
 public static bool HaveQuote=true;
 public static double LastClose=1000;
 public static int g_planSelected=1;
 public static string g_planMouseObject="";
 public static double g_planEntry=0,g_planSL=0,g_planRisk=0,InpRiskMoney=300,InpManSL=50;
 static void ArrayInitialize(double[] a,double v){for(int i=0;i<a.Length;i++)a[i]=v;}
 static void ArrayInitialize(bool[] a,bool v){for(int i=0;i<a.Length;i++)a[i]=v;}
 static bool SymbolInfoTick(string s,out MqlTick q){q=new MqlTick{ask=1000.2,bid=1000};return HaveQuote;}
 static double iClose(string s,int period,int shift){return LastClose;}
 static double SymbolInfoDouble(string s,int f){return 0.01;}
 static double TradePrice(double v){return Math.Round(v,2);}
'@
Add-Type -TypeDefinition ($shim+$helpers+'}')
# The box picker must bind upper to BUY (0), lower to SELL (1).
if(![IO.File]::ReadAllText((Join-Path $root 'ZoneEngine_MT5.mqh')).Contains('int planSide=sd0;')){throw 'Upper/lower seed mapping is reversed'}
[PlanResetProbe]::g_planSeedTop=[double[]]@(1100,920)
[PlanResetProbe]::g_planSeedBot=[double[]]@(1080,900)
[PlanResetProbe]::PlanEnsure()
if([PlanResetProbe]::g_planEntries[0] -ne 1100 -or [PlanResetProbe]::g_planEntries[1] -ne 900){throw 'BUY must start above SELL'}
if([PlanResetProbe]::g_planStops[0] -ge 1100 -or [PlanResetProbe]::g_planStops[1] -le 900){throw 'SL direction invalid'}
[PlanResetProbe]::g_planTouched=[bool[]]@($true,$true)
[PlanResetProbe]::g_planTPCustom=[bool[]]@($true,$true)
[PlanResetProbe]::g_planGroup=[bool[]]@($true,$true)
[PlanResetProbe]::g_planTP=[double[]]@(1200,800)
[PlanResetProbe]::g_planEntries=[double[]]@(1234,876)
[PlanResetProbe]::g_planBuy=$false
[PlanResetProbe]::PlanResetDefaults()
if([PlanResetProbe]::g_planEntries[0] -ne 0 -or [PlanResetProbe]::g_planTP[1] -ne 0 -or [PlanResetProbe]::g_planTouched[0] -or [PlanResetProbe]::g_planGroup[1] -or [PlanResetProbe]::g_planTPCustom[0] -or ![PlanResetProbe]::g_planBuy){throw 'Reset left stale planner state'}
[PlanResetProbe]::PlanEnsure()
if([PlanResetProbe]::g_planEntries[0] -ne 1100 -or [PlanResetProbe]::g_planEntries[1] -ne 900){throw 'R did not restore defaults'}
[PlanResetProbe]::PlanResetDefaults()
[PlanResetProbe]::g_planSeedTop=[double[]]@(0,0)
[PlanResetProbe]::g_planSeedBot=[double[]]@(0,0)
[PlanResetProbe]::PlanEnsure()
if([PlanResetProbe]::g_planEntries[0] -le [PlanResetProbe]::g_planEntries[1]){throw 'Fallback BUY not above SELL'}
[PlanResetProbe]::HaveQuote=$false
[PlanResetProbe]::PlanResetDefaults()
[PlanResetProbe]::PlanEnsure()
if([PlanResetProbe]::g_planEntries[0] -ne 1025 -or [PlanResetProbe]::g_planEntries[1] -ne 975){throw 'P cannot seed from the last bar before quotes resume'}
[PlanResetProbe]::PlanResetDefaults()
[PlanResetProbe]::LastClose=0
[PlanResetProbe]::PlanEnsure()
if([PlanResetProbe]::g_planEntries[0] -ne 0 -or [PlanResetProbe]::g_planEntries[1] -ne 0){throw 'P invented a price without a quote or bar'}
$reset=[regex]::Match($ea,'(?s)void ResetChartView\(\).*?(?=\r?\nvoid OnChartEvent)').Value
$draw=[regex]::Match($ea,'(?s)void RefreshChartDrawings\(\).*?(?=\r?\n//\+)').Value
foreach($fn in @($reset,$draw)) {
 if(!$fn -or $fn -match 'PositionModify|PositionClose|ManualOpen\(|AutoBreakeven\(|PartialTakeProfit\(|TN_\w+\(|OnTick\('){throw 'Reset routes through trading/journal side effects'}
}
if(!$reset.Contains('ObjectsDeleteAll(0,-1,-1);') -or !$reset.Contains('if(reopen) PlanOpen();') -or !$ea.Contains("if(key=='R') { if(!isRepeat) ResetChartView(); return; }")){throw 'Current-chart clear, visibility or key-repeat guard missing'}
Write-Output 'PASS: upper BUY/lower SELL defaults, correct SL direction, no-box fallback, R clears custom/group state and restores defaults; R clears graphical objects on the current chart and never invokes trading or journal scans.'
