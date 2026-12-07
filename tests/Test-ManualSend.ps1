$ErrorActionPreference='Stop'
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../ManualSend_MT5.mqh'))
$ea=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../MambaFx_SR_v9_EA.mq5'))
$body=[regex]::Match($source,'(?s)bool ManualSendRejected\(.*?(?=\r?\nvoid ManualSendStart)').Value
$body=[regex]::Replace($body,'(?m)^(bool|void) (ManualSend\w+)\(', 'public static $1 $2(')
$body=$body.Replace('const MqlTradeTransaction &trans','MqlTradeTransaction trans').Replace('const MqlTradeRequest &request','MqlTradeRequest request').Replace('const MqlTradeResult &result','MqlTradeResult result')
$body=$body.Replace('datetime from=', 'long from=').Replace('datetime to=(datetime)MathMax','long to=Math.Max')
$constants=@()
$value=1
foreach($name in ([regex]::Matches($body,'\b(?:TRADE_RETCODE|TRADE_TRANSACTION|TRADE_ACTION|ORDER_STATE|ORDER_MAGIC|ORDER_SYMBOL|ORDER_COMMENT|ORDER_VOLUME|DEAL_ORDER|DEAL_TYPE)[A-Z_]*\b').Value | Sort-Object -Unique)) {
 $constants+="public const int $name=$value;"
 $value++
}
$shim=@'
using System;
public static class SendProbe {
 CONSTANTS
 public enum ENUM_ORDER_STATE { Canceled=ORDER_STATE_CANCELED }
 public class MqlTradeResult { public uint retcode,request_id; public ulong order,deal; public string comment=""; }
 public class MqlTradeRequest { public int action=TRADE_ACTION_DEAL; public string symbol="TEST",comment="unique"; public ulong magic=9; }
 public class MqlTradeTransaction { public int type=TRADE_TRANSACTION_REQUEST; public ulong order; }
 public class ManualExecution { public bool buy=true; }
 public class State {
   public bool active=true,uncertain,partial;
   public uint requestId=17;
   public ulong started=1000,nextPoll,order,deal;
   public long serverTime=1000,magic=9;
   public string symbol="TEST",comment="unique";
   public ManualExecution execution=new ManualExecution();
 }
 public static State g_manualSend;
 public static ulong Now;
 public static int HistoryState,Finished;
 public static bool HasDeal,OtherComment,HadPartial;
 public static void Reset() {
   g_manualSend=new State(); Now=1000; HistoryState=0; Finished=0;
   HasDeal=false; OtherComment=false; HadPartial=false;
 }
 static void ManualSendFinish(bool filled,string detail){g_manualSend.active=false;Finished=filled ? 1 : -1;}
 static void ManualSendStatus(){}
 static ulong GetTickCount64(){return Now;}
 static long TimeCurrent(){return 1000;}
 static long TimeTradeServer(){return 1000;}
 static string IntegerToString(long value){return value.ToString();}
 static string EnumToString(ENUM_ORDER_STATE state){return state.ToString();}
 static bool HistorySelect(long from,long to){return true;}
 static int HistoryOrdersTotal(){return HistoryState==0 ? 0 : 1;}
 static ulong HistoryOrderGetTicket(int index){return 42;}
 static bool HistoryOrderSelect(ulong order){return order==42 && HistoryState!=0;}
 static string HistoryOrderGetString(ulong order,int field){return field==ORDER_COMMENT ? (OtherComment ? "other" : "unique") : "TEST";}
 static long HistoryOrderGetInteger(ulong order,int field){return field==ORDER_MAGIC ? 9 : HistoryState;}
 static double HistoryOrderGetDouble(ulong order,int field){return field==ORDER_VOLUME_CURRENT && HadPartial ? 1 : 2;}
 static bool HistoryDealSelect(ulong deal){return HasDeal;}
 static long HistoryDealGetInteger(ulong deal,int field){return field==DEAL_ORDER ? 42 : DEAL_TYPE_BUY;}
 static int HistoryDealsTotal(){return HasDeal ? 1 : 0;}
 static ulong HistoryDealGetTicket(int index){return 81;}
 public static void Reply(uint code,uint id,ulong order,ulong deal,bool other=false){
   var request=new MqlTradeRequest();
   if(other) request.comment="unrelated";
   ManualSendTransaction(new MqlTradeTransaction(),request,new MqlTradeResult{retcode=code,request_id=id,order=order,deal=deal});
 }
'@
Add-Type -TypeDefinition ($shim.Replace('CONSTANTS',($constants -join ' '))+$body+'}')
[SendProbe]::Reset()
[SendProbe]::Reply([SendProbe]::TRADE_RETCODE_DONE,18,42,81,$false)
[SendProbe]::Reply([SendProbe]::TRADE_RETCODE_DONE,17,42,81,$true)
if([SendProbe]::Finished -ne 0){throw 'Unrelated response released the lock'}
[SendProbe]::Reply([SendProbe]::TRADE_RETCODE_PLACED,17,42,0,$false)
[SendProbe]::Reply([SendProbe]::TRADE_RETCODE_DONE_PARTIAL,17,42,81,$false)
if([SendProbe]::Finished -ne 0){throw 'Accepted or partially filled working order released the lock'}
[SendProbe]::HistoryState=[SendProbe]::ORDER_STATE_CANCELED
[SendProbe]::ManualSendPoll($true)
if([SendProbe]::Finished -ne 1){throw 'Final partial fill was not reported as filled'}
[SendProbe]::Reset()
[SendProbe]::Reply([SendProbe]::TRADE_RETCODE_TIMEOUT,17,0,0,$false)
if([SendProbe]::Finished -ne 0 -or ![SendProbe]::g_manualSend.uncertain){throw 'Timeout unlocked or omitted pending status'}
[SendProbe]::Now=20000
[SendProbe]::HistoryState=[SendProbe]::ORDER_STATE_FILLED
[SendProbe]::HasDeal=$true
[SendProbe]::OtherComment=$true
[SendProbe]::ManualSendPoll($true)
if([SendProbe]::Finished -ne 0){throw 'Unrelated history cleared the lock'}
[SendProbe]::OtherComment=$false
[SendProbe]::ManualSendPoll($true)
if([SendProbe]::Finished -ne 1 -or [SendProbe]::g_manualSend.deal -ne 81){throw 'Matching late fill did not release the lock with its deal'}
[SendProbe]::Reset()
[SendProbe]::Reply([SendProbe]::TRADE_RETCODE_REJECT,17,0,0,$false)
if([SendProbe]::Finished -ne -1){throw 'Definitive rejection did not release the lock'}
[SendProbe]::Reset()
[SendProbe]::Now=6001
[SendProbe]::ManualSendPoll($true)
if(![SendProbe]::g_manualSend.active -or ![SendProbe]::g_manualSend.uncertain){throw 'Silence must update status and keep the lock'}
[SendProbe]::Reply([SendProbe]::TRADE_RETCODE_PLACED,17,42,0,$false)
[SendProbe]::HistoryState=[SendProbe]::ORDER_STATE_CANCELED
[SendProbe]::ManualSendPoll($true)
if([SendProbe]::Finished -ne -1){throw 'Canceled order did not release the lock'}
$manualOpen=$ea.Substring($ea.IndexOf('void ManualOpen(bool buy)'))
if($manualOpen.IndexOf('if(g_manualSend.active') -gt $manualOpen.IndexOf('DayUpdate();') -or
   !$ea.Contains("ManualOpen(key == 'B')") -or !$source.Contains('g_manualSendReadyAt=GetTickCount64()+300')){
 throw 'Both manual hotkeys must reach the lock before order preparation and use the post-result guard'
}
Write-Output 'PASS: shared B/S guard, matching responses, partial fill, late fill, rejection, cancellation, and timeout without retry.'
