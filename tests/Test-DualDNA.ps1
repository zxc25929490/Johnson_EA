# Exercise the production sender with isolated files. Never write to the MT5 data directory.
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\DualDNA\ReplayRouting.ps1')
$dir=Join-Path ([IO.Path]::GetTempPath()) ('DualDNA-'+[guid]::NewGuid().ToString('N'))
$pulses=Join-Path $dir 'TradingNoteStatus'
$live=Join-Path $dir 'TradingNoteLive'
$null=New-Item -ItemType Directory -Path $pulses,$live
$script:instance=@{Name='US30.cash';Started=[datetime]::UtcNow.AddMinutes(-2)}
function Get-ReplayTester { return $script:instance }
function Assert-Route($ok,$msg){if(!$ok){throw $msg}}
function Set-Fixture($name,$session) {
    [IO.File]::WriteAllText((Join-Path $dir "TN-zone-$name.layout"),"$session-$name|rev|1600|800"+[Environment]::NewLine+'END')
    [IO.File]::WriteAllText((Join-Path $pulses "tester-$name.pulse"),'ready')
    [IO.File]::WriteAllText((Join-Path $pulses "live-$name.pulse"),'ready')
}
try {
    Set-Fixture 'US30.cash' '12345-777'
    Set-Fixture 'US100.cash' '12345-777'
    $us=Get-ReplayTarget $dir 'US30'
    Assert-Route ($us.Name -ceq 'US30.cash' -and $us.Mode -eq 'tester') 'main unavailable'
    foreach($alias in 'NAS100','NAS100.cash','US100','us100.cash','US100.cash'){
        $nas=Get-ReplayTarget $dir $alias
        Assert-Route ($nas.Name -ceq 'US100.cash' -and $nas.Mode -eq 'tester') "failed alias $alias"
    }
    Assert-Route (!(Get-ReplayTarget $dir '..\US30.cash')) 'invalid name'
    Assert-Route (!(Get-ReplayTarget $dir 'US1000')) 'ambiguous prefix'
    Assert-Route (!(Get-ReplayTarget $dir 'NQ1!')) 'futures mapped to CFD'
    $row='longposition|test1|1796000000|1796000060|26828.5|26798.4|26898.4'
    $blocked=$false
    try { Send-ReplaySnapshot $dir $us 'CAPITALCOM:NAS100' @($row) } catch { $blocked=$true }
    Assert-Route ($blocked -and !(Test-Path "$dir\TN-US30.cash.txt")) 'wrong index accepted'
    [IO.File]::SetLastWriteTimeUtc("$pulses\tester-US100.cash.pulse",[datetime]::UtcNow.AddSeconds(-25))
    $nas=Get-ReplayTarget $dir 'NAS100'
    Assert-Route ($nas.Mode -eq 'paused') 'live pulse won over a paused test'
    $a=Send-ReplaySnapshot $dir $nas 'CAPITALCOM:NAS100' @($row)
    $b=Send-ReplaySnapshot $dir $us 'CAPITALCOM:US30' @('rectangle|r|1796000000|1796000060|49000|49002|49002')
    $content=[IO.File]::ReadAllLines("$dir\TN-US100.cash.txt")
    Assert-Route ($content.Count -eq 6 -and $content[0] -ceq 'TN1' -and $content[1] -ceq 'US100.cash' -and $content[2] -ceq $a.id -and $content[3] -eq '1' -and $content[4] -ceq $row -and $content[5] -ceq 'END') 'bad TN1 payload or changed P'
    Assert-Route (!(Get-ChildItem -LiteralPath $live) -and !(Test-Path "$dir\TN-NAS100.txt")) 'leaked to live or wrong symbol'
    Assert-Route (!(Test-Receipt $a)) 'receipt fabricated'
    [IO.File]::WriteAllText($a.path,"TN-ACK1|US30.cash|$($a.id)")
    Assert-Route (!(Test-Receipt $a)) 'wrong symbol ACK'
    [IO.File]::WriteAllText($a.path,"TN-ACK1|US100.cash|$($b.id)")
    Assert-Route (!(Test-Receipt $a)) 'wrong batch ACK'
    [IO.File]::WriteAllText($a.path,"TN-ACK1|US100.cash|$($a.id)")
    Assert-Route ((Test-Receipt $a) -and !(Test-Receipt $b)) 'receipt confusion'
    Set-Fixture 'US100.cash' '12345-999'
    Assert-Route (!(Get-ReplayTarget $dir 'NAS100')) 'foreign session accepted'
    Set-Fixture 'US30.cash' '12345-999'
    $blocked=$false
    try { Send-ReplaySnapshot $dir $nas 'CAPITALCOM:NAS100' @($row) } catch { $blocked=$true }
    Assert-Route $blocked 'tester restarted during transfer'
    $script:instance.Name='US100.cash'
    Assert-Route ((Get-ReplayTarget $dir 'US30').Name -ceq 'US30.cash') 'reversed pair failed'
    [IO.File]::SetLastWriteTimeUtc("$dir\TN-zone-US30.cash.layout",[datetime]::UtcNow.AddDays(-1))
    Assert-Route (!(Get-ReplayTarget $dir 'US30')) 'old layout accepted'
    $script:instance=$null
    Assert-Route (!(Get-ReplayTarget $dir 'US100.cash')) 'no tester but still accepted'
    # Live route: its own button, never a fallback from or to the tester.
    [IO.File]::WriteAllText("$pulses\live-US30.cash.pulse",'ready')
    $lt=Get-LiveTarget $dir 'US30'
    Assert-Route ($lt.Name -ceq 'US30.cash' -and $lt.Mode -eq 'live') 'live target not found'
    Assert-Route ((Get-LiveTarget $dir 'US30.cash').Name -ceq 'US30.cash') 'live exact name'
    Assert-Route (!(Get-LiveTarget $dir '..\US30.cash')) 'live invalid name'
    $testerBefore=[IO.File]::ReadAllText("$dir\TN-US30.cash.txt")
    $liveRow='rectangle|r2|1796000000|1796000060|49100|49102|49102'
    $l=Send-LiveSnapshot $dir $lt 'CAPITALCOM:US30' @($liveRow)
    $sent=[IO.File]::ReadAllLines("$live\TN-US30.cash.txt")
    Assert-Route ($sent.Count -eq 6 -and $sent[1] -ceq 'US30.cash' -and $sent[2] -ceq $l.id -and $sent[4] -ceq $liveRow) 'bad live TN1 payload'
    Assert-Route ($l.mode -eq 'live' -and $l.path -ceq (Join-Path $live 'TN-US30.cash.txt.ack') -and $l.symbol -ceq 'US30.cash') 'bad live batch'
    Assert-Route ([IO.File]::ReadAllText("$dir\TN-US30.cash.txt") -ceq $testerBefore) 'live send touched the tester file'
    Assert-Route (!(Test-Receipt $l)) 'live receipt fabricated'
    [IO.File]::WriteAllText($l.path,"TN-ACK1|US30.cash|$($l.id)")
    Assert-Route (Test-Receipt $l) 'live receipt not accepted'
    $blocked=$false
    try { Send-LiveSnapshot $dir $lt 'CAPITALCOM:NAS100' @($liveRow) } catch { $blocked=$_.Exception.Message -match '不符' }
    Assert-Route $blocked 'live index mismatch accepted'
    # A stale live pulse means no live EA: nothing is written, even with a tester running.
    [IO.File]::SetLastWriteTimeUtc("$pulses\live-US100.cash.pulse",[datetime]::UtcNow.AddSeconds(-30))
    $script:instance=@{Name='US100.cash';Started=[datetime]::UtcNow.AddMinutes(-2)}
    Set-Fixture 'US100.cash' '12345-999'
    [IO.File]::SetLastWriteTimeUtc("$pulses\live-US100.cash.pulse",[datetime]::UtcNow.AddSeconds(-30))
    Assert-Route (!(Get-LiveTarget $dir 'NAS100')) 'stale live pulse accepted'
    $blocked=$false
    try { Send-LiveSnapshot $dir @{Name='US100.cash';Mode='live'} 'CAPITALCOM:NAS100' @($liveRow) } catch { $blocked=$true }
    Assert-Route ($blocked -and !(Test-Path "$live\TN-US100.cash.txt")) 'sent to an offline live EA'
    # The window wires each route to its own button; the tester button never reaches live.
    $ui=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\DualDNA\DualDNA.ps1'))
    $testerClick=[regex]::Match($ui,'(?s)\$send\.Add_Click\(\{.*?\n\}\)').Value
    $liveClick=[regex]::Match($ui,'(?s)\$sendLive\.Add_Click\(\{.*?\n\}\)').Value
    Assert-Route ($ui.Contains("Control Button '送到實盤'")) 'live button missing'
    Assert-Route ($testerClick -and !$testerClick.Contains('Live')) 'tester button reaches live'
    Assert-Route ($liveClick.Contains('Get-LiveTarget') -and $liveClick.Contains('Send-LiveSnapshot') -and !$liveClick.Contains('Get-ReplayTarget') -and !$liveClick.Contains('Send-ReplaySnapshot')) 'live button not on the live route'
    Assert-Route ($ui.Contains('等待實盤 EA 回條 · $name · $($rows.Count) 個圖形') -and $ui.Contains('實盤 EA 已收到') -and $ui.Contains('回測 EA 已收到')) 'route statuses'
    Assert-Route ($ui.Contains('$script:livePending')) 'live batches share the tester queue'
    'PASS DualDNA aliases, reversed pair, running/paused, session isolation, TN1, P, live isolation, ACKs and the explicit live route'
} finally {
    if([IO.Path]::GetDirectoryName($dir).TrimEnd('\') -eq [IO.Path]::GetTempPath().TrimEnd('\') -and [IO.Path]::GetFileName($dir) -match '^DualDNA-[0-9a-f]{32}$'){
        Remove-Item -LiteralPath $dir -Recurse -Force
    }
}
