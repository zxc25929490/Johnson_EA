$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot '..'
$source=[IO.File]::ReadAllText((Join-Path $root 'TradingNote_MT5.mqh'))
$old=[regex]::Match($source,'string header = "([^"]+)"').Groups[1].Value -split '\\t'
$extra=[regex]::Match($source,'(?s)string TN_V6Header\(\)\s*\{(.*?)\}').Groups[1].Value
$extra=(([regex]::Matches($extra,'"([^"]+)"') | ForEach-Object {$_.Groups[1].Value}) -join '') -split '\\t'
$state=[regex]::Match($source,'FileWriteString\(handle,"(ticket\\t[^"]+)\\t"\+TN_V6Header\(\)').Groups[1].Value -split '\\t'
if($old.Count -ne 95 -or $extra.Count -ne 33 -or $state.Count -ne 72){throw 'Unexpected journal or state schema width'}
if($old[85] -ne 'obtr_profile' -or $extra[2] -ne 'local_state' -or $extra[12] -ne 'sr_boxes' -or $extra[30] -ne 'entry_slippage_pips_adverse_positive'){throw 'Missing DAY, LOCAL, S/R or slippage fields'}
if($source -notmatch 'v\[0\]\s*=\s*"6";' -or !$source.Contains('line+"\t"+t.v6Context+"\t"+t.v6Execution') -or !$source.Contains('if(FileReadString(handle)!="6")')){throw 'v6 writer or reader not connected'}
if(!$source.Contains('t.symbol!=_Symbol || TN_WasExported(t.ticket)') -or !$source.Contains('TN_LoadExportedFile("TradingNote_MT5_ExportedTickets_v5.txt");')){throw 'Symbol isolation or legacy deduplication missing'}

$execution=[regex]::Match($source,'(?s)string TN_ExecutionV6\(.*?(?=\r?\n// the currently selected)').Value
$join=[regex]::Match($source,'(?s)string TN_V6Join\(.*?(?=\r?\nstring TN_ContextV6)').Value
$fields=[regex]::Match([IO.File]::ReadAllText((Join-Path $root 'ManualExecution_MT5.mqh')),'(?s)struct ManualExecution\s*\{(.*?)\};').Groups[1].Value
$fields=[regex]::Replace($fields,'(?m)^\s*(ulong|long|bool|double|string) ', ' public $1 ')
$body=$join+$execution
$body=[regex]::Replace($body,'(?m)^string (TN_\w+)\(','public static string $1(')
$body=$body.Replace('string &values[]','string[] values').Replace('string values[]','string[] values').Replace('ManualExecution &e','ManualExecution e').Replace('(string)e.order','e.order.ToString()')
$shim=@'
using System;
public static class TNV6Probe {
 public class ManualExecution { RECORD }
 const double EMPTY_VALUE=double.MaxValue;
 static int ArraySize(string[] s){return s.Length;}
 static string IntegerToString(long v){return v.ToString();}
 static string TN_Num(double v,int d){return v==EMPTY_VALUE ? "" : v.ToString("F"+d,System.Globalization.CultureInfo.InvariantCulture);}
 public static string Row(bool buy,double fill){
   return TN_ExecutionV6(new ManualExecution{buy=buy,fillPrice=fill,reference=100, distance=5,pipSize=0.5,planSL=95,mode="fill_distance",order=123,finalSL=95,status="example"});
 }
'@
Add-Type -TypeDefinition ($shim.Replace('RECORD',$fields)+$body+'}')
foreach($case in @(@($true,101,'2.0000'),@($false,99,'2.0000'),@($false,101,'-2.0000'),@($true,100,'0.0000'),@($true,0,''))) {
 $row=[TNV6Probe]::Row($case[0],$case[1]) -split "`t"
 if($row.Count -ne 17 -or $row[4] -ne '10.0000' -or $row[11] -ne '123' -or $row[14] -ne $case[2]){throw "Incorrect v6 execution row for $case"}
}
if(([TNV6Probe]::TN_V6Blank(16,'late_unavailable') -split "`t").Count -ne 16){throw 'Missing context changed the TSV width'}
Write-Output 'PASS: v6 journal/state widths (128/106), legacy migration gates, pip size and adverse-positive entry slippage for BUY/SELL including zero/missing.'
