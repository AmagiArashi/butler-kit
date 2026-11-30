# 打開 Slack 功能

手機收提醒、在 Slack 回話給視窗、看任務看板。

**開始前**
- [ ] 已照 [自建 Slack App](slack-app-setup.md) 拿到 bot token(`xoxb-` 開頭)和 app token(`xapp-` 開頭)
- [ ] 控制台可以開

**大約需要**:10 分鐘(不含建 App)

## 步驟
1. 在「終端機」(butler-kit 資料夾),建 token 資料夾:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Addon slack
   ```
   **做到了**:顯示 token 資料夾 `%USERPROFILE%\.butler-slack` 和「bot-token:還沒放」。
2. 用記事本把 bot token 存成 `%USERPROFILE%\.butler-slack\bot-token`(只有那一行,沒有副檔名)。**不要貼進任何對話。**
3. 同樣把 app token 存成 `%USERPROFILE%\.butler-slack\app-token`。
   **做到了**:再跑一次第 1 步,兩個都顯示「有」。
4. 重開控制台,用記事本打開 `coordination\live\slack.cfg`,改這幾行後存檔:
   - `user_id=` 填你的 Slack 成員 ID(Slack 點自己頭像 →「個人檔案」→「⋮」→「複製成員 ID」)
   - `enabled=on`(先想試跑就保持 `off`,只會寫 `tmp\butler-slack.log`)
   - (選用:)`listen=on`:在 Slack 回話會送進視窗
   - (選用:)`board=on`、`board_channel=<頻道 ID>`:任務看板
   **做到了**:控制台頂列出現「📱 推手機」等按鈕。
5. 在「管家控制台」頂列,按「📱 推手機」打開。
   **做到了**:有窗在等你時,手機收到私訊。

## 出問題了?
- 手機收不到、回話沒送進去、按鈕沒反應 → [疑難排解:Slack](../troubleshooting.md#slack)
- 「🔐 Slack 核准」(在手機放行權限)要另外掛 hook,預設不裝;要用請先請管家說明風險

## 下一步
- 安全規則:[隱私與個人資料](../explanation/privacy.md)
