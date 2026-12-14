# Execute production RiskLots with broker stubs; never connects to MT5 or sends orders.
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\TradingPanel_MT5.mqh'))
$body=[regex]::Match($source,'(?s)double IntegerLotUnit\(.*?(?=\r?\ndouble PlanPipSize)').Value
if(!$body){throw 'Production RiskLots not found'}
$body=$body.Replace('double IntegerLotUnit(', 'static double IntegerLotUnit(').Replace('bool RiskLots(', 'public static bool RiskLots(')
$body=$body.Replace('double &lots','out double lots').Replace('double &loss','out double loss').Replace('string &why','out string why').Replace('stop,calculated)','stop,out calculated)')
$prefix=@"
using System;
public static class RiskProbe {
 enum ENUM_ORDER_TYPE { ORDER_TYPE_BUY, ORDER_TYPE_SELL }
 const ENUM_ORDER_TYPE ORDER_TYPE_BUY=ENUM_ORDER_TYPE.ORDER_TYPE_BUY, ORDER_TYPE_SELL=ENUM_ORDER_TYPE.ORDER_TYPE_SELL;
 const int SYMBOL_VOLUME_MIN=0,SYMBOL_VOLUME_MAX=1,SYMBOL_VOLUME_STEP=2;
 const string _Symbol="TEST";
 public static double Min=0.01,Max=100,Step=0.01;
 public static bool Fail=false,Invalid=false;
 public static int Calls=0;
 static bool MathIsValidNumber(double v){return !double.IsNaN(v)&&!double.IsInfinity(v);}
 static double MathRound(double v){return Math.Round(v,MidpointRounding.AwayFromZero);}
 static double MathCeil(double v){return Math.Ceiling(v);}
 static double MathFloor(double v){return Math.Floor(v);}
 static double SymbolInfoDouble(string symbol,int field){
  if(symbol=="PEER") return field==SYMBOL_VOLUME_MAX?14:2;
  if(symbol!=_Symbol) throw new ArgumentException("Unexpected volume symbol: "+symbol);
  return field==SYMBOL_VOLUME_MIN?Min:field==SYMBOL_VOLUME_MAX?Max:Step;
 }
 static bool OrderCalcProfit(ENUM_ORDER_TYPE side,string symbol,double volume,double entry,double stop,out double loss){
  Calls++;
  // Broker-style cent rounding: 0.01 lot at 30.04 points gives 0.30, but 10 lots gives 300.40.
  if(symbol!=_Symbol && symbol!="PEER") throw new ArgumentException("Unexpected profit symbol: "+symbol);
  double valuePerPoint=symbol=="PEER"?3:1;
  loss=Invalid?double.NaN:-Math.Round(volume*Math.Abs(entry-stop)*valuePerPoint,2,MidpointRounding.AwayFromZero);
  return !Fail;
 }
"@
Add-Type -TypeDefinition ($prefix+$body+"`n}")
$checks=0
foreach($step in @(0.01,0.1,0.3,1.0,2.5)) {
 [RiskProbe]::Step=$step; [RiskProbe]::Min=$step
 foreach($buy in @($true,$false)) {
  foreach($distance in @(30.04,30.4,43.3,0.02,300.01,150.0)) {
   foreach($budget in @(300.0,100.0,0.01)) {
    $entry=52000.0; $stop=$entry+$(if($buy){-$distance}else{$distance})
    [double]$lots=0;[double]$loss=0;[string]$why=''
    $ok=[RiskProbe]::RiskLots($buy,$entry,$stop,$budget,[ref]$lots,[ref]$loss,[ref]$why)
    $expected=0.0
    for($v=1;$v -le [RiskProbe]::Max;$v++) {
     if([Math]::Abs($v/$step-[Math]::Round($v/$step)) -gt 0.000001){continue}
     $actualLoss=[Math]::Round($v*[Math]::Abs($entry-$stop),2,[MidpointRounding]::AwayFromZero)
     if($v -ge [RiskProbe]::Min -and $actualLoss -gt 0 -and $actualLoss -le $budget){$expected=$v}
    }
    if($ok -ne ($expected -gt 0) -or $lots -ne $expected){throw "Wrong result: step=$step distance=$distance budget=$budget actual=$lots expected=$expected reason=$why"}
    if($ok -and ($loss -gt $budget -or $lots%1 -ne 0)){throw 'Budget or whole lot violation'}
    $checks++
   }
  }
 }
}
[RiskProbe]::Step=0.01;[RiskProbe]::Min=0.01
foreach($failure in @('Fail','Invalid')) {
 if($failure -eq 'Fail'){[RiskProbe]::Fail=$true}else{[RiskProbe]::Invalid=$true}
 if([RiskProbe]::RiskLots($true,52000,51950,300,[ref]$lots,[ref]$loss,[ref]$why) -or $lots -ne 0 -or $loss -ne 0){throw 'Calculation failure accepted'}
 [RiskProbe]::Fail=$false;[RiskProbe]::Invalid=$false
}
# Same 20-point SL and budget. The peer pays 3 per point and trades in steps of 2.
# A primary-symbol step would give 5 peer lots. A primary-symbol loss would give 14.
$ok=[RiskProbe]::RiskLots($true,52000,51980,310,[ref]$lots,[ref]$loss,[ref]$why)
if(!$ok -or $lots -ne 15 -or $loss -ne 300){throw "Primary preview: lots=$lots loss=$loss reason=$why"}
$ok=[RiskProbe]::RiskLots($true,52000,51980,310,[ref]$lots,[ref]$loss,[ref]$why,'PEER')
if(!$ok -or $lots -ne 4 -or $loss -ne 240){throw "Peer preview: lots=$lots loss=$loss reason=$why"}
$checks++
Write-Output "PASS: $checks production RiskLots scenarios, per-symbol volume and profit, rounded broker losses, largest safe integer volume, both sides, budget exhaustion and calculation failure."
