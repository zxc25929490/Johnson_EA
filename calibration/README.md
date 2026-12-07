# CAPITALCOM Tick pts/s 閥值校準

目標是找出 MT5 的超標判斷最接近 TradingView **10 pts/s** 的閥值，US30 與 NAS100 各自校準。
這不是固定倍率換算，也不會讓兩家報價逐筆相等。目前沒有實測配對資料，尚無建議閥值。

## 即時錄製

1. 先同步電腦時間。兩邊必須同時錄製即時行情，不能用不同日期或 Bar Replay 的資料混配。
2. MT5 載入 EA **9.35**。在 US30／NAS100 對應圖表的 F7 輸入中，將 `InpSpeedCalibration=true`、`InpSpeedPoint=1.0`。`InpSpeedCalibrationTicks=true` 預設同時保留逐筆；若只要每秒峰值，可關閉逐筆選項。速度標籤可獨立隱藏。
3. 在 TradingView 的 `CAPITALCOM:US30` 與 `CAPITALCOM:NAS100` 各新增一份個人 Pine 指標，貼入同目錄的 `TradingView_Speed_Calibration.pine`（Pine v6）。設 `Point Size=1.0`、閥值 `10`、`Record calibration to Pine Logs=true`。圖表顯示 `CAL REC` 表示開始錄製。`Include each realtime update` 預設開啟，可關閉以只留每秒峰值。
4. 同時保留兩邊圖表，先錄製約 30–60 分鐘；若超標事件很少，需延長。要校準不同交易時段，分開錄製。不要在錄製中變更商品、Point Size、電腦時間或重新整理 TV。
5. **先保存 TV 紀錄，再修改設定／重新整理**。由指標或 Pine Editor 的更多選單開啟 Pine Logs，選本指標，匯出 Pine Logs CSV 或保存純文字。要保留全部逐筆，請同時保留 `SCAL|TV|` 和 `SCALTICKS|TV|` 訊息。
6. MT5 設 `InpSpeedCalibration=false` 結束。MT5「檔案 → 開啟資料夾 → MQL5 → Files」會有 `SpeedCalibration_<商品>_<圖表>_<時間>.csv`；Experts 訊息也會列出檔名。每張圖、每次重新載入會產生獨立檔案，請選同時段的檔案。

每秒峰值與逐筆資料都包含低於閥值的更新，沒有收到更新的秒會留空。這份校準紀錄僅寫即時行情，兩邊每秒彙總都略過開頭及結尾的不完整秒。TV 每秒在下一秒首次更新時輸出，所以錄製結束前最後一批可能還在暫存。
可先提供 US30 的一組 TV 文字與 MT5 CSV，再處理 NAS100；錄製期間不需要開倉。

## 逐筆格式

- MT5 在同一個 `MQL5/Files` 另外寫入 `SpeedCalibration_Ticks_<商品>_*.csv`。檔頭列有 UTC 秒、券商報價毫秒、序號、Bid／Ask／Last、前次速度基準 Bid、變動量、間隔、速度和樣本狀態。首筆或同毫秒的報價仍會記錄，速度欄留空。每列是 EA 觀測到的更新。
- Pine 把同一 UTC 秒的逐筆資料附在 `SCAL` 訊息的 `|TICKS|` 後，開頭不完整或資料量超過單批時另寫 `SCALTICKS|TV|商品|UTC秒|PointSize|資料`。每筆為 `序號,執行時間毫秒,close,價格變動,間隔毫秒,速度`，各筆以分號分隔。每筆對應 Pine 收到的一次即時更新。
- 既有 `calibrate_speed.py` 照常讀取 `SCAL` 每秒峰值。MT5 端請選擇檔名沒有 `_Ticks_` 的檔案。

## 計算

在專案資料夾執行，檔名請換成實際路徑：

```powershell
python -B calibration/calibrate_speed.py --tv "tv_us30.txt" --mt5 "SpeedCalibration_US30.csv" --reference "CAPITALCOM:US30" --tv-threshold 10 --out "us30_calibration.json"
python -B calibration/calibrate_speed.py --tv "tv_nas100.txt" --mt5 "SpeedCalibration_US100.csv" --reference "CAPITALCOM:NAS100" --tv-threshold 10 --out "nas100_calibration.json"
```

- 用相同 UTC 秒內觀測到的最高速度比對「這一秒是否曾超標」，不是原始 tick 一筆對一筆。只比較雙方有資料的秒，不把缺資料當成速度 0。
- TV 沿用 `>= 10`，MT5 沿用 `> 閥值`，不修改現有指標規則。
- 至少需要 600 個共同觀測秒；前 70% 找候選閥值，後 30% 驗證。還需前段至少 20 個、後段至少 10 個 TV 超標秒。
- 報告列出 precision（MT5 超標時 TV 也超標的比例）、recall（TV 超標被 MT5 找到的比例）、F1 及重疊覆蓋率。
- 驗證 F1 不到 0.7、precision 或 recall 不到 0.6、共同秒覆蓋率不到 0.7 時，不給建議值。這只是工具的最低資料品質門檻，不是交易績效保證。
- 通過時 `status=provisional_live_calibration`，仍須另一個時段／交易日再驗證。未通過時 `recommended_threshold=null`。程式不會替你修改 EA 設定。

## 回測怎麼用

經過另一段即時行情驗證後，可手動把各商品的校準閥值設進 MT5 回測的 `InpSpeedThr`，選用券商的真實 Tick 模式；即時與回測仍共用相同報價時間公式。
這只能稱為 **回測套用即時校準閥值**，不能宣稱重現歷史 TradingView 觸發。TV `timenow` 是腳本執行時間，歷史 K 棒無法還原當時的執行間隔；更換 MT5 券商或資料來源，也要重新驗證。

若要求歷史觸發逐筆完全相同，必須事先保存當時的 CAPITALCOM TV 更新／執行紀錄，並另做資料重播，單靠兩邊原生回測做不到。

## 驗證與官方文件

```powershell
python -B -m unittest discover -s calibration -p "test_*.py" -v
```

Python 測試使用合成資料，不能當成任何商品的實測換算結果。Pine 程式尚未在 TradingView 編譯／掛圖驗證；若出現錯誤，提供訊息後再修正，勿用缺損紀錄得出閥值。

- [TradingView timenow](https://www.tradingview.com/pine-script-docs/v5/concepts/time/)
- [TradingView Pine Logs](https://www.tradingview.com/pine-script-docs/writing/debugging/)
- [MT5 真實 Tick 回測](https://www.metatrader5.com/en/terminal/help/algotrading/testing)
