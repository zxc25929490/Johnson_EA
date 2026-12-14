# Johnson EA 雙圖回測

1. 在 MT5 策略測試器選 Johnson_EA 內的 MambaFx_SR_v9_EA、US30.cash、M5、真實 Tick，勾選視覺化。
2. 啟用 InpBacktestMode、InpTVDrawings。InpReplayPeer 填 US100.cash。留空 InpReplayPeer 可回復單圖。
3. 按開始。圖表可用區域至少要有 800 × 270 像素。左右標題是各自的商品及共用 K 棒時間，無行情時保留空格。
4. 開啟 Johnson_EA 內的 DualDNA.cmd，選 TradingView 圖表，確認目的商品和「接收端 · 回測圖表」再傳送。傳送時保持播放，暫停後測試器不處理檔案。重啟後可用 TV 讀取該商品上次傳送的檔案。只有本機測試器可用。
5. 每次傳送取代該商品先前匯入的整批圖形。TV 後的數字是收到的圖形數。單獨傳送矩形時不會強制改變縱軸。時間偏移請按回測日期設定 InpTVUtcOffsetMinutes。

## 雙圖 P 拖曳

保持 DualDNA.cmd 開啟，可最小化傳送台。程式只在本機的 MambaFx_SR_v9_EA 視覺化測試器位於前景時接收滑鼠。更新後若原本已有開啟的雙圖傳送台，請關閉舊版並重開一次。操作時讓回測保持播放，EA 收到行情才會重繪。暫停時看不到即時更新，請先恢復播放。

- 按各圖 TV 讀回上次傳送的資料，會覆蓋該商品目前的調整。雙擊左上角商品名稱可顯示或收起 P，沒有匯入時使用預設多空規劃。
- 拖白線調整進場，拖橘線調整 SL，拖淺綠線調整 TP。拖紅色或綠色填色區中間可上下平移同方向整組 P，保留停損和停利距離。兩商品和多空方向分開處理。點選後黃字與粗框標示使用中的規劃。
- 自訂或匯入的 TP 保持固定，預設 TP 會隨進場與 SL 依風報比重算。拖過對向價位的無效調整不會套用。左下角顯示停損距離與風險預估手數。編輯只影響回測預覽，不會下單、改倉或回寫 TradingView。
- P 與 TradingNote 矩形重疊時優先拖 P。按住 Shift 再拖可改動下層的矩形。

## 同步與縮放

每個商品只保留 TV、−、＋ 三顆按鈕。任一圖的 − / ＋ 都會同步縮放兩圖的 K 棒。雙擊 Zoom 文字可單獨切換該圖的價格範圍，在只顯示 K 棒範圍和完整納入 P 之間切換。P 在視窗外時可用此方式找回。

## 維護

MetaEditor 對同一路徑只載入一次。修改 ChartState、ZoneEngine、DayEngine、DayRows、ChartBars、obtr_local 或 tests/ReplayPeer.template 後，在專案目錄跑 ./tests/Test-ReplayPeer.ps1 -Write 更新 ReplayPeer_MT5.mqh，再編譯主 EA。沒有 -Write 時只做比對。
