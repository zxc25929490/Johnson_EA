$ErrorActionPreference='Stop'
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\SpeedCalibration_MT5.mqh'))
$source=($source -split '\r?\n' | Where-Object {$_ -notmatch '^input'}) -join "`n"
$source=[regex]::Replace($source,'(?m)^(int|long|double|bool) (g_cal\w+)', 'public static $1 $2')
$source=[regex]::Replace($source,'(?m)^(void|long) (SpeedCal\w+)\(', 'public static $1 $2(')
$source=$source.Replace('string SpeedCalFilename','static string SpeedCalFilename').Replace('const MqlTick &tick','MqlTick tick').Replace('(string)(tick.time_msc-previousMsc)','(tick.time_msc-previousMsc).ToString()')
$source=$source.Replace('StringReplace(symbol,','StringReplace(ref symbol,').Replace('(string)ChartID()','ChartID().ToString()').Replace('(string)second','second.ToString()').Replace('(string)GetTickCount64()','GetTickCount64().ToString()')
$shim=@'
using System;
using System.Collections.Generic;
public static class SpeedCalProbe {
 const int INVALID_HANDLE=-1,MQL_TESTER=1,FILE_WRITE=1,FILE_CSV=2,FILE_ANSI=4,FILE_SHARE_READ=8,ACCOUNT_SERVER=0;
 const string _Symbol="US30.cash";
 public struct MqlTick { public double bid,ask,last; public long time_msc; }
 public static bool InpSpeedCalibration=false,InpSpeedCalibrationTicks=true,Tester=false,g_isNas=false;
 public static double InpSpeedPoint=1;
 public static long Clock=100;
 public static int Opens=0,Closes=0;
 public static List<object[]> Rows=new List<object[]>();
 static bool MQLInfoInteger(int v){return Tester;}
 static bool MathIsValidNumber(double v){return !double.IsNaN(v)&&!double.IsInfinity(v);}
 static long TimeGMT(){return Clock;}
 static long ChartID(){return 1;}
 static long GetTickCount64(){return Clock*1000;}
 static void StringReplace(ref string s,string a,string b){s=s.Replace(a,b);}
 static int FileOpen(string s,int f,char d){Opens++;return Opens;}
 static void FileClose(int handle){Closes++;}
 static void FileFlush(int handle){}
 static void FileWrite(int handle,params object[] values){Rows.Add(values);}
 static void Print(params object[] values){}
 static int GetLastError(){return 0;}
 static double MathMax(double a,double b){return Math.Max(a,b);}
 static string DoubleToString(double v,int d){return v.ToString("F"+d,System.Globalization.CultureInfo.InvariantCulture);}
 static string AccountInfoString(int v){return "TEST_SERVER";}
 public static void SpeedCalRecord(double speed){SpeedCalRecord(speed,SpeedCalUtcSecond());}
 public static void Tick(long ms,double bid,double priorBid,long priorMs,double speed,bool calculated){
   SpeedCalTick(new MqlTick{time_msc=ms,bid=bid,ask=bid+0.1,last=bid},priorBid,priorMs,speed,calculated,SpeedCalUtcSecond());
 }
'@
Add-Type -TypeDefinition ($shim+$source+'}')
[SpeedCalProbe]::SpeedCalRecord(10)
[SpeedCalProbe]::Tick(100000,100,0,0,0,$false)
if([SpeedCalProbe]::Opens -ne 0){throw 'Default OFF wrote a file'}
[SpeedCalProbe]::InpSpeedCalibration=$true;[SpeedCalProbe]::Tester=$true
[SpeedCalProbe]::SpeedCalRecord(10)
[SpeedCalProbe]::Tick(100000,100,0,0,0,$false)
if([SpeedCalProbe]::Opens -ne 0){throw 'Tester recording was mistaken for live data'}
[SpeedCalProbe]::Tester=$false
[SpeedCalProbe]::SpeedCalRecord(100) # partial initial second
[SpeedCalProbe]::Clock=101;[SpeedCalProbe]::SpeedCalRecord(5)
[SpeedCalProbe]::SpeedCalRecord(20)
[SpeedCalProbe]::Clock=102;[SpeedCalProbe]::SpeedCalRecord(1)
if([SpeedCalProbe]::Rows.Count -ne 2){throw 'Partial second was recorded or completed second missing'}
$row=[SpeedCalProbe]::Rows[1]
if($row[2] -ne 'CAPITALCOM:US30' -or $row[5] -ne 101 -or $row[7] -ne 2 -or $row[8] -ne '20.00000000'){throw 'Reference/time/count/peak mismatch'}
[SpeedCalProbe]::g_isNas=$true
[SpeedCalProbe]::Clock=103;[SpeedCalProbe]::SpeedCalRecord(10)
if([SpeedCalProbe]::Rows[2][2] -ne 'CAPITALCOM:NAS100'){throw 'NAS100 reference mismatch'}
$before=[SpeedCalProbe]::Rows.Count
[SpeedCalProbe]::SpeedCalClose()
if([SpeedCalProbe]::Rows.Count -ne $before -or [SpeedCalProbe]::Closes -ne 1){throw 'Shutdown wrote incomplete second or leaked handle'}
[SpeedCalProbe]::InpSpeedCalibrationTicks=$false
[SpeedCalProbe]::Tick(103000,100,0,0,0,$false)
if([SpeedCalProbe]::Rows.Count -ne $before){throw 'Raw stream ignored per-tick setting'}
[SpeedCalProbe]::InpSpeedCalibrationTicks=$true
[SpeedCalProbe]::Tick(103000,100,0,0,0,$false)
[SpeedCalProbe]::Tick(103000,100.1,100,103000,0,$false)
[SpeedCalProbe]::Tick(103250,100,100,103000,0,$true)
$raw=[SpeedCalProbe]::Rows
if($raw.Count -ne $before+4 -or $raw[$before].Length -ne 18 -or $raw[$before+1].Length -ne 18){throw 'Raw rows missing or schema mismatch'}
if($raw[$before+1][16] -ne 'first' -or $raw[$before+2][16] -ne 'same_ms' -or $raw[$before+2][15] -ne ''){throw 'Raw ticks without a calculated speed lost their state'}
if($raw[$before+3][7] -ne 3 -or $raw[$before+3][14] -ne 250 -or $raw[$before+3][15] -ne '0.00000000'){throw 'Valid zero-speed observation missing'}
[SpeedCalProbe]::SpeedCalClose()
if([SpeedCalProbe]::Closes -ne 2){throw 'Raw tick file leaked'}
$ea=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\MambaFx_SR_v9_EA.mq5'))
if(!$ea.Contains('if(has) SpeedCalRecord(v,utcSecond);') -or !$ea.Contains('SpeedCalTick(tk,g_lastPx,g_lastMsc,v,has,utcSecond);') -or !$ea.Contains('SpeedCalClose();')){throw 'Collector not attached to real EA samples/lifecycle'}
Write-Output 'PASS: production calibration defaults OFF, excludes tester, captures full observed seconds and optional raw ticks including first, same-ms, and zero-speed observations.'
