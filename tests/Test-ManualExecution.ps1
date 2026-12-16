$ErrorActionPreference='Stop'
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\ManualExecution_MT5.mqh'))
$record=[regex]::Match($source,'(?s)struct ManualExecution\s*\{(.*?)\};').Groups[1].Value
$record=[regex]::Replace($record,'(?m)^\s*(ulong|long|bool|double|string) ', ' public $1 ')
$body=[regex]::Match($source,'(?s)double ManualDistanceStop\(.*?(?=\r?\nvoid ManualExecRegister)').Value
$body=[regex]::Replace($body,'(?s)int ManualExecForPosition\(.*?(?=// 1:)','')
$body=[regex]::Replace($body,'(?m)^(double|void|int|bool) (Manual\w+)\(', 'public static $1 $2(')
$body=$body.Replace('ManualExecution &e','ManualExecution e').Replace('SymbolInfoTick(_Symbol,quote)','SymbolInfoTick(_Symbol,out quote)').Replace('CTrade t;','CTrade t=new CTrade();')
$shim=@'
using System;
public static class FillProbe {
 public class ManualExecution { RECORD }
 struct MqlTick { public double bid,ask; }
 const string _Symbol="TEST";
 const int InpMagic=9,_Digits=1;
 const int DEAL_TYPE=1,DEAL_ENTRY=2,DEAL_ORDER=3,DEAL_MAGIC=4,DEAL_POSITION_ID=5,DEAL_TIME_MSC=6,DEAL_SYMBOL=7,DEAL_VOLUME=8;
 const int DEAL_TYPE_BUY=0,DEAL_TYPE_SELL=1,DEAL_ENTRY_IN=0;
 const int POSITION_IDENTIFIER=1,POSITION_MAGIC=2,POSITION_TYPE=3,POSITION_VOLUME=4,POSITION_PRICE_OPEN=5,POSITION_SL=6,POSITION_TP=7,POSITION_SYMBOL=8;
 const int POSITION_TYPE_BUY=0,POSITION_TYPE_SELL=1;
 const int SYMBOL_TRADE_TICK_SIZE=1,SYMBOL_VOLUME_STEP=2,SYMBOL_TRADE_STOPS_LEVEL=3,SYMBOL_TRADE_FREEZE_LEVEL=4,clrTomato=0;
 const uint TRADE_RETCODE_DONE=10009,TRADE_RETCODE_NO_CHANGES=10025;
 const bool TN_Enable=false,InpBacktestMode=false;
 const double _Point=0.1;
 public static bool Foreign,Exited,Partial,SelectRace,Reject,IsBuy=true;
 public static int Attempts,Freeze;
 public static ulong ModifiedTicket;
 public static double Fill=101.5,Stop=95,Target=115,SentTP;
 static ulong ticket;
 static bool MathIsValidNumber(double x){return !double.IsInfinity(x)&&!double.IsNaN(x);}
 static double MathAbs(double x){return Math.Abs(x);}
 static double MathMax(double a,double b){return Math.Max(a,b);}
 static double MathCeil(double x){return Math.Ceiling(x);}
 static double MathRound(double x){return Math.Round(x,MidpointRounding.AwayFromZero);}
 static double MathFloor(double x){return Math.Floor(x);}
 static double NormalizeDouble(double x,int digits){return Math.Round(x,digits);}
 static string IntegerToString(long x){return x.ToString();}
 static bool HistorySelectByPosition(ulong id){return id==42;}
 static int HistoryDealsTotal(){return Foreign||Exited ? 2 : 1;}
 static ulong HistoryDealGetTicket(int i){return (ulong)i+1;}
 static bool HistoryDealSelect(ulong deal){return deal==1;}
 static string HistoryDealGetString(ulong deal,int field){return field==DEAL_SYMBOL ? _Symbol : "";}
 static long HistoryDealGetInteger(ulong deal,int field){
   if(field==DEAL_ORDER) return deal==2&&Foreign ? 8 : 7;
   if(field==DEAL_ENTRY) return deal==2&&Exited ? 1 : DEAL_ENTRY_IN;
   if(field==DEAL_TYPE) return IsBuy ? DEAL_TYPE_BUY : DEAL_TYPE_SELL;
   if(field==DEAL_MAGIC) return InpMagic+1;
   if(field==DEAL_POSITION_ID) return 42;
   return 100000;
 }
 static double HistoryDealGetDouble(ulong d,int f){return f==DEAL_VOLUME ? (Partial ? 1 : 2) : 0;}
 static int PositionsTotal(){return 2;}
 static ulong PositionGetTicket(int i){ticket=(ulong)(100+i);return ticket;}
 static bool PositionSelectByTicket(ulong id){ticket=SelectRace ? 101 : id;return true;}
 static long PositionGetInteger(int f){
   if(f==POSITION_IDENTIFIER) return ticket==100 ? 42 : 43;
   if(f==POSITION_MAGIC) return InpMagic+1;
   return IsBuy ? POSITION_TYPE_BUY : POSITION_TYPE_SELL;
 }
 static string PositionGetString(int f){return f==POSITION_SYMBOL ? _Symbol : "";}
 static double PositionGetDouble(int f){
   if(f==POSITION_VOLUME) return 2;
   if(f==POSITION_PRICE_OPEN) return Fill;
   if(f==POSITION_SL) return Stop;
   return Target;
 }
 static bool SymbolInfoTick(string s,out MqlTick q){q=new MqlTick{bid=Fill-0.1,ask=Fill+0.1};return true;}
 static long SymbolInfoInteger(string s,int f){return f==SYMBOL_TRADE_FREEZE_LEVEL ? Freeze : 1;}
 static double SymbolInfoDouble(string s,int f){return f==SYMBOL_TRADE_TICK_SIZE ? 0.1 : 1;}
 static ulong GetTickCount64(){return 1000;}
 static void GuardMessage(string message,int c){}
 static void Print(params object[] message){}
 static void TN_SyncExecution(ulong id,ManualExecution e){}
 class CTrade {
   public void SetExpertMagicNumber(int magic){}
   public bool PositionModify(ulong id,double sl,double tp){Attempts++;ModifiedTicket=id;SentTP=tp;if(!Reject) Stop=sl;return true;}
   public uint ResultRetcode(){return Reject ? 10016 : TRADE_RETCODE_DONE;}
   public string ResultRetcodeDescription(){return "test rejection";}
 }
 public static ManualExecution Run(bool follow,double submitted,double offset=0,double rr=0,double originalTP=115){
   var e=new ManualExecution{deal=1,order=7,buy=IsBuy,follow=follow,distance=5,stopOffset=offset,pending=true,started=999,expectedSL=submitted,targetRR=rr,expectedTP=originalTP};
   ManualExecApply(e);
   return e;
 }
'@
# MQL uses runtime inputs here, so keep C# from treating the branch as unreachable.
$shim=$shim.Replace('const bool TN_Enable','static bool TN_Enable').Replace('RECORD',$record)
Add-Type -TypeDefinition ($shim+$body+'}')
$e=[FillProbe]::Run($true,95)
if($e.status -ne 'reanchored_to_fill' -or $e.finalSL -ne 96.5 -or [FillProbe]::ModifiedTicket -ne 100 -or [FillProbe]::SentTP -ne 115){throw 'BUY adverse fill did not adjust only exact ticket SL'}
[FillProbe]::IsBuy=$false
[FillProbe]::Fill=98.5
[FillProbe]::Stop=105
$e=[FillProbe]::Run($true,105)
if($e.status -ne 'reanchored_to_fill' -or $e.finalSL -ne 103.5){throw 'SELL adverse fill did not move SL down'}
if([FillProbe]::ManualDistanceStop($true,99.44,5,0.1,1) -ne 94.5 -or [FillProbe]::ManualDistanceStop($false,100.56,5,0.1,1) -ne 105.5){throw 'Off-tick favorable fill widened planned risk'}
if([FillProbe]::ManualDistanceStop($true,5,5,0.1,1) -ne 0){throw 'Invalid stop accepted'}
[FillProbe]::Stop=105
foreach($flag in @('Foreign','Exited','Partial','SelectRace')) {
 [FillProbe]::$flag=$true
 $e=[FillProbe]::Run($true,105)
 [FillProbe]::$flag=$false
 if([FillProbe]::Attempts -ne 2){throw "Unsafe adjustment with $flag"}
}
if(([FillProbe]::Run($false,105)).status -ne 'not_requested'){throw 'Legacy mode attempted reanchor'}
if(([FillProbe]::Run($true,106)).status -ne 'sl_changed_before_adjustment'){throw 'Overwrote a changed SL'}
[FillProbe]::Freeze=60
if(([FillProbe]::Run($true,105)).status -ne 'broker_distance_or_quote' -or [FillProbe]::Attempts -ne 2){throw 'Ignored broker freeze level'}
[FillProbe]::Freeze=0
[FillProbe]::Reject=$true
$e=[FillProbe]::Run($true,105)
if($e.status -ne 'modify_rejected_10016' -or $e.finalSL -ne 105 -or [FillProbe]::Stop -ne 105){throw 'Rejected retcode was treated as a changed SL'}
[FillProbe]::Reject=$false
# Spread-aware re-anchor: the spread at send is added to the planned distance on both sides.
[FillProbe]::IsBuy=$true; [FillProbe]::Fill=101.5; [FillProbe]::Stop=95
$e=[FillProbe]::Run($true,95,0.2)
if($e.status -ne 'reanchored_to_fill' -or $e.finalSL -ne 96.3){throw "BUY spread offset re-anchor wrong: $($e.status) $($e.finalSL)"}
[FillProbe]::IsBuy=$false; [FillProbe]::Fill=98.5; [FillProbe]::Stop=105
$e=[FillProbe]::Run($true,105,0.2)
if($e.status -ne 'reanchored_to_fill' -or $e.finalSL -ne 103.7){throw "SELL spread offset re-anchor wrong: $($e.status) $($e.finalSL)"}
Write-Output 'PASS: fill-relative BUY/SELL distance, tick rounding, exact ticket, TP preserved, legacy mode, foreign/deal race, freeze level, rejected modification and spread offset re-anchor.'
# Execute the production fill handler with no broker and the journal disabled.
[FillProbe]::IsBuy=$true; [FillProbe]::Fill=101.5; [FillProbe]::Stop=95; [FillProbe]::Target=115
$e=[FillProbe]::Run($false,95,0,2.5)
if($e.finalSL -ne 95 -or [FillProbe]::SentTP -ne 117.8 -or $e.expectedTP -ne 117.8){throw 'BUY fixed stop did not use actual fill and 2.5R'}
$e=[FillProbe]::Run($true,95,0.2,4.25)
if($e.finalSL -ne 96.3 -or [FillProbe]::SentTP -ne 123.6){throw 'BUY spread + fill distance failed'}
[FillProbe]::IsBuy=$false; [FillProbe]::Fill=98.5; [FillProbe]::Stop=105; [FillProbe]::Target=85
$e=[FillProbe]::Run($false,105,0,3,85)
if($e.finalSL -ne 105 -or [FillProbe]::SentTP -ne 79){throw 'SELL fixed stop failed'}
$e=[FillProbe]::Run($true,105,0.2,2.5,85)
if($e.finalSL -ne 103.7 -or [FillProbe]::SentTP -ne 85.5){throw 'SELL spread + fill distance failed'}
$attempts=[FillProbe]::Attempts
[FillProbe]::Stop=105;[FillProbe]::Target=83
$e=[FillProbe]::Run($false,105,0,3,85)
if($e.status -ne 'tp_changed_before_adjustment' -or [FillProbe]::Attempts -ne $attempts){throw 'Trader TP edit overwritten'}
$ea=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\MambaFx_SR_v9_EA.mq5'))
$manual=[regex]::Match($ea,'(?s)void ManualOpen\(.*?(?=void ManualBreakeven)').Value
if(!$manual.Contains('double rr=InpPTP ? InpTP3_R : InpManRR;') -or !$manual.Contains('ManualRiskTarget(buy,px,sl,rr,') -or !$manual.Contains('execution.targetRR=(fixedRisk || (InpBacktestMode && sl>0)) && rr>0 ? rr : 0;') -or ($manual -split 'ManualExecution execution;')[0] -match 'g_planTPCustom|PlanTarget\('){throw 'Live B/S must ignore custom planner TP'}
'PASS: B/S ignores DNA and dragged targets, uses configured RR after slippage, protects later edits.'
