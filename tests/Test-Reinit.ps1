$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot '..'
$source=[IO.File]::ReadAllText((Join-Path $root 'PlanState_MT5.mqh'))
$pack=[regex]::Match($source,'(?s)void PlanStatePack\(.*?(?=\r?\nbool PlanStateApply)').Value.Replace('void PlanStatePack(double &values[])','public static void PlanStatePack(double[] values)')
$apply=[regex]::Match($source,'(?s)bool PlanStateApply\(.*?(?=\r?\nstring PlanStatePrefix)').Value.Replace('bool PlanStateApply(double &values[],bool &wasOpen)','public static bool PlanStateApply(double[] values,ref bool wasOpen)')
$shim=@'
using System;
public static class PlanStateProbe {
 const int PLAN_STATE_FIELDS=13;
 public static double[] g_planEntries=new double[2],g_planStops=new double[2],g_planTP=new double[2];
 public static bool[] g_planTPCustom=new bool[2],g_planGroup=new bool[2],g_planTouched=new bool[2];
 public static bool g_planBuy,g_planMode;
 public static int g_planSelected;
 static int ArraySize(double[] a){return a.Length;}
 static bool MathIsValidNumber(double d){return !double.IsNaN(d)&&!double.IsInfinity(d);}
 static void PlanSetActive(int side){g_planBuy=side==0;}
'@
Add-Type -TypeDefinition ($shim+$pack.Replace('base','offset')+$apply.Replace('base','offset')+'}')
for($n=0;$n -lt 100;$n++) {
 $values=[double[]]@((52000+$n),(51950+$n),(52200+$n),($n%2),($n%2),(52100+$n),(52160+$n),(51900+$n),(1-$n%2),(1-$n%2),($n%2),($n%2),($n%2))
 $wasOpen=$false
 if(![PlanStateProbe]::PlanStateApply($values,[ref]$wasOpen)){throw 'Valid restore rejected'}
 [PlanStateProbe]::g_planMode=$wasOpen
 $actual=New-Object double[] 13;[PlanStateProbe]::PlanStatePack($actual)
 for($j=0;$j -lt 13;$j++){if($actual[$j] -ne $values[$j]){throw "Snapshot field $j changed"}}
 if(![PlanStateProbe]::g_planTouched[0] -or ![PlanStateProbe]::g_planTouched[1]){throw 'Restored defaults not frozen'}
}
$before=[PlanStateProbe]::g_planEntries[0];$values[0]=[double]::NaN
if([PlanStateProbe]::PlanStateApply($values,[ref]$wasOpen) -or [PlanStateProbe]::g_planEntries[0] -ne $before){throw 'Invalid snapshot partially applied'}
Write-Output 'PASS: 100 planner snapshots preserve both directions, custom TP, group state, selection and P visibility; invalid snapshots are atomic.'
$source=[IO.File]::ReadAllText((Join-Path $root 'TickSpeedOverlay_MT5.mqh'))
$source=($source -split '\r?\n' | Where-Object {$_ -notmatch '^#'}) -join "`n"
$source=$source.Replace('ENUM_TIMEFRAMES','int').Replace('(string)ChartID()','ChartID().ToString()').Replace('(string)g_speedLastCheck','g_speedLastCheck.ToString()').Replace('(string)g_speedInstance','g_speedInstance.ToString()')
$source=[regex]::Replace($source,'(?m)^void (SpeedOverlay\w+)\(', 'public static void $1(')
$source=[regex]::Replace($source,'(?m)^(int|string|ulong|uint) (g_speed\w+)', 'public static $1 $2')
$shim=@'
using System;
using System.Collections.Generic;
public static class SpeedReinitProbe {
 const int INVALID_HANDLE=-1,MQL_TESTER=1,MQL_VISUAL_MODE=2;
 public static bool InpSpeedShow=true,FailNext=true;
 public static double InpSpeedPoint=1,InpSpeedThr=25;
 public static ulong Clock=1000;
 public static int Period=5,Attempts=0,LastRequestedPeriod=0;
 public static Dictionary<int,string> Handles=new Dictionary<int,string>();
 public static List<string> Attached=new List<string>();
 static long ChartID(){return 123;}
 static string ChartSymbol(int chart){return "US30";}
 static int ChartPeriod(int chart){return Period;}
 static ulong GetTickCount64(){return Clock;}
 static bool MQLInfoInteger(int p){return false;}
 static void ResetLastError(){}
 static int GetLastError(){return 4114;}
 static string EnumToString(int v){return v.ToString();}
 static void PrintFormat(string text,params object[] args){}
 static int iCustom(string symbol,int period,string resource,string name,double point,double threshold){Attempts++;LastRequestedPeriod=period;Handles[Attempts]=name;return Attempts;}
 static bool ChartIndicatorAdd(int chart,int sub,int handle){if(FailNext){FailNext=false;return false;}Attached.Add(Handles[handle]);return true;}
 static void ChartIndicatorDelete(int chart,int sub,string name){Attached.Remove(name);}
 static void IndicatorRelease(int handle){Handles.Remove(handle);}
 static int ChartIndicatorsTotal(int chart,int sub){return Attached.Count;}
 static string ChartIndicatorName(int chart,int sub,int i){return Attached[i];}
'@
Add-Type -TypeDefinition ($shim+$source+'}')
[SpeedReinitProbe]::SpeedOverlayInit()
if([SpeedReinitProbe]::g_speedIndicator -ne -1 -or [SpeedReinitProbe]::Handles.Count -ne 0){throw 'Failed attach leaked handle'}
[SpeedReinitProbe]::Clock=2999;[SpeedReinitProbe]::SpeedOverlayEnsure()
if([SpeedReinitProbe]::Attempts -ne 1){throw 'Retry backoff missing'}
[SpeedReinitProbe]::Clock=3000;[SpeedReinitProbe]::Period=15;[SpeedReinitProbe]::SpeedOverlayEnsure()
if([SpeedReinitProbe]::LastRequestedPeriod -ne 15 -or [SpeedReinitProbe]::Attached.Count -ne 1){throw 'Retry did not bind live chart period'}
$old=[SpeedReinitProbe]::g_speedIndicatorName
[SpeedReinitProbe]::Clock=3001;[SpeedReinitProbe]::Period=5;[SpeedReinitProbe]::SpeedOverlayInit()
if([SpeedReinitProbe]::g_speedIndicatorName -eq $old -or [SpeedReinitProbe]::LastRequestedPeriod -ne 5 -or [SpeedReinitProbe]::Attached.Count -ne 1){throw 'Re-init reused stale indicator'}
[SpeedReinitProbe]::Attached.Clear();[SpeedReinitProbe]::Clock=5001;[SpeedReinitProbe]::SpeedOverlayEnsure()
if([SpeedReinitProbe]::Attached.Count -ne 1){throw 'Missing overlay did not recover'}
[SpeedReinitProbe]::SpeedOverlayDeinit()
if([SpeedReinitProbe]::Attached.Count -ne 0 -or [SpeedReinitProbe]::Handles.Count -ne 0){throw 'Deinit leaked indicator'}
Write-Output 'PASS: production indicator re-init, fresh names, live chart period, 4114 retry/backoff, missing-overlay recovery and cleanup.'
