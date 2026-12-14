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
    'PASS DualDNA aliases, reversed pair, running/paused, session isolation, TN1, P, live isolation and ACKs'
} finally {
    if([IO.Path]::GetDirectoryName($dir).TrimEnd('\') -eq [IO.Path]::GetTempPath().TrimEnd('\') -and [IO.Path]::GetFileName($dir) -match '^DualDNA-[0-9a-f]{32}$'){
        Remove-Item -LiteralPath $dir -Recurse -Force
    }
}
