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
$hit=[regex]::Match($panel,'(?s)bool PlanMouseHit\(.*?(?=\r?\nvoid PlanMouseRelease)').Value
$hit=$hit.Replace('int &side,int &part','ref int side,ref int part').Replace('PlanPriceY(g_planEntries[i],enY)','PlanPriceY(g_planEntries[i],out enY)').Replace('PlanPriceY(g_planStops[i],slY)','PlanPriceY(g_planStops[i],out slY)').Replace('PlanPriceY(target,targetY)','PlanPriceY(target,out targetY)')
$hit=$hit.Replace('MathMin','Math.Min').Replace('MathMax','Math.Max').Replace('PlanMouseHit(','PlanGeometryHit(')
$events=$inputSource.Substring($inputSource.IndexOf('bool PlanEntryEvent('))
$body=$helpers+$close+$keys+$events+$move+$freeze+$hit
$body=[regex]::Replace($body,'(?m)^(bool|void) (\w+)\(', 'public static $1 $2(')
$body=[regex]::Replace($body,'(?m)^(bool|int|string|ulong) (g_planEntry\w+)', 'public static $1 $2')
$body=$body.Replace('double &price','ref double price').Replace('string &why','ref string why')
$body=$body.Replace('double &value','ref double value').Replace('PlanPositiveNumber(text,value)','PlanPositiveNumber(text,ref value)').Replace('PlanPositiveNumber(text,pips)','PlanPositiveNumber(text,ref pips)')
$body=$body.Replace('PlanEntryParse(text,price)','PlanEntryParse(text,ref price)').Replace('g_planEntryText,g_planEntryError)','g_planEntryText,ref g_planEntryError)')
$body=$body.Replace('PlanMouseHit(x,y,side,part)','PlanMouseHit(x,y,ref side,ref part)').Replace('ResolveKey(lparam,name,repeat)','ResolveKey(lparam,name,ref repeat)').Replace('StringToInteger(name)&1','0L&1')
$body=$body.Replace('int x=(int)lparam,y=(int)dparam,side=-1,part=-1;','int clickX=(int)lparam,clickY=(int)dparam,side=-1,part=-1;').Replace('PlanMouseHit(x,y,ref side,ref part)','PlanMouseHit(clickX,clickY,ref side,ref part)').Replace('MathAbs(y-g_planDragY)','MathAbs(clickY-g_planDragY)').Replace('PlanEntryDoubleClick(target,x,y,GetTickCount64())','PlanEntryDoubleClick(target,clickX,clickY,GetTickCount64())').Replace('PlanEntryOpen(stop ? -1 : side,x,y)','PlanEntryOpen(stop ? -1 : side,clickX,clickY)')
$shim=@'
using System;
public static class EntryInputProbe {
 public static double[] g_planEntries={100,80},g_planStops={90,90},g_planTP={130,60};
 public static bool[] g_planGroup={false,false},g_planTPCustom={true,true},g_planTouched={false,false};
 public static double Tick=0.25;
 public static double Pip=1;
 public const int CHARTEVENT_CLICK=1,CHARTEVENT_OBJECT_CLICK=2,CHARTEVENT_KEYDOWN=3,CHARTEVENT_MOUSE_MOVE=4,CHARTEVENT_CHART_CHANGE=5;
 public static bool PlanAvailable(){return !InpBacktestMode && InpFixedRisk;}
 public static bool InpBacktestMode=false,InpFixedRisk=true,g_planMode=true,g_planDragging=false;
 public static int HitSide=-1,HitPart=-1,g_planDragY;
 public static bool UseGeometry=false,g_planBuy=true;
 public static ulong Now;
 const string PFX="TEST";
 const int CHART_WIDTH_IN_PIXELS=1;
 static double TradePrice(double v){return Math.Round(v/Tick,MidpointRounding.AwayFromZero)*Tick;}
 static double PlanPipSize(){return Pip;}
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
 static bool PlanMouseHit(int x,int y,ref int side,ref int part){
   if(UseGeometry) return PlanGeometryHit(x,y,ref side,ref part);
   side=HitSide;part=HitPart;return side>=0;
 }
 static long ChartGetInteger(int chart,int property){return 1000;}
 static bool PlanPriceY(double price,out int y){y=(int)price;return true;}
 static double PlanTarget(int side){return g_planTP[side];}
 static int ResolveKey(long key,string flags,ref bool repeat){return (int)key;}
 static ulong GetTickCount64(){return Now;}
 static void PlanEntryOpen(int side,int x,int y){g_planEntryEditing=true;g_planEntrySide=side;g_planEntryText="";g_planEntryReplace=true;}
 static bool g_dragButtonHeld;
 public static bool ButtonHeld(){return g_dragButtonHeld;}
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
# Apply a shared distance through Enter with a non-default pip size and off-tick distance.
[EntryInputProbe]::Tick=0.25
[EntryInputProbe]::Pip=0.5
[EntryInputProbe]::g_planEntries=[double[]]@(100,80)
[EntryInputProbe]::g_planStops=[double[]]@(90,90)
[EntryInputProbe]::g_planTP=[double[]]@(130,60)
[EntryInputProbe]::g_planGroup=[bool[]]@($true,$false)
[EntryInputProbe]::g_planTouched=[bool[]]@($false,$false)
[EntryInputProbe]::g_planEntryEditing=$true
[EntryInputProbe]::g_planEntryText='10.3'
[EntryInputProbe]::PlanEntryKey(13)
if([EntryInputProbe]::g_planEntryEditing -or [EntryInputProbe]::g_planStops[0] -ne 94.75 -or [EntryInputProbe]::g_planStops[1] -ne 85.25){throw 'Shared SL did not apply equal tick-rounded distances'}
if(([EntryInputProbe]::g_planEntries -join ',') -ne '100,80' -or ([EntryInputProbe]::g_planTP -join ',') -ne '130,60' -or ![EntryInputProbe]::g_planGroup[0] -or [EntryInputProbe]::g_planGroup[1]){throw 'Shared SL changed Entry, custom TP or group state'}
if([EntryInputProbe]::g_planTouched -contains $false){throw 'Shared SL did not freeze both plans'}
foreach($text in @('', '0', '-3', '0.1', '199.9', '200', '1.2.3')) {
 if([EntryInputProbe]::PlanSharedSLApply($text,[ref]$why) -or [EntryInputProbe]::g_planStops[0] -ne 94.75 -or [EntryInputProbe]::g_planStops[1] -ne 85.25){throw "Invalid shared distance was not rejected atomically: $text"}
}
if($panel.Contains("if(key=='4')")){throw 'Old shared SL shortcut remains'}
foreach($side in @('buy','sell')) {
 $object='TESTplan_'+$side+'_slline'
 [EntryInputProbe]::Now+=10000
 if([EntryInputProbe]::PlanEntryEvent(2,100,100,$object)){throw 'Single SL click opened an editor'}
 [EntryInputProbe]::Now+=200
 if(![EntryInputProbe]::PlanEntryEvent(2,101,100,$object) -or [EntryInputProbe]::g_planEntrySide -ne -1){throw "Double click on $side SL did not open the shared editor"}
 [EntryInputProbe]::Now+=5
 [void][EntryInputProbe]::PlanEntryEvent(1,101,100,'')
 if(![EntryInputProbe]::g_planEntryEditing){throw 'Duplicate chart click closed shared SL editor'}
 [EntryInputProbe]::PlanEntryClose()
}
[EntryInputProbe]::Now+=10000
[void][EntryInputProbe]::PlanEntryEvent(2,100,100,'TESTplan_buy_enline')
[EntryInputProbe]::Now+=200
if([EntryInputProbe]::PlanEntryEvent(2,100,102,'TESTplan_buy_slline')){throw 'Entry and SL click combined into one gesture'}
[EntryInputProbe]::Now+=200
[EntryInputProbe]::HitSide=0
[EntryInputProbe]::HitPart=1
if(![EntryInputProbe]::PlanEntryEvent(1,100,102,'') -or [EntryInputProbe]::g_planEntrySide -ne -1){throw 'Coordinate hit did not open shared SL editor'}
[EntryInputProbe]::PlanEntryClose()
[EntryInputProbe]::Now+=10000
[void][EntryInputProbe]::PlanEntryEvent(2,100,100,'TESTplan_sell_enline')
[EntryInputProbe]::Now+=200
if(![EntryInputProbe]::PlanEntryEvent(2,100,100,'TESTplan_sell_enline') -or [EntryInputProbe]::g_planEntrySide -ne 1){throw 'Entry double click did not open the Entry editor'}
[EntryInputProbe]::PlanEntryClose()
[EntryInputProbe]::UseGeometry=$true
[EntryInputProbe]::g_planEntries=[double[]]@(100,80)
[EntryInputProbe]::g_planStops=[double[]]@(70,105)
[EntryInputProbe]::g_planTP=[double[]]@(130,60)
[EntryInputProbe]::Now+=10000
if([EntryInputProbe]::PlanEntryEvent(1,750,105,'')){throw 'Single click opened the editor'}
[EntryInputProbe]::Now+=200
if(![EntryInputProbe]::PlanEntryEvent(1,750,105,'') -or [EntryInputProbe]::g_planEntrySide -ne -1){throw 'Active BUY Entry intercepted closer SELL SL'}
[EntryInputProbe]::PlanEntryClose()
[EntryInputProbe]::Now+=10000
[void][EntryInputProbe]::PlanEntryEvent(1,750,100,'')
[EntryInputProbe]::Now+=200
if(![EntryInputProbe]::PlanEntryEvent(1,750,100,'') -or [EntryInputProbe]::g_planEntrySide -ne 0){throw 'Nearby SELL SL intercepted closer BUY Entry'}
[EntryInputProbe]::PlanEntryClose()
$eventHandler=$ea.Substring($ea.IndexOf('void OnChartEvent('))
if($eventHandler.IndexOf('PlanEntryEvent(') -gt $eventHandler.IndexOf('DragMouseEvent(')){throw 'Editor did not intercept drag/keyboard events first'}
if(!$panel.Contains('   PlanEntryClose();')){throw 'P cancellation leaves stale editor'}
if(!$inputSource.Contains("if(key=='B' || key=='S' || key=='E' || key=='C' || key=='R' || key=='P')") -or !$inputSource.Contains('{ PlanEntryClose(); return false; }')){throw 'Trading/reset/P command priority lost while editing'}
Write-Output 'PASS: production Entry and shared SL inputs, tick rounding, atomic invalid edits, BUY/SELL relocation, equal shared distances, custom TP preservation, numeric editing, Enter and Escape; no trade calls.'
