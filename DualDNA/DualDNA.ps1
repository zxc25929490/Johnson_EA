param([switch]$Check,[switch]$TestReceiver,[int]$MonitorParent)
$ErrorActionPreference = 'Stop'
$port = 19228
$utf8 = New-Object Text.UTF8Encoding($false)
function Get-Charts {
    $targets = Invoke-RestMethod "http://127.0.0.1:$port/json/list" -TimeoutSec 3
    @($targets | Where-Object { $_.type -eq 'page' -and $_.url -match '^https://([a-z0-9-]+\.)?tradingview\.com/chart(/|\?)' })
}
function Read-Chart($tab) {
    $uri = [uri]$tab.webSocketDebuggerUrl
    if ($uri.Host -ne '127.0.0.1' -or $uri.Port -ne $port) { throw '圖表連線位址不符' }
    $socket = New-Object Net.WebSockets.ClientWebSocket
    $timeout = New-Object Threading.CancellationTokenSource(8000)
    try {
        $socket.ConnectAsync($uri,$timeout.Token).GetAwaiter().GetResult() | Out-Null
        $expr = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'read-chart.js'))
        $request = @{id=1;method='Runtime.evaluate';params=@{expression=$expr;returnByValue=$true}} | ConvertTo-Json -Depth 4 -Compress
        $data = [ArraySegment[byte]]::new($utf8.GetBytes($request))
        $socket.SendAsync($data,'Text',$true,$timeout.Token).GetAwaiter().GetResult() | Out-Null
        $buffer = [byte[]]::new(8192)
        do {
            $stream = New-Object IO.MemoryStream
            try {
                do {
                    $part = $socket.ReceiveAsync([ArraySegment[byte]]::new($buffer),$timeout.Token).GetAwaiter().GetResult()
                    if ($part.MessageType -eq 'Close') { throw '圖表連線已關閉' }
                    $stream.Write($buffer,0,$part.Count)
                } until ($part.EndOfMessage)
                $reply = $utf8.GetString($stream.ToArray()) | ConvertFrom-Json
            } finally { $stream.Dispose() }
        } until ($reply.id -eq 1)
        if ($reply.result.exceptionDetails) { throw $reply.result.exceptionDetails.exception.description }
        $result = $reply.result.result.value
        if (!$result.symbol -or $null -eq $result.rows) { throw '無法取得商品與圖形' }
        return $result
    } finally { $socket.Dispose(); $timeout.Dispose() }
}
function Write-Snapshot($dir,$name,$rows) {
    [IO.Directory]::CreateDirectory($dir) | Out-Null
    $id=[guid]::NewGuid().ToString()
    $tmp=Join-Path $dir "$id.tmp"
    $dest=Join-Path $dir "TN-$name.txt"
    try {
        $lines=@('TN1',$name,$id,[string]$rows.Count)+$rows+@('END')
        [IO.File]::WriteAllLines($tmp,[string[]]$lines,$utf8)
        if ([IO.File]::Exists($dest)) { [IO.File]::Replace($tmp,$dest,"$tmp.bak") }
        else { [IO.File]::Move($tmp,$dest) }
        return $id
    } finally { foreach ($path in $tmp,"$tmp.bak") { if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) } } }
}
function Test-Receipt($batch) {
    try { return [IO.File]::ReadAllText($batch.path) -ceq ("TN-ACK1|"+$batch.symbol+"|"+$batch.id) }
    catch [IO.IOException] { return $false }
}
if ($MonitorParent) {
    while(Get-Process -Id $MonitorParent -ErrorAction SilentlyContinue){
        try{
            $tabId=[IO.File]::ReadAllText("$env:TEMP\tn-chart-$MonitorParent.id")
            $tab=Get-Charts | Where-Object {$_.id -eq $tabId} | Select-Object -First 1
            if($tab){
                $r=Read-Chart $tab
                $probe=@{time=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds();tab=$tabId;symbol=$r.symbol}|ConvertTo-Json -Compress
                [IO.File]::WriteAllText("$env:TEMP\tn-probe-$MonitorParent.json",$probe,$utf8)
            }
        }catch{}
        Start-Sleep -Seconds 2
    }
    return
}
if ($Check) {
    foreach ($tab in Get-Charts) { Read-Chart $tab }
    return
}
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -Path (Join-Path $PSScriptRoot 'TransferView.cs') -ReferencedAssemblies System.Windows.Forms,System.Drawing
try { [void][WindowTheme]::SetThreadDpiAwarenessContext([IntPtr](-4)) } catch {}
[Windows.Forms.Application]::EnableVisualStyles()
$form = [RelayWindow]::new()
$form.Text = 'TradingView → MT5 回測'
$form.Font=[RelayFonts]::Face(10,$false)
$form.AutoScaleDimensions=[Drawing.SizeF]::new(96,96)
$form.AutoScaleMode='Dpi'
$form.BackColor=[Drawing.Color]::FromArgb(29,30,33)
$form.ForeColor=[Drawing.Color]::FromArgb(232,233,237)
$form.ClientSize = [Drawing.Size]::new(740,422)
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
function Control($kind,$caption,$x,$y,$w,$h) {
    if($kind -eq 'Button'){ $item=[MacButton]::new() }else{ $item = New-Object "Windows.Forms.$kind" }
    if($kind -eq 'Label'){$item.BackColor=[Drawing.Color]::Transparent}
    $item.Text=$caption
    $item.SetBounds($x,$y,$w,$h)
    $form.Controls.Add($item)
    return $item
}
$null = Control Label 'TradingView 圖表' 28 248 200 22
$tabs = Control ComboBox '' 28 274 512 30
$tabs.DropDownStyle='DropDownList'
$refresh = Control Button '連線 / 重新整理' 552 271 160 35
$null = Control Label 'MT5 商品（含券商後綴）' 28 329 370 22
$symbol = Control TextBox '' 28 357 280 29
$send = Control Button '傳送' 522 350 190 40
$route = Control Label '偵測接收端中' 323 360 192 26
$status = Control Label '' 16 9 708 44

$send.Primary=$true; $send.Enabled=$false
foreach($field in $tabs,$symbol){$field.BackColor=[Drawing.Color]::FromArgb(46,47,51);$field.ForeColor=[Drawing.Color]::WhiteSmoke}
$tabs.FlatStyle='Flat'
$symbol.BorderStyle='FixedSingle'
$symbol.Font=[RelayFonts]::Face(12,$true)
$rule=Control Panel '' 28 232 684 1
$rule.BackColor=[Drawing.Color]::FromArgb(63,64,68)
$view=[TransferView]::new()
$view.SetBounds(0,55,740,182)
$form.Controls.Add($view)
$status.TextAlign='MiddleCenter'
$status.BackColor=[Drawing.Color]::Transparent
$status.ForeColor=[Drawing.Color]::White
$status.Font=[RelayFonts]::Face(12,$true)
$form.Text='TradingNote · DNA 傳送台  |  雙圖回測'
$script:lastMode='tester'
$script:pending=$null
function Get-TestSymbol {
    $names=@(Get-Process metatester64 -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.MainWindowTitle -match '(?:TradingNoteDrawings|MambaFx_SR_v9_EA) on ([^,]+),') { $matches[1] }
    } | Sort-Object -Unique)
    if ($names.Count -eq 1) { return $names[0] }
}
function Refresh-Tabs {
    $tabs.Items.Clear()
    try { $list = @(Get-Charts) } catch {
        if (Get-Process TradingView -ErrorAction SilentlyContinue) {
            throw '請儲存圖表並完整結束 TradingView，再按「連線 / 重新整理」由小工具開啟。'
        }
        $exe = Join-Path (Get-AppxPackage TradingView.Desktop).InstallLocation 'TradingView.exe'
        Start-Process $exe -ArgumentList '--remote-debugging-address=127.0.0.1','--remote-debugging-port=19228' -WindowStyle Normal
        $status.Text='TradingView 啟動中，圖表載入後請按重新整理。'
        return
    }
    foreach ($tab in $list) { [void]$tabs.Items.Add($tab) }
    if ($tabs.Items.Count) { $tabs.SelectedIndex=0; $status.Text='請確認圖表與 MT5 商品，再按送出。' }
    else { $status.Text='請開啟 TradingView 商品圖表，再按重新整理。' }
}
$tabs.DisplayMember='title'
$tabs.Add_SelectedIndexChanged({
    $symbol.Clear()
    [IO.File]::WriteAllText("$env:TEMP\tn-chart-$PID.id",[string]$tabs.SelectedItem.id)
    try {
        $script:selectedSource=(Read-Chart $tabs.SelectedItem).symbol
                $baseSymbol=($script:selectedSource -split ':')[-1]
        $tested=Get-TestSymbol
        $symbol.Text=$baseSymbol
        # Use the exact FTMO instrument only when its local EA journal confirms that mapping.
        if($script:selectedSource -in 'CAPITALCOM:NAS100','CAPITALCOM:US30'){
            $terminal=Get-Process terminal64 -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -match 'FTMO' -and $_.Path -eq "$env:ProgramFiles\MetaTrader 5\terminal64.exe" }
            if($terminal){
                $symbol.Text=if($baseSymbol -eq 'NAS100'){'US100.cash'}else{'US30.cash'}
            }
        }
        if ($tested -and $tested.StartsWith($baseSymbol,[StringComparison]::OrdinalIgnoreCase)) { $symbol.Text=$tested }
    }
    catch { $status.Text=$_.Exception.Message }
})
$refresh.Add_Click({try { Refresh-Tabs } catch { $status.Text=$_.Exception.Message }})
function Send-Drawings {
    try {
        if (!$tabs.SelectedItem) { throw '請先選擇商品圖表。' }
        $name=$symbol.Text.Trim()
        if ($name -notmatch '^[a-zA-Z0-9_.#-]+$') { throw '請填入 MT5 商品名稱。' }
        $chart=Read-Chart $tabs.SelectedItem
        $base=($chart.symbol -split ':')[-1]
        if(($base -in 'US100','NAS100' -and $name -match '^US30') -or ($base -eq 'US30' -and $name -match '^(US100|NAS100)')){throw '來源和目的商品不符，請重新選擇圖表。'}
        if ($script:selectedSource -ne $chart.symbol) {
            if ([Windows.Forms.MessageBox]::Show("確認將 $($chart.symbol) 送到 $name？",'商品對應','YesNo') -ne 'Yes') { return }
        }
        $rows=@($chart.rows)
        if (!$rows.Count -and [Windows.Forms.MessageBox]::Show('圖表沒有區域或部位，清除先前匯入的圖形？','空白圖表','YesNo') -ne 'Yes') { return }
        $dir=Join-Path $env:APPDATA 'MetaQuotes\Terminal\Common\Files'
        if ((Receiver $name) -ne 'tester'){throw '回測已暫停或離線'}
        $batchId=Write-Snapshot $dir $name $rows
        $script:lastMode='tester'
        $script:pending=@{path=(Join-Path $dir "TN-$name.txt.ack");symbol=$name;id=$batchId;start=[datetime]::UtcNow;mode=$script:lastMode}
        $send.Enabled=$refresh.Enabled=$tabs.Enabled=$symbol.Enabled=$false
        $view.SendBatch()
        $script:selectedSource=$chart.symbol
        $destination="雙圖回測"
        $status.Text="等待 EA 回條 · $destination · $name · $($rows.Count) 個圖形"
    } catch { $status.Text=$_.Exception.Message }
}
function Receiver($name){
    if($name -notmatch '^[a-zA-Z0-9_.#-]+$'){return}
    $root=Join-Path $env:APPDATA 'MetaQuotes\Terminal\Common\Files\TradingNoteStatus'
    $primary=Get-TestSymbol
    if(!$primary){return}
    try{
        $dir=Split-Path $root
        $a=[IO.File]::ReadLines((Join-Path $dir "TN-zone-$primary.layout")) | Select-Object -First 1
        $b=[IO.File]::ReadLines((Join-Path $dir "TN-zone-$name.layout")) | Select-Object -First 1
        $key=($a -split '\|')[0]
        if(!$key.EndsWith("-$primary")){return}
        if(($b -split '\|')[0] -cne ($key.Substring(0,$key.Length-$primary.Length)+$name)){return}
        $f=Get-Item -LiteralPath (Join-Path $root "tester-$name.pulse") -ErrorAction Stop
        if(([datetime]::UtcNow-$f.LastWriteTimeUtc).TotalSeconds -lt 8){return 'tester'}
        return 'paused'
    }catch{return}
}
$send.Add_Click({
    $mode=Receiver $symbol.Text.Trim()
    if($view.TvOnline -and $mode -eq 'tester'){Send-Drawings}
    else{$status.Text='尚未偵測到這個商品的 EA，請確認圖表與商品名稱。'}
})
$poll=New-Object Windows.Forms.Timer
$poll.Interval=350
$poll.Add_Tick({
    try{
        $probe=[IO.File]::ReadAllText("$env:TEMP\tn-probe-$PID.json")|ConvertFrom-Json
        $view.TvOnline=($null -ne $tabs.SelectedItem -and $probe.tab -eq $tabs.SelectedItem.id -and $probe.symbol -eq $script:selectedSource -and !!$probe.symbol -and ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()-$probe.time) -lt 12000)
    }catch{$view.TvOnline=$false}
    $name=$symbol.Text.Trim()
    $mode=Receiver $name
    $view.EaOnline=$mode -eq 'tester'
    $route.Text=switch([string]$mode){'tester'{'接收端 · 回測圖表'} 'paused'{'回測圖表 · 等待心跳'}  default{'等待 MT5 接收端'}}
    $b=$script:pending
    if(!$b){$send.Enabled=$view.TvOnline -and $view.EaOnline;return}
    if(Test-Receipt $b){
        $status.Text="✓ EA 已收到 · $($b.symbol)"
        $view.Confirm()
        $script:pending=$null
    }elseif(([datetime]::UtcNow-$b.start).TotalSeconds -ge 15){
        $status.Text="尚未收到回條 · $($b.symbol)（仍在等待，可重新送出）"
    }else{return}
    $refresh.Enabled=$tabs.Enabled=$symbol.Enabled=$true
    $send.Enabled=$view.TvOnline -and $view.EaOnline
})
$poll.Start()
$form.Add_Shown({
    $dark=1;try{[void][WindowTheme]::DwmSetWindowAttribute($form.Handle,20,[ref]$dark,4)}catch{}
    Start-Process powershell.exe -WindowStyle Hidden -ArgumentList ('-NoProfile -WindowStyle Hidden -File "'+$PSCommandPath+'" -MonitorParent '+$PID)
    try { Refresh-Tabs } catch { $status.Text=$_.Exception.Message }})
Add-Type -Path (Join-Path $PSScriptRoot 'ZoneHandles.cs') -ReferencedAssemblies System.Windows.Forms,System.Drawing
$common=Join-Path $env:APPDATA 'MetaQuotes\Terminal\Common\Files'
$zoneHandles=[ZoneHandles]::new($common,$false)
$peerHandles=[ZoneHandles]::new($common,$true)
try {
    if($TestReceiver){
        foreach($s in 'US30.cash','US100.cash','XAUUSD'){Write-Output "$s $(Receiver $s)"}
        return
    }
    [void]$form.ShowDialog()
} finally { $zoneHandles.Dispose(); $peerHandles.Dispose() }
