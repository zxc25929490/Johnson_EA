$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot '..'
$ea=[IO.File]::ReadAllText("$root\MambaFx_SR_v9_EA.mq5")
$plan=[IO.File]::ReadAllText("$root\ReplayPlan_MT5.mqh")
$view=[IO.File]::ReadAllText("$root\ReplayView_MT5.mqh")
$methods=[regex]::Match($plan,'(?s)double Price\(double p\).*?(?=void Import)').Value
$stages=[regex]::Match($ea,'(?s)double finalR=finalTP.*?(?=if\(stage > g_ptStage)').Value
$cuts=[regex]::Match($ea,'(?s)double c1 = VolFloor.*?(?=if\(toClose <)').Value
$be=[regex]::Match($ea,'double target = isBuy \? entry \+ InpBE_Off.*?;').Value
if(!$methods -or !$stages -or !$cuts -or !$be){throw 'Missing production routine'}
foreach($snippet in 'planners[side].levels[d]','planners[side].Target(d,filled,sl)','ReplayReadOrder(0); ReplayReadOrder(1);','!MQLInfoInteger(MQL_VISUAL_MODE)','v[1]!=feeds[side].session','v[3]!=planners[side].epoch','now-at>1500','side==0?_Symbol:InpReplayPeer'){
 if(!$view.Contains($snippet)){throw "Missing tester guard or routing: $snippet"}
}
foreach($snippet in 'AutoBreakevenFor(InpReplayPeer,true)','PartialTakeProfitFor(InpReplayPeer,true)','g_ptRisk[idx] = MathAbs(entry - sl)','g_beRisk[idx] = MathAbs(entry - sl)','gain < InpBE_R * risk'){
 if(!$ea.Contains($snippet)){throw "Missing risk management: $snippet"}
}
# Like live orders, a confirmed fill hides the ordering pane's P; a rejected order keeps it.
$submit=[regex]::Match($view,'(?s)string ReplaySubmit\(.*?(?=void ReplayReadOrder)').Value
$send=$submit.IndexOf('order.PositionOpen(')
$rejected=$submit.IndexOf('return order.ResultRetcodeDescription();')
$filled=$submit.IndexOf('ulong deal=')
$manual=[IO.File]::ReadAllText("$root\ManualSend_MT5.mqh")
if(!$plan.Contains('void Hide()') -or $send -lt 0 -or $rejected -lt $send -or $filled -lt $rejected -or
   $submit.Substring(0,$send).Contains('Hide()') -or
   !$submit.Substring($rejected,$filled-$rejected).Contains('planners[side].Hide();') -or
   ([regex]::Matches($submit,'Hide\(\)')).Count -ne 1 -or
   ![regex]::Match($manual,'(?s)void ManualSendFinish.*?PlanCancel\(\);').Success){
 throw 'Replay must hide only the ordering pane after a fill'
}
Add-Type -TypeDefinition @"
using System;
public class ReplayExitTest {
 double tick=0.01, InpTP3_R=4.25,InpManRR=2.5,InpTP1_R=1,InpTP2_R=2,InpTP1_Frac=.5,InpTP2_Frac=.1,InpBE_Off=0.25;
 bool InpPTP;
 int digits=2;
 bool MathIsValidNumber(double v){return !double.IsNaN(v);}
 double NormalizeDouble(double v,int precision){return Math.Round(v,precision);}
 double MathRound(double v){return Math.Round(v,MidpointRounding.AwayFromZero);}
 double MathAbs(double v){return Math.Abs(v);}
 int MathMax(int a,int b){return Math.Max(a,b);}
 double VolFloor(string s,double v){return Math.Floor(v*100+1e-9)/100;}
 $methods
 public void Run(){
  foreach(double entry in new[]{49000.25,27233.5})foreach(int d in new[]{0,1}){
   bool isBuy=d==0;
   int sign=isBuy?1:-1;
   double risk=entry>40000?40:25.4,sl=entry-sign*risk;
   $be
   if(target!=entry+sign*.25)throw new Exception("BE offset");
   InpPTP=false;
   if(Math.Abs(Target(d,entry,sl)-(entry+sign*risk*2.5))>.00001)throw new Exception("manual RR");
   InpPTP=true;
   double finalTP=Target(d,entry,sl);
   if(Math.Abs(finalTP-(entry+sign*risk*4.25))>.00001)throw new Exception("PTP RR");
   int stage=0;
   double vol=1,v0=1,vmin=.01,step=.01;
   string instrument="test";
   double[] expected={1,.5,.5,.4,.4,0};int index=0;
   foreach(double r in new[]{.9,1,1.4,2,3,4.26}){
    $stages
    $cuts
    vol-=toClose;
    if(Math.Abs(vol-expected[index++])>1e-7)throw new Exception("exit volume");
   }
  }
 }
}
"@
[ReplayExitTest]::new().Run()
'PASS: both instruments and sides, 4.25R vs 2.5R, BE offset, partial and final closes'
