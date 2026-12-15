# Match the two layout headers produced by a single visual tester, even while it is paused.
function Get-ReplayTester {
    $active=@(foreach($p in Get-Process metatester64 -ErrorAction SilentlyContinue){
        try {
            if($p.MainWindowTitle -match 'MambaFx_SR_v9_EA on ([a-zA-Z0-9_.#-]+),'){
                @{Name=$matches[1];Started=$p.StartTime.ToUniversalTime()}
            }
        } catch { continue } finally { $p.Dispose() }
    })
    if($active.Count -eq 1){return $active[0]}
}
function Get-ReplayIndex($name) {
    switch -Regex ($name) {
        '^(NAS100|US100)(\.cash)?$' {return 'US100'}
        '^US30(\.cash)?$' {return 'US30'}
    }
}
function Get-ReplayTarget($dir,[string]$name) {
    if($name -notmatch '^[a-zA-Z0-9_.#-]+$'){return}
    $tester=Get-ReplayTester
    if(!$tester){return}
    $primary=$tester.Name
    try {
        $path=Join-Path $dir "TN-zone-$primary.layout"
        if([IO.File]::GetLastWriteTimeUtc($path) -lt $tester.Started){return}
        $key=([IO.File]::ReadAllLines($path)[0] -split '\|')[0]
        if(!$key.EndsWith("-$primary",[StringComparison]::Ordinal)){return}
        $session=$key.Substring(0,$key.Length-$primary.Length-1)
        if($session -notmatch '^\d+-\d+$'){return}
        $index=Get-ReplayIndex $name
        $names=@($name)
        if($index){$names=@("$index.cash",$name) | Select-Object -Unique}
        foreach($targetName in $names) {
            $path=Join-Path $dir "TN-zone-$targetName.layout"
            if([IO.File]::GetLastWriteTimeUtc($path) -lt $tester.Started){continue}
            $header=([IO.File]::ReadAllLines($path)[0] -split '\|')[0]
            if($header -cne "$session-$targetName"){continue}
            $pulse=[IO.File]::GetLastWriteTimeUtc((Join-Path $dir "TradingNoteStatus\tester-$targetName.pulse"))
            if($pulse -lt $tester.Started){continue}
            $mode=if(([datetime]::UtcNow-$pulse).TotalSeconds -lt 8){'tester'}else{'paused'}
            return @{Name=$targetName;Mode=$mode;Session=$session}
        }
    } catch [IO.IOException] {return}
}
function Send-ReplaySnapshot($dir,$target,$source,$rows) {
    $current=Get-ReplayTarget $dir $target.Name
    if(!$current -or $target.Session -cne $current.Session -or $target.Name -cne $current.Name){
        throw '回測已切換或離線，請重新確認商品。'
    }
    $name=$current.Name
    $index=Get-ReplayIndex (($source -split ':')[-1])
    if($index -and $index -ne (Get-ReplayIndex $name)){throw '來源和目的商品不符，請重新選擇圖表。'}
    $id=Write-Snapshot $dir $name $rows
    return @{path=(Join-Path $dir "TN-$name.txt.ack");symbol=$name;id=$id;start=[datetime]::UtcNow;session=$current.Session;mode=$current.Mode}
}
# The live EA reads Common\Files\TradingNoteLive\TN-<symbol>.txt and beats live-<symbol>.pulse every few seconds.
# Live is its own button: a missing tester never falls back to live, and a missing live EA never falls back to the tester.
function Get-LiveTarget($dir,[string]$name) {
    if($name -notmatch '^[a-zA-Z0-9_.#-]+$'){return}
    $index=Get-ReplayIndex $name
    $names=@($name)
    if($index){$names=@("$index.cash",$name) | Select-Object -Unique}
    foreach($targetName in $names) {
        try { $pulse=[IO.File]::GetLastWriteTimeUtc((Join-Path $dir "TradingNoteStatus\live-$targetName.pulse")) }
        catch [IO.IOException] { continue }
        if(([datetime]::UtcNow-$pulse).TotalSeconds -lt 8){return @{Name=$targetName;Mode='live'}}
    }
}
function Send-LiveSnapshot($dir,$target,$source,$rows) {
    $current=Get-LiveTarget $dir $target.Name
    if(!$current -or $target.Name -cne $current.Name){throw '實盤 EA 離線，請確認圖表已開啟並載入 EA。'}
    $name=$current.Name
    $index=Get-ReplayIndex (($source -split ':')[-1])
    if($index -and $index -ne (Get-ReplayIndex $name)){throw '來源和目的商品不符，請重新選擇圖表。'}
    $liveDir=Join-Path $dir 'TradingNoteLive'
    $id=Write-Snapshot $liveDir $name $rows
    return @{path=(Join-Path $liveDir "TN-$name.txt.ack");symbol=$name;id=$id;start=[datetime]::UtcNow;mode='live'}
}
function Write-Snapshot($dir,$name,$rows) {
    [IO.Directory]::CreateDirectory($dir) | Out-Null
    $id=[guid]::NewGuid().ToString()
    $tmp=Join-Path $dir "$id.tmp"
    $dest=Join-Path $dir "TN-$name.txt"
    try {
        $lines=@('TN1',$name,$id,[string]$rows.Count)+$rows+@('END')
        [IO.File]::WriteAllLines($tmp,[string[]]$lines,[Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($dest)) { [IO.File]::Replace($tmp,$dest,"$tmp.bak") }
        else { [IO.File]::Move($tmp,$dest) }
        return $id
    } finally { foreach ($path in $tmp,"$tmp.bak") { if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) } } }
}
function Test-Receipt($batch) {
    try { return [IO.File]::ReadAllText($batch.path) -ceq ("TN-ACK1|"+$batch.symbol+"|"+$batch.id) }
    catch [IO.IOException] { return $false }
}
