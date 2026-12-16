# Execute production SpreadOrderLevels / SpreadPreviewLevels; never connects to MT5 or sends orders.
$ErrorActionPreference='Stop'
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\SpreadStops_MT5.mqh'))
$body=[regex]::Match($source,'(?s)bool SpreadOrderLevels\(.*').Value
if(!$body){throw 'Production SpreadOrderLevels not found'}
$body=$body.Replace('bool SpreadOrderLevels(','public static bool SpreadOrderLevels(').Replace('void SpreadPreviewLevels(','public static void SpreadPreviewLevels(')
$body=$body.Replace('double &sl','out double sl').Replace('double &tp','out double tp').Replace('double &stopOffset','out double stopOffset')
$body=$body.Replace('double &riskEntry','out double riskEntry').Replace('double &riskStop','out double riskStop')
# BacktestStopLevels (end of file) is tested in Test-BacktestStops.ps1; it only needs to compile here.
$body=$body.Replace('bool BacktestStopLevels(','static bool BacktestStopLevels(').Replace('double &distance','out double distance').Replace(',sl,tp,stopOffset)',',out sl,out tp,out stopOffset)')
if(!$body.Contains('static double MathAbs')){$body='static double MathAbs(double v){return Math.Abs(v);}'+"`n"+$body}
$prefix=@'
using System;
public static class SpreadProbe {
 static bool MathIsValidNumber(double v){return !double.IsNaN(v)&&!double.IsInfinity(v);}
 static double MathFloor(double v){return Math.Floor(v);}
 static double MathCeil(double v){return Math.Ceiling(v);}
 static double MathRound(double v){return Math.Round(v,MidpointRounding.AwayFromZero);}
 static double NormalizeDouble(double v,int d){return Math.Round(v,d,MidpointRounding.AwayFromZero);}
'@
Add-Type -TypeDefinition ($prefix+$body+"`n}")
$checks=0
function Levels($buy,$follow,$bid,$ask,$entry,$stop,$custom,$planTP,$rr) {
 [double]$sl=0;[double]$tp=0;[double]$off=0
 $ok=[SpreadProbe]::SpreadOrderLevels($buy,$follow,$bid,$ask,$entry,$stop,$custom,$planTP,$rr,0.01,2,[ref]$sl,[ref]$tp,[ref]$off)
 return @{ok=$ok;sl=[Math]::Round($sl,2);tp=[Math]::Round($tp,2);off=[Math]::Round($off,3)}
}
function Expect($name,$got,$ok,$sl,$tp,$off) {
 $script:checks++
 if($got.ok -ne $ok -or $got.sl -ne $sl -or $got.tp -ne $tp -or $got.off -ne $off){
  throw "$name expected ok=$ok sl=$sl tp=$tp off=$off, got ok=$($got.ok) sl=$($got.sl) tp=$($got.tp) off=$($got.off)"
 }
}
# US30 example: Bid 52000, Ask 52002.1, planned 50-point stop, 3R target.
Expect 'BUY follow' (Levels $true $true 52000 52002.1 52000 51950 $false 0 3) $true 51950 52150 2.1
Expect 'SELL follow' (Levels $false $true 52000 52002.1 52000 52050 $false 0 3) $true 52052.1 51852.1 2.1
Expect 'BUY absolute' (Levels $true $false 52000 52002.1 52010 51950 $false 0 3) $true 51950 52150 0
Expect 'SELL absolute' (Levels $false $false 52000 52002.1 51990 52050 $false 0 3) $true 52052.1 51852.1 0
Expect 'BUY custom TP' (Levels $true $true 52000 52002.1 52000 51950 $true 52100 3) $true 51950 52100 2.1
Expect 'SELL custom TP' (Levels $false $true 52000 52002.1 52000 52050 $true 51900 3) $true 52052.1 51902.1 2.1
Expect 'SELL zero spread' (Levels $false $true 52000 52000 52000 52050 $false 0 3) $true 52050 51850 0
Expect 'No TP when rr=0' (Levels $false $true 52000 52002.1 52000 52050 $false 0 0) $true 52052.1 0 2.1
Expect 'Off-tick spread rounds stop away from price' (Levels $false $true 52000 52002.105 52000 52050 $false 0 0) $true 52052.11 0 2.105
Expect 'BUY price already below planned stop' (Levels $true $false 51940 51942.1 52000 51950 $false 0 3) $false 0 0 0
Expect 'SELL price already above planned stop' (Levels $false $false 52060 52062.1 52000 52050 $false 0 3) $false 0 0 0
Expect 'Invalid plan direction' (Levels $true $true 52000 52002.1 52000 52050 $false 0 3) $false 0 0 0
Expect 'Ask below Bid rejected' (Levels $true $true 52000 51999 52000 51950 $false 0 3) $false 0 0 0
# Invariant: the Bid chart must travel at least the planned distance before either stop triggers,
# and the stop never sits on the wrong side of the quote.
$rand=New-Object Random 7
for($i=0;$i -lt 4000;$i++){
 $buy=($i%2) -eq 0; $follow=($i%4) -lt 2
 $bid=[Math]::Round(20000+$rand.NextDouble()*40000,2)
 $spread=[Math]::Round($rand.NextDouble()*5,2); $ask=$bid+$spread
 $d=[Math]::Round(5+$rand.NextDouble()*80,2)
 $entry=if($follow){$bid}else{[Math]::Round($bid+($rand.NextDouble()-0.5)*$d,2)}
 $stop=if($buy){$entry-$d}else{$entry+$d}
 $r=Levels $buy $follow $bid $ask $entry $stop $false 0 3
 $checks++
 $chartStop=if($follow){ if($buy){$bid-$d}else{$bid+$d} } else { $stop }
 $roomNeeded=if($buy){$bid-$chartStop}else{$chartStop-$bid}
 if($roomNeeded -le 0){ if($r.ok){throw "Accepted a stop already crossed: $i"}; continue }
 if(!$r.ok){throw "Rejected valid case $i"}
 $room=if($buy){$bid-$r.sl}else{$r.sl-$spread-$bid}
 if($room -lt $roomNeeded-0.0001){throw "Chart room shrank in case $i ($room < $roomNeeded)"}
 if($buy -and $r.sl -ge $bid){throw "BUY stop above Bid in case $i"}
 if(!$buy -and $r.sl -le $ask){throw "SELL stop below Ask in case $i"}
}
# Planner preview uses the same distances as the order.
[double]$e=0;[double]$s=0
[SpreadProbe]::SpreadPreviewLevels($true,52000,51950,2.1,[ref]$e,[ref]$s); $checks++
if([Math]::Round($e,2) -ne 52002.1 -or $s -ne 51950){throw 'BUY preview distance'}
[SpreadProbe]::SpreadPreviewLevels($false,52000,52050,2.1,[ref]$e,[ref]$s); $checks++
if($e -ne 52000 -or [Math]::Round($s,2) -ne 52052.1){throw 'SELL preview distance'}
[SpreadProbe]::SpreadPreviewLevels($false,52000,52050,[double]::NaN,[ref]$e,[ref]$s); $checks++
if($e -ne 52000 -or $s -ne 52050){throw 'Invalid spread changed preview'}
Write-Output "PASS: $checks spread-aware stop checks; BUY uses the Bid chart stop, SELL adds the spread to SL and TP, FILL_DISTANCE and ABSOLUTE, custom TP, rounding never shrinks chart room, crossed stops rejected, preview matches order. No orders sent."
