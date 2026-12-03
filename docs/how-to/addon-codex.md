# 打開 Codex 功能

讓工作視窗呼叫 Codex 生圖或給第二意見。

**開始前**
- [ ] 已裝 Codex CLI 並登入過一次

**大約需要**:3 分鐘

## 步驟
1. 在「終端機」(butler-kit 資料夾),檢查並取得註冊指令:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Addon codex
   ```
   **做到了**:畫面印出一行 `claude mcp add codex …`,並說控制台會顯示 Codex 用量。(登入過 Codex 的電腦,不跑這步控制台也會顯示 Codex 用量與「⚙ Codex 帳號」;沒登入過 Codex 的人控制台完全不會出現 Codex。)
2. (選用:)用的是試裝的設定資料夾時,先在同一個終端機打:
   ```
   set CLAUDE_CONFIG_DIR=C:\Users\<你>\.claude-butlertest
   ```
3. 在同一個終端機,執行第 1 步印出的那行:
   ```
   claude mcp add codex -s user -- codex mcp-server
   ```
   **做到了**:沒有錯誤訊息。之後開的工作窗會自動帶入生圖規則。

## 多個 Codex 帳號
有第二個 Codex 帳號時,可以讓指定的工作窗改用它。原本的登入叫 `default`,不受影響。

1. 在控制台底部帳號列按「⚙ Codex 帳號」→「+ 新增 Codex 帳號」→ 取名字 →「開登入視窗」,在瀏覽器用新帳號登入,關掉登入視窗後按「登入完成,檢查」,出現「✓ 已登入」就好了(Codex 帳號各有自己的資料夾,不用匯入)。
   或在「終端機」(butler-kit 資料夾)新增帳號,名字自己取(英數字,例 `work2`):
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File addons\codex\codex-account.ps1 -Login work2
   ```
   **做到了**:跳出一個登入視窗並開啟瀏覽器,用**新帳號**登入;視窗最後印出 `Logged in using ChatGPT`。
2. 確認:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File addons\codex\codex-account.ps1 -List
   ```
   **做到了**:`work2` 那列的 logged in 是 `yes`。
3. 開窗時指定帳號:`butler-launch.ps1` 加 `-CodexAccount work2`。這個窗裡呼叫的 Codex 都用 `work2`,其他窗照舊。
4. 控制台與「查用量」會分開列出每個帳號;控制台的 Codex 格顯示最近用過的那個帳號。

- 「⚙ Codex 帳號」列出每個帳號的 email(從該帳號資料夾的登入檔只讀出 email,只在你的電腦上顯示)與方案;每列有「改名 / 移除」。正在被工作窗使用的帳號不能改名或移除。
- 每個帳號有自己的對話紀錄;設定(`config.toml`、`AGENTS.md`、skills)在新增時從原本的登入複製一份,之後改原本的不會自動同步。
- 不要了:「⚙ Codex 帳號」→ 該列「改名 / 移除」→「移除這個帳號」按兩次;或 `codex-account.ps1 -Remove work2`(會先問)。資料夾移到資源回收筒,可以還原。
- 多帳號是否符合你的 Codex 方案條款,請自行確認。
- 舊版控制台可能把同一個 Codex 帳號顯示成兩格(`codex-1`、`codex-2`);新版不再顯示,`coordination\live\accounts\codex-w*.json` 可以手動刪掉。

## 出問題了?
- 「找不到 codex 指令」→ 先裝 Codex CLI
- 開窗時說「Codex account '…' is not logged in yet」→ 先跑上面第 1 步

## 下一步
- [打開 Gemini 功能](addon-gemini.md)
