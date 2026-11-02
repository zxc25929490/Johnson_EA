# Runs the actual pure MQL movement helper as C# with symbol-price shims.
# No terminal connection, orders, or account data are used.
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\TradingPanel_MT5.mqh'))
$move=[regex]::Match($source,'(?s)bool PlanMoveSide\(.*?(?=\r?\nvoid PlanFreezeDefaults)').Value.Trim()
$freeze=[regex]::Match($source,'(?s)void PlanFreezeDefaults\(.*?(?=\r?\nvoid PlanLoadActive)').Value.Trim()
if(!$move -or !$freeze) { throw 'Production helpers not found' }
$move=$move.Replace('bool PlanMoveSide(', 'public static bool PlanMoveSide(')
$freeze=$freeze.Replace('void PlanFreezeDefaults(', 'public static void PlanFreezeDefaults(')
$tpMove=[regex]::Match($source,'(?s)bool PlanMoveTP\(.*?(?=\r?\nvoid PlanDiagram)').Value.Trim().Replace('bool PlanMoveTP(', 'public static bool PlanMoveTP(')
$default=[regex]::Match($source,'(?s)void PlanApplyDefault\(.*?(?=\r?\nvoid PlanEnsure)').Value.Trim().Replace('void PlanApplyDefault(', 'public static void PlanApplyDefault(')
$selection=[regex]::Match($source,'(?s)void PlanSetActive\(.*?(?=\r?\nvoid PlanSelectSide)').Value.Trim().Replace('void PlanSetActive(', 'public static void PlanSetActive(')
$integerUnit=[regex]::Match($source,'(?s)double IntegerLotUnit\(.*?(?=\r?\nbool RiskLots)').Value.Trim().Replace('double IntegerLotUnit(', 'public static double IntegerLotUnit(')
$prefix=@"
using System;
public static class PlanMovementProbe {
 public static double[] g_planEntries = new double[2];
 public static double[] g_planStops = new double[2];
 public static bool[] g_planTouched = new bool[2];
 public static double[] g_planTP = new double[2];
 public static bool[] g_planTPCustom = new bool[2];
 public static bool g_planDragging,g_planDragGroup,g_planBuy;
 public static int g_planDragSide,g_planDragSelected;
 public static double g_planDragBase,g_planDragPricePerPixel,g_planEntry,g_planSL;
 public static double tick = 0.1;
 static double MathRound(double x) { return Math.Round(x,MidpointRounding.AwayFromZero); }
 static bool MathIsValidNumber(double x) { return !double.IsNaN(x) && !double.IsInfinity(x); }
 static double TradePrice(double x) { return Math.Round(x/tick,MidpointRounding.AwayFromZero)*tick; }
"@
Add-Type -TypeDefinition ($prefix+$move+"`n"+$freeze+"`n"+$tpMove+"`n"+$default+"`n"+$selection+"`n"+$integerUnit+"`n}")
function Assert-Close($actual,$expected,$message) {
 if([Math]::Abs($actual-$expected) -gt 0.0000001) { throw "$message : $actual != $expected" }
}
$checks=0
foreach($tickSize in @(0.1,0.25,1.0)) {
 [PlanMovementProbe]::tick=$tickSize
 foreach($side in @(0,1)) {
  foreach($selected in @(0,1)) {
   foreach($group in @($false,$true)) {
    [PlanMovementProbe]::g_planEntries[0]=52000
    [PlanMovementProbe]::g_planStops[0]=51950
    [PlanMovementProbe]::g_planEntries[1]=52200
    [PlanMovementProbe]::g_planStops[1]=52260
    for($i=0;$i -lt 100;$i++) {
     $other=1-$side
     $otherEntry=[PlanMovementProbe]::g_planEntries[$other]
     $otherStop=[PlanMovementProbe]::g_planStops[$other]
     $entry=[PlanMovementProbe]::g_planEntries[$side]
     $stop=[PlanMovementProbe]::g_planStops[$side]
     $delta=if($i%2 -eq 0){5.0}else{-5.0}
     if(![PlanMovementProbe]::PlanMoveSide($side,$selected,$group,$delta)){throw 'Valid move rejected'}
     Assert-Close ([PlanMovementProbe]::g_planEntries[$other]) $otherEntry 'Other entry moved'
     Assert-Close ([PlanMovementProbe]::g_planStops[$other]) $otherStop 'Other SL moved'
     $expectedEntry=if($group -or $selected -eq 0){$entry+$delta}else{$entry}
     $expectedStop=if($group -or $selected -eq 1){$stop+$delta}else{$stop}
     Assert-Close ([PlanMovementProbe]::g_planEntries[$side]) $expectedEntry 'Wrong entry'
     Assert-Close ([PlanMovementProbe]::g_planStops[$side]) $expectedStop 'Wrong SL'
     if($group){Assert-Close ([PlanMovementProbe]::g_planEntries[$side]-[PlanMovementProbe]::g_planStops[$side]) ($entry-$stop) 'Distance changed'}
     $checks++
    }
   }
  }
 }
}
# Alternate selected sides while both group flags would be enabled in the UI.
for($i=0;$i -lt 200;$i++) {
 $side=$i%2; $other=1-$side
 $before=[PlanMovementProbe]::g_planEntries[$other]
 [void][PlanMovementProbe]::PlanMoveSide($side,1,$true,5)
 Assert-Close ([PlanMovementProbe]::g_planEntries[$other]) $before 'Side switch leaked'
 $checks++
}
$beforeEntry=[PlanMovementProbe]::g_planEntries[0]
$beforeStop=[PlanMovementProbe]::g_planStops[0]
if([PlanMovementProbe]::PlanMoveSide(0,1,$true,-100000)){throw 'Negative price accepted'}
if([PlanMovementProbe]::PlanMoveSide(0,1,$true,[double]::NaN)){throw 'NaN accepted'}
Assert-Close ([PlanMovementProbe]::g_planEntries[0]) $beforeEntry 'Rejected move changed entry'
Assert-Close ([PlanMovementProbe]::g_planStops[0]) $beforeStop 'Rejected move changed stop'
[PlanMovementProbe]::g_planTouched[0]=$false
[PlanMovementProbe]::g_planTouched[1]=$false
[PlanMovementProbe]::PlanFreezeDefaults()
if(![PlanMovementProbe]::g_planTouched[0] -or ![PlanMovementProbe]::g_planTouched[1]) {throw 'Automatic zone following was not frozen'}
Write-Output "PASS: $checks moves, opposite-side isolation, group distance, side switching, invalid-move atomicity, and default freeze."

# TP edits are isolated; group translation preserves the edited target distance.
[PlanMovementProbe]::g_planEntries[0]=52000
[PlanMovementProbe]::g_planStops[0]=51950
[PlanMovementProbe]::g_planEntries[1]=52200
[PlanMovementProbe]::g_planStops[1]=52260
if(![PlanMovementProbe]::PlanMoveTP(0,52150)){throw 'Valid BUY TP rejected'}
if(![PlanMovementProbe]::PlanMoveTP(1,52050)){throw 'Valid SELL TP rejected'}
$otherTP=[PlanMovementProbe]::g_planTP[1]
[void][PlanMovementProbe]::PlanMoveSide(0,1,$true,10)
Assert-Close ([PlanMovementProbe]::g_planTP[0]) 52160 'Group TP did not follow'
Assert-Close ([PlanMovementProbe]::g_planTP[1]) $otherTP 'Other TP changed'
[void][PlanMovementProbe]::PlanMoveSide(0,1,$false,-10)
Assert-Close ([PlanMovementProbe]::g_planTP[0]) 52160 'Single SL move changed custom TP'
if([PlanMovementProbe]::PlanMoveTP(0,51900)){throw 'Wrong-side BUY TP accepted'}
if([PlanMovementProbe]::PlanMoveTP(1,52300)){throw 'Wrong-side SELL TP accepted'}
Assert-Close ([PlanMovementProbe]::g_planTP[0]) 52160 'Invalid TP changed state'
Write-Output 'PASS: TP editing, wrong-side rejection, group translation, and opposite-side TP isolation.'
# First attach -> P snapshot -> immediate movement -> late zone/tick updates.
foreach($side in @(0,1)) {
 [PlanMovementProbe]::g_planEntries[0]=0; [PlanMovementProbe]::g_planEntries[1]=0
 [PlanMovementProbe]::g_planTouched[0]=$false; [PlanMovementProbe]::g_planTouched[1]=$false
 [PlanMovementProbe]::g_planTPCustom[0]=$false; [PlanMovementProbe]::g_planTPCustom[1]=$false
 [PlanMovementProbe]::PlanApplyDefault(0,52000,51950,$true)
 [PlanMovementProbe]::PlanApplyDefault(1,52200,52250,$true)
 [PlanMovementProbe]::PlanFreezeDefaults()
 $other=1-$side
 $otherEntry=[PlanMovementProbe]::g_planEntries[$other]
 $otherStop=[PlanMovementProbe]::g_planStops[$other]
 for($i=0;$i -lt 100;$i++) {
  [void][PlanMovementProbe]::PlanMoveSide($side,1,$true,5)
  [PlanMovementProbe]::PlanApplyDefault(0,53000+$i,52950+$i,$false)
  [PlanMovementProbe]::PlanApplyDefault(1,54000+$i,54050+$i,$false)
  Assert-Close ([PlanMovementProbe]::g_planEntries[$other]) $otherEntry 'Initial-session other entry changed'
  Assert-Close ([PlanMovementProbe]::g_planStops[$other]) $otherStop 'Initial-session other SL changed'
 }
 # Reopening P must preserve the untouched-by-gesture side from the session snapshot.
 [PlanMovementProbe]::PlanApplyDefault($other,55000,54950,$true)
 Assert-Close ([PlanMovementProbe]::g_planEntries[$other]) $otherEntry 'Reopen changed frozen side'
}
Write-Output 'PASS: first-P snapshot, 200 immediate moves with late default updates, and reopen isolation.'
# P must explicitly select a side exactly like 2, even when drag state is dirty.
[PlanMovementProbe]::g_planEntries[0]=52000; [PlanMovementProbe]::g_planStops[0]=51950
[PlanMovementProbe]::g_planEntries[1]=52200; [PlanMovementProbe]::g_planStops[1]=52250
[PlanMovementProbe]::g_planDragging=$true; [PlanMovementProbe]::g_planDragSide=1
[PlanMovementProbe]::g_planDragGroup=$true; [PlanMovementProbe]::g_planDragBase=999
[PlanMovementProbe]::PlanSetActive(0)
if(![PlanMovementProbe]::g_planBuy -or [PlanMovementProbe]::g_planDragging -or [PlanMovementProbe]::g_planDragSide -ne -1 -or [PlanMovementProbe]::g_planDragGroup) {throw 'First P selection did not reset drag ownership'}
Assert-Close ([PlanMovementProbe]::g_planEntry) 52000 'First P did not load Entry'
Assert-Close ([PlanMovementProbe]::g_planSL) 51950 'First P did not load SL'
[void][PlanMovementProbe]::PlanMoveSide(0,1,$true,5)
Assert-Close ([PlanMovementProbe]::g_planEntries[1]) 52200 'First P moved opposite side'
[PlanMovementProbe]::PlanSetActive(1)
Assert-Close ([PlanMovementProbe]::g_planEntry) 52200 '2 transition did not load SELL'
[PlanMovementProbe]::PlanSetActive(0)
Assert-Close ([PlanMovementProbe]::g_planEntry) 52005 'Switching back lost BUY'
Write-Output 'PASS: explicit first-P selection equals key-2 selection; stale gesture cleared without moving the opposite side.'
foreach($case in @(@(0.01,1),@(0.1,1),@(0.25,1),@(0.3,3),@(1,1),@(2.5,5),@(3,3))) {
 $unit=[PlanMovementProbe]::IntegerLotUnit($case[0])
 Assert-Close $unit $case[1] 'Integer lot quantum incorrect'
 Assert-Close ($unit/$case[0]) ([Math]::Round($unit/$case[0])) 'Integer lot violates broker step'
}
Assert-Close ([PlanMovementProbe]::IntegerLotUnit(0)) 0 'Invalid step accepted'
Write-Output 'PASS: integer lot units satisfy ordinary and fractional broker volume steps.'