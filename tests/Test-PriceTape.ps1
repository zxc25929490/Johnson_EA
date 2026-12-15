# Execute the production price-tape bucketing and encoding on synthetic ticks; never sends orders.
$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot '..'
$tape=[IO.File]::ReadAllText((Join-Path $root 'PriceTape_MT5.mqh'))
$body=[regex]::Match($tape,'(?s)int TapeBucketCount\(.*?(?=\r?\n// ---------- MT5 side)').Value
if(!$body){throw 'Production tape code not found'}
$body=$body.Replace('const double &bid[]','double[] bid').Replace('const double &ask[]','double[] ask').Replace('const long &msc[]','long[] msc')
$body=$body.Replace('long &origin','out long origin').Replace('int &used','out int used')
$body=$body.Replace('long bl[],bh[],al[],ah[];','long[] bl=null,bh=null,al=null,ah=null;')
$body=$body.Replace('StringAdd(text,','text+=(')
$body=[regex]::Replace($body,'(?m)^(int|string) (Tape\w+)\(','public static $1 $2(')
$shim=@'
using System;
public static class TapeProbe {
 const long LONG_MAX=long.MaxValue, LONG_MIN=long.MinValue;
 static double MathRound(double v){return Math.Round(v,MidpointRounding.AwayFromZero);}
 static string IntegerToString(long v){return v.ToString();}
 static void ArrayResize(ref long[] a,int n){Array.Resize(ref a,n);}
'@
$body=$body.Replace('ArrayResize(bl,m); ArrayResize(bh,m); ArrayResize(al,m); ArrayResize(ah,m);','ArrayResize(ref bl,m); ArrayResize(ref bh,m); ArrayResize(ref al,m); ArrayResize(ref ah,m);')
Add-Type -TypeDefinition ($shim+$body+"`n}")
$checks=0
function Expect($name,$cond){ $script:checks++; if(!$cond){throw "Failed: $name"} }
$F=3900; $C=5; $T=23700; $S=1000000
Expect 'Bucket count 3900 fine + 3960 coarse' ([TapeProbe]::TapeBucketCount($F,$C,$T) -eq 7860)
Expect 'Before start' ([TapeProbe]::TapeBucket(($S-1),$S,$F,$C,$T) -eq -1)
Expect 'First second' ([TapeProbe]::TapeBucket($S,$S,$F,$C,$T) -eq 0)
Expect 'Last fine second' ([TapeProbe]::TapeBucket(($S+3899999),$S,$F,$C,$T) -eq 3899)
Expect 'First coarse bucket' ([TapeProbe]::TapeBucket(($S+3900000),$S,$F,$C,$T) -eq 3900)
Expect 'Coarse bucket holds 5 s' ([TapeProbe]::TapeBucket(($S+3904999),$S,$F,$C,$T) -eq 3900 -and [TapeProbe]::TapeBucket(($S+3905000),$S,$F,$C,$T) -eq 3901)
Expect 'Last bucket' ([TapeProbe]::TapeBucket(($S+23699999),$S,$F,$C,$T) -eq 7859)
Expect 'After end' ([TapeProbe]::TapeBucket(($S+23700000),$S,$F,$C,$T) -eq -1)

# Small layout: 3 fine seconds, then 5 s buckets to 13 s = 3 + 2 buckets.
$bid=[double[]]@(100.00,100.05,99.99,100.03,0,100.10,101.00,100.20)
$ask=[double[]]@(100.02,100.08,100.01,100.05,100.1,100.09,101.02,100.22)
$msc=[long[]]@($S,($S+900),($S+2000),($S+2500),($S+2600),($S+2700),($S+20000),($S+3000))
$base=[long]0; $used=0
$text=[TapeProbe]::TapeEncode($bid,$ask,$msc,$bid.Length,$S,3,5,13,0.01,[ref]$base,[ref]$used)
# bucket0: bid 10000..10005, ask 10002..10008 -> 0,5,2,3 ; bucket1 empty ; bucket2: bid 9999..10003 ask 10001..10005 -> -1,4,2,2
# bucket3 (3-7 s): bid 10020 ask 10022 -> 21,0,2,2 ; tick at 20 s is past the end ; bid 0 and ask<bid skipped
Expect 'Encoded buckets' ($text -eq '0,5,2,3;;-1,4,2,2;21,0,2,2;')
Expect 'Base is the first Bid low in points' ($base -eq 10000)
Expect 'Used ticks exclude invalid and out-of-range' ($used -eq 5)
$empty=[TapeProbe]::TapeEncode([double[]]@(),[double[]]@(),[long[]]@(),0,$S,3,5,13,0.01,[ref]$base,[ref]$used)
Expect 'No ticks: empty buckets only' ($empty -eq ';;;;' -and $used -eq 0 -and $base -eq 0)

$header=[regex]::Match($tape,'(?s)string TapeHeader\(\)\s*\{\s*return (.*?);').Groups[1].Value
$names=([regex]::Matches($header,'"([^"]*)"')|%{$_.Groups[1].Value}) -join '' -split '\\t'
Expect 'Header has 14 columns, data last' ($names.Count -eq 14 -and $names[13] -eq 'data' -and $names[2] -eq 'day_et')
$ea=[IO.File]::ReadAllText((Join-Path $root 'MambaFx_SR_v9_EA.mq5'))
Expect 'Included' ($ea.Contains('#include "PriceTape_MT5.mqh"'))
$timer=[regex]::Match($ea,'(?s)void OnTimer\(\).*?\n  \}').Value
Expect 'Runs on the timer' ($timer.Contains('TapeTick();'))
Expect 'Live, plus tester runs that export TN7' ($tape.Contains('InpTape && ((!InpBacktestMode && !MQLInfoInteger(MQL_TESTER)) || TJContextOn())'))
$liveTick=[regex]::Match($tape,'(?s)void TapeTick\(\).*?\n  \}').Value
Expect 'Tester leaves the live loop before its throttle' ($liveTick.IndexOf('if(TJContextOn()) { TapeTesterTick(false); return; }') -ge 0 -and $liveTick.IndexOf('if(TJContextOn()) { TapeTesterTick(false); return; }') -lt $liveTick.IndexOf('GetTickCount()'))
Expect 'Live loop is the original one' ($liveTick.Contains('for(int back=0;back<=MathMax(0,InpTapeBackfillDays);back++)') -and $liveTick.Contains('if(back>0 && session) return;') -and $liveTick.Contains('if(TapeWriteDay(key,dayET,_Symbol)) TapeMark(key);') -and !$liveTick.Contains('peer'))
$testerTick=[regex]::Match($tape,'(?s)void TapeTesterTick\(bool atEnd\)\r?\n  \{.*?\n  \}').Value
Expect 'Tester has no wall-clock throttle' ($testerTick -and !$testerTick.Contains('GetTickCount'))
Expect 'Tester checks once per day stage' ($testerTick.Contains('if(!atEnd && stage==g_tapeStage) return;'))
Expect 'Tester writes today after 16:01 or at the end of the run' ($testerTick.Contains('if(back==0 && hhmm<1601 && !atEnd) continue;'))
Expect 'Tester covers both replay symbols' ($testerTick.Contains('ReplayPeerSymbol()'))
$deinit=[regex]::Match($ea,'(?s)void OnDeinit\(const int reason\).*?\n  \}').Value
Expect 'A run that ends early still writes the day in progress' ($deinit.IndexOf('if(tjEnabled) TapeTesterTick(true);') -ge 0 -and $deinit.IndexOf('if(tjEnabled) TapeTesterTick(true);') -lt $deinit.IndexOf('TJ_Deinit();'))
$live=[regex]::Match($tape,'(?s)string TapePath\(\).*?\n  \}').Value
Expect 'Live tape path unchanged' ($live.Contains('return "TradingNote_MT5_Tape_"+symbol+".tsv";') -and $live.Contains('string symbol=_Symbol;'))
Expect 'Tester tape goes to the per-run context file' ($tape.Contains('TJContextOn() ? TJContextPath("tape",symbol) : TapePath()'))
Expect 'Tester tape is in Common\Files' ($tape.Contains('TJContextOn() ? FILE_COMMON : 0'))
Expect 'Tester tape includes the replay peer' ($tape.Contains('ReplayPeerSymbol()'))
$proto=[regex]::Match($ea,'(?s)bool TJContextOn\(\);.*?#include "BreakoutSim_MT5.mqh"').Value
Expect 'Prototypes precede the context users' ($proto.Contains('string TJContextPath(string kind,string symbol);') -and $proto.Contains('string ReplayPeerSymbol();'))
Expect 'Default ON' ($tape -match 'input bool InpTape=true;')
Expect 'Never trades' (-not ($tape -match 'CTrade|OrderSend|PositionModify|\.Buy\(|\.Sell\('))
Write-Output "PASS: $checks price tape checks; 1 s / 5 s buckets, Bid/Ask high-low delta encoding, invalid and out-of-range ticks skipped, 14-column file, timer wiring, live plus tester context, live backfill outside the session. No orders sent."
