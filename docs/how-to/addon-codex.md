# 打開 Codex 功能

讓工作視窗呼叫 Codex 生圖或給第二意見。

## 最簡單:從控制台
還沒登入過 Codex 的電腦,控制台底部帳號列有一格「+ Codex」。點它,照小視窗的三步做:
1. 沒裝 Codex CLI 時,按「複製安裝指令」,貼到終端機執行(需要 Node.js),裝好再點一次「+ Codex」。
2. 按「開登入視窗」→ 在瀏覽器登入 → 關掉登入視窗 → 按「登入完成,檢查」。
3. 按「註冊給工作窗用」(只要一次)。之後新開的工作窗就能呼叫 Codex。

**做到了**:「+ Codex」自己換成 Codex 用量和「⚙ Codex 帳號」,不用重開控制台。

## 從終端機
**開始前**
- [ ] 已裝 Codex CLI 並登入過一次

**大約需要**:3 分鐘

### 步驟
1. 在「終端機」(butler-kit 資料夾),檢查並取得註冊指令:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Addon codex
   ```
   **做到了**:畫面印出一行 `claude mcp add codex …`,並說控制台會顯示 Codex 用量。(登入過 Codex 的電腦,不跑這步控制台也會顯示 Codex 用量與「⚙ Codex 帳號」;沒登入過 Codex 的電腦只會看到「+ Codex」。)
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

- 「⚙ Codex 帳號」列出每個帳號的 email(從該帳號資料夾的登入檔只讀出 email,只在你的電腦上顯示)與方案;每列有「改名 / 移除」。正在被工作窗使用的帳號會標「使用中:<窗>,不建議刪除」,它的「改名」「移除這個帳號」是灰的;真的要移除,按「強制移除…」看完說明再按「確定強制移除」,控制台會留言通知那些窗停用 Codex。
- 每個帳號有自己的對話紀錄;設定(`config.toml`、`AGENTS.md`、skills)在新增時從原本的登入複製一份,之後改原本的不會自動同步。
- 不要了:「⚙ Codex 帳號」→ 該列「改名 / 移除」→「移除這個帳號」按兩次;或 `codex-account.ps1 -Remove work2`(會先問)。資料夾移到資源回收筒,可以還原。
- 多帳號是否符合你的 Codex 方案條款,請自行確認。
- 舊版控制台可能把同一個 Codex 帳號顯示成兩格(`codex-1`、`codex-2`);新版不再顯示,`coordination\live\accounts\codex-w*.json` 可以手動刪掉。

## Claude 帳號和 Codex 帳號為什麼不一樣

| | Claude 帳號 | Codex 帳號 |
|---|---|---|
| 入口 | 控制台「+ 帳號」、點帳號格 | 控制台「⚙ Codex 帳號」 |
| 怎麼用 | **切換**:一次一個,所有窗共用 | **指定**:每個窗自己選,可以同時用好幾個 |
| 額度用完 | 自動換下一個,原窗接著做 | 不會自動換 |
| 分辨帳號 | 你取的名字 | 名字 + email + 方案 |

**Claude:切換。** Claude Code 在一台電腦上只有一個「目前登入」,所有窗都讀它。加帳號是存一份備用登入;額度用完時,把目前登入換成另一個,全部窗下一句話就一起換過去。這就是自動接力。

```
 管家  T-001  T-002  T-003
   └─────┴─────┴─────┘  全部讀同一個
 [目前登入:帳號 A]  ⇄ 換  帳號 B、帳號 C(備用)
```

**Codex:指定。** Codex 是任務窗裡呼叫的工具。每個 Codex 帳號有自己的資料夾,一直登入著;窗開的時候決定讀哪個資料夾。所以不用換:要哪個帳號,開窗時指定就好,不同窗可以同時用不同帳號。

```
 T-001 → [default]
 T-002 → [work2]
 T-003 → [work2]      每個帳號一個資料夾,同時登入著
```

某個窗的 Codex 額度用完:跟管家說「T-002 改用 work3 的 Codex」。管家會關掉那個窗,用同一段對話改用 work3 重開(`butler-launch.ps1 -Resume <session id> -CodexAccount work3`),做到哪都還在。

## 出問題了?
- 控制台 Codex 那格變紅、寫「模型 … 被拒」→ 滑鼠移上去看原因。多半是 Codex CLI 太舊(`npm install -g @openai/codex@latest`)或帳號不能用那個模型(改 `config.toml` 的 `model`)。顯示的是最近一次派工的結果,修好後要再派一次才會變回正常。
- 「找不到 codex 指令」→ 先裝 Codex CLI
- 開窗時說「Codex account '…' is not logged in yet」→ 先跑上面第 1 步

## 下一步
- [打開 Gemini 功能](addon-gemini.md)
