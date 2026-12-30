# 自建 Slack App

建一個**你自己的** Slack App(每人一個,不共用、不進 git),拿到 butler-kit 要用的兩個 token。

**開始前**
- [ ] 有一個 Slack 工作區,而且你可以在裡面安裝 App
- [ ] 讀過:token 等於密碼,**只存成檔案,不要貼進 Claude 對話、聊天室、git**

**大約需要**:15 分鐘

## 步驟
1. 在瀏覽器打開 https://api.slack.com/apps ,按「Create New App」→「From scratch」。
2. 「App Name」隨意填(例「我的管家」),選你的工作區,按「Create App」。
   **做到了**:進到這個 App 的設定頁。
3. 在左邊「Socket Mode」,打開「Enable Socket Mode」。
   a. 它會要你建 app-level token:名字隨意,scope 選 `connections:write`,按「Generate」。
   b. 複製 `xapp-` 開頭的 token,存成 `%USERPROFILE%\.butler-slack\app-token`。
   **做到了**:「Socket Mode」顯示已開啟。
4. 在左邊「OAuth & Permissions」→「Scopes」→「Bot Token Scopes」,加這些(用途見下方表):
   `chat:write`、`im:write`、`im:history`、`channels:history`、`reactions:write`
   (選用:看板用私人頻道時,再加 `groups:history`;要從 Slack 傳圖片或檔案給視窗,再加 `files:read`。)
5. 在左邊「Event Subscriptions」,打開「Enable Events」,在「Subscribe to bot events」加 `message.im`、`message.channels`。
   (選用:看板用私人頻道時,改加 `message.groups`。)
   **做到了**:畫面下方列出這兩個事件。
6. 在左邊「Interactivity & Shortcuts」,打開「Interactivity」。
7. 在左邊「App Home」→「Show Tabs」,打開「Messages Tab」,並勾「Allow users to send Slash commands and messages from the messages tab」。
8. 在左邊「Install App」,按「Install to Workspace」→「Allow」。
9. 複製「Bot User OAuth Token」(`xoxb-` 開頭),存成 `%USERPROFILE%\.butler-slack\bot-token`。
   **做到了**:`%USERPROFILE%\.butler-slack\` 裡有 `app-token`、`bot-token` 兩個檔。
10. (選用:要任務看板、手機核准、選項題)在 Slack 建一個頻道,在頻道裡打 `/invite @你的App`。
    **做到了**:頻道裡出現「已加入」訊息。

### Bot 權限用途
| Scope | 用在哪 |
|---|---|
| `chat:write` | 送私訊、看板卡片、在討論串回覆(含更新 / 刪除自己發的訊息) |
| `im:write` | 開跟你的私訊頻道 |
| `im:history` | 讀你在私訊裡回的話(傳話給視窗) |
| `channels:history` | 讀看板頻道討論串裡的回覆(公開頻道) |
| `groups:history` | 同上(私人頻道才需要) |
| `files:read` | 下載你在 Slack 傳給視窗的圖片和檔案(不傳檔就不用加) |
| `reactions:write` | 在你的訊息加 👀 📨 ✅ 進度符號 |

## 出問題了?
- 之後改了 scope → 「Install App」頁會提示「Reinstall」,要再按一次
- token 外流 → 回 App 設定頁重新產生,再覆蓋那兩個檔
- 其他 → [疑難排解:Slack](../troubleshooting.md#slack)

## 下一步
- [打開 Slack 功能](addon-slack.md)(從第 1 步開始)
