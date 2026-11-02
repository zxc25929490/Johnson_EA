$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot '..'
$inputSource=[IO.File]::ReadAllText((Join-Path $root 'PlanEntryInput_MT5.mqh'))
$panel=[IO.File]::ReadAllText((Join-Path $root 'TradingPanel_MT5.mqh'))
$ea=[IO.File]::ReadAllText((Join-Path $root 'MambaFx_SR_v9_EA.mq5'))
$helpers=[regex]::Match($inputSource,'(?s)bool g_planEntryEditing.*?(?=\r?\nvoid PlanEntryDraw)').Value
$close=[regex]::Match($inputSource,'(?s)void PlanEntryClose\(.*?(?=\r?\nvoid PlanEntryOpen)').Value
$keys=[regex]::Match($inputSource,'(?s)void PlanEntryKey\(.*?(?=\r?\nbool PlanEntryEvent)').Value
$move=[regex]::Match($panel,'(?s)bool PlanMoveSide\(.*?(?=\r?\nvoid PlanFreezeDefaults)').Value
$freeze=[regex]::Match($panel,'(?s)void PlanFreezeDefaults\(.*?(?=\r?\nvoid PlanLoadActive)').Value
$body=$helpers+$close+$keys+$move+$freeze
$body=[regex]::Replace($body,'(?m)^(bool|void) (\w+)\(', 'public static $1 $2(')
$body=[regex]::Replace($body,'(?m)^(bool|int|string|ulong) (g_planEntry\w+)', 'public static $1 $2')
$body=$body.Replace('double &price','ref double price').Replace('string &why','ref string why')
$body=$body.Replace('PlanEntryParse(text,price)','PlanEntryParse(text,ref price)').Replace('g_planEntryText,g_planEntryError)','g_planEntryText,ref g_planEntryError)')
$shim=@'
using System;
public static class EntryInputProbe {
 public static double[] g_planEntries={100,80},g_planStops={90,90},g_planTP={130,60};
 public static bool[] g_planGroup={false,false},g_planTPCustom={true,true},g_planTouched={false,false};
 public static double Tick=0.25;
 const string PFX="TEST";
 static double TradePrice(double v){return Math.Round(v/Tick,MidpointRounding.AwayFromZero)*Tick;}
 static bool MathIsValidNumber(double v){return !double.IsNaN(v)&&!double.IsInfinity(v);}
 static double MathAbs(double v){return Math.Abs(v);}
 static int StringLen(string s){return s.Length;}
 static ushort StringGetCharacter(string s,int i){return s[i];}
 static double StringToDouble(string s){return double.Parse(s,System.Globalization.CultureInfo.InvariantCulture);}
 static string StringSubstr(string s,int i,int n){return s.Substring(i,n);}
 static int StringFind(string s,string v){return s.IndexOf(v);}
 static string IntegerToString(int n){return n.ToString();}
 static void PlanEntryDraw(){}
 static void ObjectsDeleteAll(int chart,string prefix){}
 static void ChartRedraw(){}
 static void PlanLoadActive(){}
 static void PlanRefresh(){}
'@
Add-Type -TypeDefinition ($shim+$body+'}')
[double]$price=0;[string]$why=''
foreach($text in @('', '.', '-1', '0', 'NaN', 'Infinity', '1e5', '1.2.3', '100foo', '0.001')) {
 if([EntryInputProbe]::PlanEntryParse($text,[ref]$price)){throw "Invalid price accepted: $text"}
}
if(![EntryInputProbe]::PlanEntryParse('100.13',[ref]$price) -or $price -ne 100.25){throw 'Tick rounding failed'}
if(![EntryInputProbe]::PlanEntryApply(0,'110',[ref]$why)){throw $why}
if([EntryInputProbe]::g_planEntries[0] -ne 110 -or [EntryInputProbe]::g_planStops[0] -ne 100 -or [EntryInputProbe]::g_planTP[0] -ne 140 -or [EntryInputProbe]::g_planEntries[1] -ne 80){throw 'Typed Entry failed to translate its own SL/TP'}
foreach($text in @('0.25','-1','abc')) {
 if([EntryInputProbe]::PlanEntryApply(0,$text,[ref]$why) -or [EntryInputProbe]::g_planEntries[0] -ne 110){throw 'Invalid edit was not atomic'}
}
[EntryInputProbe]::g_planGroup[0]=$true
if(![EntryInputProbe]::PlanEntryApply(0,'150',[ref]$why)){throw $why}
if([EntryInputProbe]::g_planStops[0] -ne 140 -or [EntryInputProbe]::g_planTP[0] -ne 180 -or [EntryInputProbe]::g_planStops[1] -ne 90){throw 'Group translation/direction isolation failed'}
if(![EntryInputProbe]::PlanEntryApply(1,'75',[ref]$why)){throw $why}
foreach($text in @('95','59')) {
 if(![EntryInputProbe]::PlanEntryApply(1,$text,[ref]$why)){throw 'SELL relocation blocked by old SL/TP'}
 if([EntryInputProbe]::g_planStops[1]-[EntryInputProbe]::g_planEntries[1] -ne 10 -or [EntryInputProbe]::g_planEntries[1]-[EntryInputProbe]::g_planTP[1] -ne 20){throw 'SELL distances changed'}
}
if([EntryInputProbe]::PlanEntryDoubleClick(0,100,100,1000)){throw 'Single click opens editor'}
if([EntryInputProbe]::PlanEntryDoubleClick(0,100,100,1010)){throw 'Duplicate physical click opens editor'}
if(![EntryInputProbe]::PlanEntryDoubleClick(0,103,101,1200)){throw 'Double click did not open'}
if([EntryInputProbe]::PlanEntryDoubleClick(0,100,100,1300)){throw 'Triple click reused confirmation'}
if([EntryInputProbe]::PlanEntryDoubleClick(1,100,100,1400)){throw 'Cross-side double click accepted'}
if([EntryInputProbe]::PlanEntryDoubleClick(1,100,100,1900)){throw 'Expired click accepted'}
if([EntryInputProbe]::PlanEntryDoubleClick(1,130,100,2000)){throw 'Distant click accepted'}
# Typing replaces the initial price, supports number pad / decimal / backspace,
# and ignores letters within the text editor itself (event router handles commands).
[EntryInputProbe]::g_planEntryEditing=$true
[EntryInputProbe]::g_planEntryText='99999';[EntryInputProbe]::g_planEntryReplace=$true
foreach($key in @(49,96,190,53,8,50)){[EntryInputProbe]::PlanEntryKey($key)}
if([EntryInputProbe]::g_planEntryText -ne '10.2'){throw 'Numeric editing failed'}
[EntryInputProbe]::PlanEntryKey(66)
if([EntryInputProbe]::g_planEntryText -ne '10.2'){throw 'Trade hotkey changed input'}
[EntryInputProbe]::PlanEntryKey(27)
if([EntryInputProbe]::g_planEntryEditing){throw 'Escape did not cancel'}
[EntryInputProbe]::g_planEntryEditing=$true;[EntryInputProbe]::g_planEntrySide=1
[EntryInputProbe]::g_planEntryText='78'
[EntryInputProbe]::PlanEntryKey(13)
if([EntryInputProbe]::g_planEntryEditing -or [EntryInputProbe]::g_planEntries[1] -ne 78){throw 'Enter did not apply/close'}
# Reproduce the reported SELL 52070 case above the old stop, with key-3 OFF.
[EntryInputProbe]::Tick=0.01
[EntryInputProbe]::g_planEntries=[double[]]@(52199,51940)
[EntryInputProbe]::g_planStops=[double[]]@(52163.8,51973.2)
[EntryInputProbe]::g_planTP=[double[]]@(52304.6,51840.4)
[EntryInputProbe]::g_planGroup=[bool[]]@($false,$false)
if(![EntryInputProbe]::PlanEntryApply(1,'52070',[ref]$why)){throw "Reported SELL case failed: $why"}
if([EntryInputProbe]::g_planEntries[1] -ne 52070 -or [Math]::Abs([EntryInputProbe]::g_planStops[1]-52103.2) -gt 1e-7 -or [Math]::Abs([EntryInputProbe]::g_planTP[1]-51970.4) -gt 1e-7){throw 'Reported SELL distances not preserved'}
if([EntryInputProbe]::g_planEntries[0] -ne 52199 -or [EntryInputProbe]::g_planStops[0] -ne 52163.8 -or [EntryInputProbe]::g_planGroup[1]){throw 'SELL input changed BUY or key-3 state'}
$eventHandler=$ea.Substring($ea.IndexOf('void OnChartEvent('))
if($eventHandler.IndexOf('PlanEntryEvent(') -gt $eventHandler.IndexOf('DragMouseEvent(')){throw 'Editor did not intercept drag/keyboard events first'}
if(!$panel.Contains('   PlanEntryClose();')){throw 'P cancellation leaves stale editor'}
if(!$inputSource.Contains("if(key=='B' || key=='S' || key=='E' || key=='C' || key=='R' || key=='P')") -or !$inputSource.Contains('{ PlanEntryClose(); return false; }')){throw 'Trading/reset/P command priority lost while editing'}
Write-Output 'PASS: production Entry input parsing, tick rounding, atomic invalid edits, BUY/SELL relocation across old SL/TP, distance preservation/isolation, reported SELL 52070 with key-3 OFF, double-click dedup/timeout/distance/side, numeric editing, Enter and Escape; no trade calls.'
