$ErrorActionPreference='Stop'
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\DaySizing_MT5.mqh'))
$source=$source.Replace('double &lots','ref double lots').Replace('string &why','ref string why')
$source=[regex]::Replace($source,'(?m)^(double|bool|void) (\w+)\(','public static $1 $2(')
$source=$source.Replace('int g_lowConfirmDay','static int g_lowConfirmDay').Replace('ulong g_lowConfirmAt','static ulong g_lowConfirmAt')
$prefix=@'
using System;
public static class DaySizeProbe {
 public static bool InpBacktestMode=false;
 public static string g_dayState="HIGH";
 public static double InpLowLotsPct=25,InpMidLotsPct=50,Step=0.01,Min=0.01;
 const string _Symbol="TEST";
 const int SYMBOL_VOLUME_STEP=0,SYMBOL_VOLUME_MIN=1;
 static double SymbolInfoDouble(string s,int f){return f==0?Step:Min;}
 static bool MathIsValidNumber(double v){return !double.IsNaN(v)&&!double.IsInfinity(v);}
 static double MathFloor(double v){return Math.Floor(v);}
 static double NormalizeDouble(double v,int n){return Math.Round(v,n);}
 static double IntegerLotUnit(double step){return step==0.3?3:step==2.5?5:1;}
'@
Add-Type -TypeDefinition ($prefix+$source+"`n}")
$checks=0
foreach($step in @(0.01,0.1,0.3,1,2.5)) {
 [DaySizeProbe]::Step=$step; [DaySizeProbe]::Min=$step
 foreach($state in @('LOW','MID','HIGH','PENDING')) {
  [DaySizeProbe]::g_dayState=$state
  foreach($whole in @($true,$false)) {
   foreach($base in @(0.1,1,3,4,7,12,50,100)) {
    [double]$lots=0; [string]$why=''
    $ok=[DaySizeProbe]::DayScaleLots($base,$whole,[ref]$lots,[ref]$why)
    $pct=if($state -eq 'LOW'){25}elseif($state -eq 'MID'){50}else{100}
    if($pct -eq 100) {
     if(!$ok -or $lots -ne $base){throw 'HIGH/unknown behavior changed'}
    } else {
     $unit=if(!$whole){$step}elseif($step -eq 0.3){3}elseif($step -eq 2.5){5}else{1}
     $expected=[Math]::Round([Math]::Floor($base*$pct/100/$unit+1e-9)*$unit,8)
     if($ok -ne ($expected -ge $step -and $expected -gt 0)){throw 'Minimum size guard failed'}
     if($ok -and ($lots -ne $expected -or $lots -gt $base*$pct/100+1e-8)){throw 'Percent/rounding failed'}
    }
    $checks++
   }
  }
 }
}
[DaySizeProbe]::g_dayState='LOW'; [DaySizeProbe]::InpLowLotsPct=40
[DaySizeProbe]::Step=0.01; [DaySizeProbe]::Min=0.01
if(![DaySizeProbe]::DayScaleLots(10,$true,[ref]$lots,[ref]$why) -or $lots -ne 4){throw 'Custom percentage ignored'}
[DaySizeProbe]::DayConfirmReset()
if([DaySizeProbe]::DayConfirmPress($true,20261023,100)){throw 'First LOW press accepted'}
if(![DaySizeProbe]::DayConfirmPress($true,20261023,200)){throw 'Second LOW press blocked'}
if([DaySizeProbe]::DayConfirmPress($true,20261023,300)){throw 'Confirmation reused'}
if([DaySizeProbe]::DayConfirmPress($false,20261023,400)){throw 'Opposite side confirmed'}
if([DaySizeProbe]::DayConfirmPress($false,20261023,10401)){throw 'Expired confirmation accepted'}
if([DaySizeProbe]::DayConfirmPress($false,20261024,10402)){throw 'Previous day confirmation accepted'}
if(![DaySizeProbe]::DayConfirmPress($false,20261024,10403)){throw 'Same direction second press blocked'}
foreach($state in @('MID','HIGH','PENDING')) {
 [DaySizeProbe]::g_dayState=$state
 if(![DaySizeProbe]::DayConfirmPress($true,20261024,10404)){throw 'Non-LOW asked confirmation'}
}
$ea=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\MambaFx_SR_v9_EA.mq5'))
if($ea.IndexOf('DayScaleLots(baseLots,fixedRisk') -gt $ea.IndexOf('OrderCalcMargin(buy ?')){throw 'Margin checked before scaling'}
if($ea.IndexOf('DayConfirmPress(buy,') -gt $ea.IndexOf('if(!GuardAllow(buy))')){throw 'Warning counts against order guard'}
[DaySizeProbe]::InpBacktestMode=$true
foreach($state in @('LOW','MID','HIGH','PENDING')) {
 [DaySizeProbe]::g_dayState=$state
 if(![DaySizeProbe]::DayScaleLots(3.25,$false,[ref]$lots,[ref]$why) -or $lots -ne 3.25){throw 'Backtest fixed size scaled'}
 [DaySizeProbe]::DayConfirmReset()
 if(![DaySizeProbe]::DayConfirmPress($true,20261024,10500)){throw 'Backtest asked LOW confirmation'}
}
Write-Output "PASS: $checks day-size scenarios, configurable percent, minimum volume, HIGH unchanged, LOW two-press direction/day/expiry/consumption, MID direct; backtest bypasses scaling/confirmation. No orders sent."
