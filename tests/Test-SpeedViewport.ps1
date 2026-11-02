$root=Join-Path $PSScriptRoot '..'
$style=[IO.File]::ReadAllText((Join-Path $root 'TickSpeedStyle_MT5.mqh'))
$direction=[regex]::Match($style,'(?s)int SpeedTickDirection\(.*?(?=\r?\ncolor SpeedDirectionColor)').Value.Replace('int SpeedTickDirection(', 'public static int SpeedTickDirection(')
$threshold=[regex]::Match($style,'(?s)int SpeedHighlightDirection\(.*?(?=\r?\n#endif)').Value.Replace('int SpeedHighlightDirection(', 'public static int SpeedHighlightDirection(')
Add-Type -TypeDefinition ('public static class SpeedStyleProbe {'+$direction+$threshold+'}')
# Opposite successive ticks inside the same candle must reverse direction immediately.
foreach($case in @(@(102,100,-1,1),@(101,102,1,-1),@(102,101,-1,1),@(102,102,-1,-1))) {
 if([SpeedStyleProbe]::SpeedTickDirection($case[0],$case[1],$case[2]) -ne $case[3]){throw 'Wrong tick direction'}
}
foreach($case in @(@(11,10,1,1),@(11,10,-1,-1),@(10,10,1,0),@(9,10,-1,0),@(0,10,1,0),@(12,10,1,1),@(1,10,1,0))) {
 if([SpeedStyleProbe]::SpeedHighlightDirection($case[0],$case[1],$case[2]) -ne $case[3]){throw 'Threshold state latched or wrong direction'}
}
$indicator=[IO.File]::ReadAllText((Join-Path $root 'TickSpeedCandles.mq5'))
if($indicator.Contains('g_hotBars') -or !$indicator.Contains('SpeedClearPaint();') -or !$indicator.Contains('stamp!=iTime(_Symbol,_Period,0)')){throw 'Historical candle paint regression'}
$panel=[IO.File]::ReadAllText((Join-Path $root 'TradingPanel_MT5.mqh'))
foreach($name in @('PlanOpen','PlanCancel')) {
 $fn=[regex]::Match($panel,"(?s)void $name\(\).*?(?=\r?\n  \})").Value
 if(!$fn){throw "Missing $name"}
 if($fn -match 'CHART_(SCALE|FIXED|SHIFT|PRICE_MIN|PRICE_MAX|AUTOSCROLL|FIRST_VISIBLE_BAR)') {throw "$name changed user viewport"}
}
$ea=[IO.File]::ReadAllText((Join-Path $root 'MambaFx_SR_v9_EA.mq5'))
$update=[regex]::Match($ea,'(?s)void UpdateSpeed\(.*?(?=\r?\n// ---------- DAY)').Value
if($update.Contains('★') -or $update.Contains("C'255,152,0'")){throw 'Old orange/star speed style remains'}
if(!$update.Contains('DoubleToString(v, 2)') -or !$update.Contains('int direction=g_lastDir;')){throw 'Numeric value or candle color source missing'}
Write-Output 'PASS: instant tick reversal, strict threshold with no latch, current-bar-only overlay cleanup, numeric speed preserved, no orange/star, and P open/cancel cannot mutate viewport.'
