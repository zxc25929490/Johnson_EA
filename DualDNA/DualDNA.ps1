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
. (Join-Path $PSScriptRoot 'ReplayRouting.ps1')
$common=Join-Path $env:APPDATA 'MetaQuotes\Terminal\Common\Files'
if($TestReceiver){
    foreach($s in 'US30.cash','NAS100','US100.cash','XAUUSD'){
        $target=Get-ReplayTarget $common $s
        Write-Output "$s -> $($target.Name) $($target.Mode)"
    }
    return
}
# Only one set of tester key handlers should be attached to this desktop.
$created=$false
$listener=[Threading.Mutex]::new($true,'Local\JohnsonEA.DualDNA.ReplayKeys',[ref]$created)
if(!$created){$listener.Dispose();return}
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
$form.ClientSize = [Drawing.Size]::new(740,470)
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
# Live has its own button and queue; neither route falls back to the other.
$sendLive = Control Button '送到實盤' 522 400 190 40
$liveRoute = Control Label '偵測實盤 EA 中' 323 410 192 26
$status = Control Label '' 16 9 708 44

$send.Primary=$true; $send.Enabled=$false
$sendLive.Enabled=$false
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
$form.Text='TradingNote · DNA 傳送台  |  雙圖回測 B/S · 實盤'
$script:pending=@{}
$script:livePending=@{}
function Select-ReplayChart([string]$source){
    $script:selectedSource=$source
    $baseSymbol=($source -split ':')[-1]
    $target=Get-ReplayTarget $common $baseSymbol
    $symbol.Text=if($target){$target.Name}else{$baseSymbol}
    $status.Text="請確認 $source → $($symbol.Text) 再傳送。"
}
function Refresh-Tabs {
    $tabs.Items.Clear()
    $symbol.Clear(); $view.TvOnline=$false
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
    $view.TvOnline=$false
    $script:selectedSource=$null
    if(!$tabs.SelectedItem){return}
    [IO.File]::WriteAllText("$env:TEMP\tn-chart-$PID.id",[string]$tabs.SelectedItem.id)
    try { Select-ReplayChart (Read-Chart $tabs.SelectedItem).symbol }
    catch { $status.Text=$_.Exception.Message }
})
$refresh.Add_Click({try { Refresh-Tabs } catch { $status.Text=$_.Exception.Message }})
$send.Add_Click({
    try {
        if(!$tabs.SelectedItem -or !$view.TvOnline){throw '請先選擇商品圖表。'}
        $target=Get-ReplayTarget $common $symbol.Text.Trim()
        if(!$target){throw '找不到同一場雙圖回測，請確認已開始播放。'}
        $name=$target.Name
        if($script:pending.ContainsKey($name)){throw "$name 正在等待 EA 回條。"}
        $chart=Read-Chart $tabs.SelectedItem
        if($script:selectedSource -ne $chart.symbol){
            Select-ReplayChart $chart.symbol
            throw 'TradingView 商品已切換，請確認新商品後再傳送。'
        }
        $rows=@($chart.rows)
        if(!$rows.Count -and [Windows.Forms.MessageBox]::Show("圖表沒有區域或部位，清除 $name 先前匯入的圖形？",'空白圖表','YesNo') -ne 'Yes'){return}
        $batch=Send-ReplaySnapshot $common $target $chart.symbol $rows
        $script:pending[$name]=$batch
        $symbol.Text=$name
        $send.Enabled=$false
        $view.SendBatch()
        $status.Text=if($batch.mode -eq 'paused'){"$name 已暫存，恢復回測播放後等待 EA 回條。"}else{"等待回測 EA 回條 · $name · $($rows.Count) 個圖形"}
    } catch { $status.Text=$_.Exception.Message }
})
$sendLive.Add_Click({
    try {
        if(!$tabs.SelectedItem -or !$view.TvOnline){throw '請先選擇商品圖表。'}
        $target=Get-LiveTarget $common $symbol.Text.Trim()
        if(!$target){throw '找不到實盤 EA，請確認實盤圖表已載入 EA 並開啟 TV 圖形。'}
        $name=$target.Name
        if($script:livePending.ContainsKey($name)){throw "$name 正在等待實盤 EA 回條。"}
        $chart=Read-Chart $tabs.SelectedItem
        if($script:selectedSource -ne $chart.symbol){
            Select-ReplayChart $chart.symbol
            throw 'TradingView 商品已切換，請確認新商品後再傳送。'
        }
        $rows=@($chart.rows)
        if(!$rows.Count -and [Windows.Forms.MessageBox]::Show("圖表沒有區域或部位，清除實盤 $name 先前匯入的圖形？",'空白圖表','YesNo') -ne 'Yes'){return}
        $batch=Send-LiveSnapshot $common $target $chart.symbol $rows
        $script:livePending[$name]=$batch
        $sendLive.Enabled=$false
        $status.Text="等待實盤 EA 回條 · $name · $($rows.Count) 個圖形"
    } catch { $status.Text=$_.Exception.Message }
})
$poll=New-Object Windows.Forms.Timer
$poll.Interval=350
$poll.Add_Tick({
    try{
        $probe=[IO.File]::ReadAllText("$env:TEMP\tn-probe-$PID.json")|ConvertFrom-Json
        $view.TvOnline=($null -ne $tabs.SelectedItem -and $probe.tab -eq $tabs.SelectedItem.id -and !!$probe.symbol -and ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()-$probe.time) -lt 12000)
        if($view.TvOnline -and $probe.symbol -ne $script:selectedSource){Select-ReplayChart $probe.symbol}
    }catch{$view.TvOnline=$false}
    $target=Get-ReplayTarget $common $symbol.Text.Trim()
    if($target -and !$symbol.Focused -and $symbol.Text -cne $target.Name){$symbol.Text=$target.Name}
    $view.EaOnline=$target.Mode -eq 'tester'
    $route.Text=switch([string]$target.Mode){'tester'{'接收端 · 回測圖表'} 'paused'{'回測暫停 · 可暫存'} default{'等待雙圖回測'}}
    foreach($name in @($script:pending.Keys)){
        $batch=$script:pending[$name]
        if(Test-Receipt $batch){
            $status.Text="✓ 回測 EA 已收到 · $name"
            $view.Confirm()
            $script:pending.Remove($name)
            continue
        }
        $current=Get-ReplayTarget $common $name
        if($current -and $current.Session -cne $batch.session){
            $status.Text="回測已切換，$name 未確認收到，請重新傳送。"
            $script:pending.Remove($name)
        }elseif($current.Mode -eq 'paused'){
            $batch.start=[datetime]::UtcNow
        }elseif(([datetime]::UtcNow-$batch.start).TotalSeconds -ge 15){
            $status.Text="尚未收到回測 EA 回條 · $name，請確認播放後重送。"
            $script:pending.Remove($name)
        }
    }
    foreach($name in @($script:livePending.Keys)){
        $batch=$script:livePending[$name]
        if(Test-Receipt $batch){
            $status.Text="✓ 實盤 EA 已收到 · $name"
            $script:livePending.Remove($name)
        }elseif(([datetime]::UtcNow-$batch.start).TotalSeconds -ge 15){
            $status.Text="尚未收到實盤 EA 回條 · $name，請確認 EA 已開啟 TV 圖形後重送。"
            $script:livePending.Remove($name)
        }
    }
    $liveTarget=Get-LiveTarget $common $symbol.Text.Trim()
    $liveWaiting=$liveTarget -and $script:livePending.ContainsKey($liveTarget.Name)
    $sendLive.Enabled=$view.TvOnline -and $liveTarget -and !$liveWaiting
    $sendLive.Text=if($liveWaiting){'等待實盤回條'}else{'送到實盤'}
    $liveRoute.Text=if($liveTarget){"實盤 EA · $($liveTarget.Name)"}else{'實盤 EA 離線'}
    $waiting=$target -and $script:pending.ContainsKey($target.Name)
    $send.Enabled=$view.TvOnline -and $target -and !$waiting
    $send.Text=if($waiting){'等待 EA 回條'}elseif($target.Mode -eq 'paused'){'暫存至回測'}else{'傳送'}
})
$poll.Start()
$form.Add_Shown({
    $dark=1;try{[void][WindowTheme]::DwmSetWindowAttribute($form.Handle,20,[ref]$dark,4)}catch{}
    Start-Process powershell.exe -WindowStyle Hidden -ArgumentList ('-NoProfile -WindowStyle Hidden -File "'+$PSCommandPath+'" -MonitorParent '+$PID)
    try { Refresh-Tabs } catch { $status.Text=$_.Exception.Message }})
Add-Type -Path (Join-Path $PSScriptRoot 'ZoneHandles.cs') -ReferencedAssemblies System.Windows.Forms,System.Drawing
$zoneHandles=[ZoneHandles]::new($common,$false)
$peerHandles=[ZoneHandles]::new($common,$true)
try {
    [void]$form.ShowDialog()
} finally { $zoneHandles.Dispose(); $peerHandles.Dispose(); $listener.ReleaseMutex(); $listener.Dispose() }
