# Johnson EA 雙圖回測

1. 在 MT5 策略測試器選 Johnson_EA 內的 MambaFx_SR_v9_EA、US30.cash、M5、真實 Tick，勾選視覺化。
2. 啟用 InpBacktestMode、InpTVDrawings。InpReplayPeer 填 US100.cash。留空 InpReplayPeer 可回復單圖。
3. 按開始。圖表可用區域至少要有 800 × 270 像素。左右標題是各自的商品及共用 K 棒時間，無行情時保留空格。
4. 開啟 Johnson_EA 內的 DualDNA.cmd，確認標題有「雙圖回測」。選擇 TradingView 圖表，確認 NAS100 對應 US100.cash、US30 對應 US30.cash。兩張圖必須屬於同一次視覺化回測。此傳送台只寫入本機測試器，不會切換到一般圖表。
5. 開始播放讓兩張圖完成初始化。暫停時可按「暫存至回測」，恢復同一場回測後 EA 才會讀取。兩邊可分開傳送，請確認各商品出現「回測 EA 已收到」。若重新開始另一場測試，請重新傳送，或按該商品的 TV 讀取上次存檔。
6. 每次傳送取代該商品先前匯入的整批圖形。TV 後的數字是收到的圖形數。單獨傳送矩形時不會強制改變縱軸。時間偏移請按回測日期設定 InpTVUtcOffsetMinutes。

## 雙圖 P 拖曳

保持 DualDNA.cmd 開啟，可最小化傳送台。程式只在本機的 MambaFx_SR_v9_EA 視覺化測試器位於前景時接收滑鼠。更新後若原本已有開啟的雙圖傳送台，請關閉舊版並重開一次。操作時讓回測保持播放，EA 收到行情才會重繪。暫停時看不到即時更新，請先恢復播放。

- 按各圖 TV 讀回上次傳送的資料，會覆蓋該商品目前的調整。雙擊左上角商品名稱可顯示或收起 P，沒有匯入時使用預設多空規劃。
- 拖白線調整進場，拖橘線調整 SL，拖淺綠線調整 TP。拖紅色或綠色填色區中間可上下平移同方向整組 P，保留停損和停利距離。兩商品和多空方向分開處理。點選後黃字與粗框標示使用中的規劃。
- 自訂或匯入的 TP 保持固定，預設 TP 會隨進場與 SL 依風報比重算。拖過對向價位的無效調整不會套用。左下角顯示停損距離與風險預估手數。編輯只影響回測預覽，不會下單、改倉或回寫 TradingView。
- P 與 TradingNote 矩形重疊時優先拖 P。按住 Shift 再拖可改動下層的矩形。

## 雙圖 B / S 市價單

- 更新後重新啟動視覺化回測與 DualDNA.cmd，傳送台只開一份。開啟 InpKeys、InpBacktestMode 和 InpTVDrawings。讓測試器在前景播放，滑鼠移到該商品的 K 棒區，按 B 買或 S 賣。放開按鍵後才能下下一單。暫停時請勿按鍵。
- 必須展開對應商品和方向的 P。進場採當前市價，SL 採 P 的橘線。1R 是成交價與原始 SL 的距離。P 畫面上的自訂 TP 僅供預覽，實際 TP 使用 InpPTP 開啟時的 InpTP3_R 或關閉時的 InpManRR。
- 左圖使用 InpBacktestLots，右圖使用 InpPeerLots。保本依 InpBE、InpBE_R、InpBE_Off，分批依 InpTP1_R、InpTP1_Frac、InpTP2_R、InpTP2_Frac 及最終 TP。手數依各商品間距向下取整，已進場的單不會隨後續 P 拖曳而改變。
- 缺少對應 P、SL 不合法、過期指令或淨額帳戶已有同商品持倉時不加單。右圖管理隨主圖收到行情時執行。

## 同步與縮放

每個商品只保留 TV、−、＋ 三顆按鈕。任一圖的 − / ＋ 都會同步縮放兩圖的 K 棒。雙擊 Zoom 文字可單獨切換該圖的價格範圍，在只顯示 K 棒範圍和完整納入 P 之間切換。P 在視窗外時可用此方式找回。

## 維護

MetaEditor 對同一路徑只載入一次。修改 ChartState、ZoneEngine、DayEngine、DayRows、ChartBars、obtr_local 或 tests/ReplayPeer.template 後，在專案目錄跑 ./tests/Test-ReplayPeer.ps1 -Write 更新 ReplayPeer_MT5.mqh，再編譯主 EA。沒有 -Write 時只做比對。
