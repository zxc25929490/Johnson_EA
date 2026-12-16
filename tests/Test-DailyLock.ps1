# Execute production DailyLockCount on synthetic deal histories; never connects to MT5 or sends orders.
$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot '..'
$source=[IO.File]::ReadAllText((Join-Path $root 'DailyLock_MT5.mqh'))
$body=[regex]::Match($source,'(?s)int DailyLockCount\(.*?(?=\r?\nlong DailyLockDayStart)').Value
if(!$body){throw 'Production DailyLockCount not found'}
$body=[regex]::Replace($body,'(?m)^int (DailyLock\w+)\(','public static int $1(')
$body=[regex]::Replace($body,'const (long|int|double) &(\w+)\[\]','$1[] $2')
Add-Type -TypeDefinition ("public static class LockProbe {`n"+$body+"`n}")
$checks=0
$day=1000000
# Each deal: position, entry (0 in / 1 out / 2 inout / 3 out_by), volume, net, time
function Count($deals,$dayStart=$day){
 $p=[long[]]@($deals|%{$_[0]}); $e=[int[]]@($deals|%{$_[1]}); $v=[double[]]@($deals|%{$_[2]})
 $n=[double[]]@($deals|%{$_[3]}); $t=[long[]]@($deals|%{$_[4]})
 return [LockProbe]::DailyLockCount($p,$e,$v,$n,$t,$deals.Count,$dayStart)
}
function Expect($name,$got,$want){ $script:checks++; if($got -ne $want){throw "$name expected $want, got $got"} }
Expect 'No deals' (Count @()) 0
Expect 'One stopped trade today' (Count @(@(1,0,66,0,($day+100)),@(1,1,66,-1999.8,($day+500)))) 1
Expect 'Winner today' (Count @(@(1,0,66,0,($day+100)),@(1,1,66,3725,($day+500)))) 0
Expect 'Breakeven stop with spread cost still counts' (Count @(@(1,0,33,0,($day+100)),@(1,1,33,-99,($day+500)))) 1
Expect 'Exact zero is not a loss' (Count @(@(1,0,33,0,($day+100)),@(1,1,33,0,($day+500)))) 0
Expect 'Commission on the entry deal makes a scratch a loss' (Count @(@(1,0,10,-7,($day+100)),@(1,1,10,5,($day+500)))) 1
Expect 'Partial TP then breakeven nets positive' (Count @(@(1,0,66,0,($day+100)),@(1,1,33,1980,($day+300)),@(1,1,33,-20,($day+900)))) 0
Expect 'Partial close still open does not count yet' (Count @(@(1,0,66,0,($day+100)),@(1,1,33,-990,($day+300)))) 0
Expect 'Loss closed yesterday does not count' (Count @(@(1,0,66,0,($day-5000)),@(1,1,66,-1980,($day-100)))) 0
Expect 'Opened yesterday, stopped today counts' (Count @(@(1,0,66,0,($day-5000)),@(1,1,66,-1980,($day+100)))) 1
Expect 'Open position with no exit' (Count @(,@(1,0,66,0,($day+100)))) 0
Expect 'Two symbols, two losses (11/09)' (Count @(@(1,0,66,0,($day+29)),@(2,0,50,0,($day+45)),@(1,1,66,-2135.9,($day+200)),@(2,1,50,-1676.64,($day+300)))) 2
Expect 'Close-by exit counts' (Count @(@(1,0,1,0,($day+10)),@(2,0,1,0,($day+20)),@(1,3,1,-50,($day+30)),@(2,3,1,20,($day+30)))) 1
Expect 'Deals out of order' (Count @(@(1,1,66,-1980,($day+500)),@(1,0,66,0,($day+100)))) 1
Expect 'Zero position id ignored' (Count @(@(0,0,1,0,($day+10)),@(0,1,1,-50,($day+30)))) 0
# 11/10: -0.05R breakeven stop, then -1.12R: the lock counts the first and blocks the second.
Expect '11/10 first trade alone locks' (Count @(@(1,0,66,0,($day+100)),@(1,1,66,-99,($day+200)))) 1
# Entries: positions opened today (in or in/out deal on/after dayStart), any symbol, any magic.
function Entries($deals,$dayStart=$day){
 $p=[long[]]@($deals|%{$_[0]}); $e=[int[]]@($deals|%{$_[1]}); $t=[long[]]@($deals|%{$_[4]})
 return [LockProbe]::DailyLockEntries($p,$e,$t,$deals.Count,$dayStart)
}
Expect 'Entries: none' (Entries @()) 0
Expect 'Entries: one open position today' (Entries @(,@(1,0,66,0,($day+100)))) 1
Expect 'Entries: winner today still counts' (Entries @(@(1,0,66,0,($day+100)),@(1,1,66,3725,($day+500)))) 1
Expect 'Entries: two positions, two symbols' (Entries @(@(1,0,66,0,($day+100)),@(2,0,50,0,($day+200)))) 2
Expect 'Entries: opened yesterday, closed today is not today' (Entries @(@(1,0,66,0,($day-5000)),@(1,1,66,-1980,($day+100)))) 0
Expect 'Entries: two entry deals of one position count once' (Entries @(@(1,0,1,0,($day+10)),@(1,0,1,0,($day+20)))) 1
Expect 'Entries: in/out reversal opens a position' (Entries @(,@(3,2,2,0,($day+10)))) 1
Expect 'Entries: zero position id ignored' (Entries @(,@(0,0,1,0,($day+10)))) 0
# Wiring: the lock runs inside ManualOpen before sizing and before the order guard, defaults ON at 1 loss.
$ea=[IO.File]::ReadAllText((Join-Path $root 'MambaFx_SR_v9_EA.mq5'))
$manual=[regex]::Match($ea,'(?s)void ManualOpen\(.*?(?=void ManualBreakeven)').Value
$lockAt=$manual.IndexOf('if(!DailyLockAllow(buy)) return;'); $checks++
if($lockAt -lt 0){throw 'ManualOpen does not call DailyLockAllow'}
foreach($later in @('RiskLots(','DayConfirmPress(','GuardAllow(buy)','ManualSendStart(')){ $checks++; if($manual.IndexOf($later) -lt $lockAt){throw "$later runs before the daily lock"} }
$checks++; if($ea -notmatch '#include "DailyLock_MT5.mqh"'){throw 'DailyLock not included'}
$checks++; if($source -notmatch 'input bool InpDailyLock=true;'){throw 'Daily lock must default ON'}
$checks++; if($source -notmatch 'input int  InpDailyLockLosses=0;'){throw 'The loss limit must default OFF: the lock is one trade a day'}
$checks++; if($source -notmatch 'input int  InpDailyLockTrades=1;'){throw 'Daily lock must default to 1 trade a day'}
$checks++; if($source -notmatch 'g_dailyLockTrades>=InpDailyLockTrades'){throw 'The trade count does not lock'}
$checks++; if($source -notmatch '!InpBacktestMode'){throw 'Daily lock must stay live only'}
$checks++; if($ea -notmatch 'if\(trans.type==TRADE_TRANSACTION_DEAL_ADD\) DailyLockRefresh\(\);'){throw 'Lock is not refreshed on new deals'}
Write-Output "PASS: $checks daily lock checks; counts fully closed losing positions by server day across symbols, net of costs, partial/open/yesterday excluded, wired before sizing and the order guard, default ON at 1 trade a day (loss limit optional, default off), live only. No orders sent."
