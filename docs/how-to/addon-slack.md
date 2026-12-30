# 打開 Slack 功能

手機收提醒、在 Slack 回話或傳圖給視窗、看任務看板,也可以在手機上按核准。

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
   - (選用:要看板、手機核准或選項題)`board_channel=<頻道 ID>`;要看板再加 `board=on`
5. 在「管家控制台」頂列,按「🔌 Slack:關」。
   **做到了**:變成「Slack:開」,旁邊多出「📱 推手機」「💬 Slack 傳話」「🔐 Slack 核准」「🧩 Slack 選項」。
6. 按「📱 推手機」和「💬 Slack 傳話」打開。
   **做到了**:有窗在等你時,手機收到私訊;在那則訊息底下回話,會送進那個窗。

不用 Slack 時按「🔌 Slack」就全部停掉;再按一次會還原上次開著的項目。

## 傳圖片和檔案
在 Slack 回話時夾帶圖片或檔案,視窗就看得到。要先幫 App 加 `files:read` 權限,見 [自建 Slack App](slack-app-setup.md#bot-權限用途)。

- 一則最多 10 個,每個 20 MB 以內。執行檔這類有風險的檔案不收,會在 Slack 告訴你原因。
- 檔案存在 `tmp\slack-files\`,14 天後自動刪除。

## 在手機上按核准
**預設不裝。** 打開後,拿到你手機或 Slack 帳號的人也能按,先讀[資安風險第 4 項](../explanation/security.md)。

1. 用記事本打開你的 Claude 設定檔(平常是 `%USERPROFILE%\.claude\settings.json`)。先另存一份備份。
2. 在 `"hooks": {` 的下一行貼上這段,路徑換成你的 butler-kit 資料夾(用 `/`):
   ```json
   "PermissionRequest": [
     { "hooks": [ { "type": "command",
       "command": "powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"C:/work/butler-kit/addons/slack/butler-slack-approve.ps1\"",
       "timeout": 43260 } ] }
   ],
   ```
   `timeout` 要比 12 小時(43200 秒)長,不要加 `matcher`。
   **做到了**:跑 `setup.ps1 -Doctor`,沒有說設定檔讀不懂。
3. 確認 `slack.cfg` 填了 `board_channel`。核准卡片發在這個頻道。
4. 重開要用的工作窗。
5. 在控制台按「🔐 Slack 核准」,看完風險說明後按「是」。
   **做到了**:按鈕變成「🔐 Slack 核准:開」。視窗要權限時,Slack 出現「核准一次」「拒絕」。

一次核准只放行卡片上那一條。按「看完整指令」可以看原文。
電腦上的詢問框照常出現,在哪邊按都可以。按鈕 2 小時後過期,視窗還在等的話可以按「重新申請」,最久 12 小時。

**只能回電腦按的**:帳號與 token、這些開關本身、含密碼或看不出內容的指令、太長的指令、用寫檔工具改設定。

要關掉:控制台再按一次,或在 Slack 打「核准 關閉」。Slack 上不能打開。

## 🧩 Slack 選項
按「🧩 Slack 選項」,有四個開關,預設都關:

| 開關 | 做什麼 | 要先開 |
|---|---|---|
| 短訊息與總覽 | 推播變短,每天一則「📋 總覽」原地更新 | 推手機、Slack 傳話 |
| 選項題按鈕 | 視窗用選項題問你時,在 Slack 按選項回答。複選題和要打字的題目仍要回電腦 | Slack 傳話、上面的核准 hook |
| 推送清單 | 視窗把要推送的項目排進清單,你逐筆核准 | Slack 傳話、Slack 核准 |
| 全部核准 | 清單有 2 筆以上時,多一顆全部核准 | 推送清單 |

後三個打開前會跳出風險說明。

### 推送清單
1. 視窗要推送時,Slack 出現「📦 待推 N 筆」。
2. 看清楚 repo、分支和影響,按「核准這一筆」。
   **做到了**:那個窗收到通知,執行那一條推送,清單改成「✅ 已推送」。

- 一筆核准只能用一次,2 小時內有效。指令差一個字就不算。
- 還沒執行前可以按「撤回核准」。
- 24 小時沒按的會自動撤下。
- 強制推送、刪分支、打 tag 不能排進清單。

工作窗怎麼排單,寫在[推送清單:工作窗怎麼排單](../reference/slack-push-list.md)。

## 要知道的事
- 在 Slack **打字**不算授權推送或刪檔,只有按核准鈕才算,而且只算那一條。
- 選項題的答案也不是授權。
- 從舊版更新、已經在用 Slack 的人:開關維持原樣。「Slack 核准」要重新看一次說明再按「是」,才能放行指令。

## 出問題了?
- 手機收不到、回話沒送進去、按鈕沒反應 → [疑難排解:Slack](../troubleshooting.md#slack)

## 下一步
- 安全規則:[隱私與個人資料](../explanation/privacy.md)
