# 管家控制台 — 維護手冊

給要修改控制台或帳號工具的人看。使用方式見 `docs/`。路徑:核心 `core/tools/`、附屬 `addons/<名>/`、個人 `personal/`。

### 檔案分工

| 檔 | 做什麼 | 編碼 |
|---|---|---|
| `core/tools/butler-live-ui.ps1` | 控制台介面(WPF)與所有按鈕、帳號切換、自動切換、上限停下後自動接續 | **UTF-8 有 BOM**(含中文;PS 5.1 沒 BOM 會亂碼) |
| `core/tools/butler-live.ps1` | 資料層:讀 `coordination/live/` 組出各窗狀態;`TranscriptLimit` 讀對話紀錄判斷「因上限被拒停下」 | UTF-8 有 BOM |
| `core/tools/butler-live-stage.ps1` | 停靠舞台(把終端機搬進控制台右側) | UTF-8 有 BOM |
| `core/tools/butler-config.ps1` | 所有工具共用的設定讀取(`personal\butler.cfg`)、Claude 設定資料夾、視窗標記 | 只能 ASCII |
| `core/tools/butler-account.ps1` | Claude 帳號原地切換:`-List / -Save / -Login <名> / -Import [-Protect] / -Switch <名或key> / -SpecialLogin <名> / -Remove <名或key>`。特殊帳號 = `coordination/live/accounts/protected.cfg` 列名者:自動切換永不選、`-Switch` 到它必跳 Windows 確認框;共用登入停在特殊帳號時,一般帳號有額度即自動切回。`-SpecialLogin` 在特殊帳號自己的設定資料夾登入一次,供 `butler-launch -Account <名>` 單窗使用(啟動也要按確認框,登記 `accounts/special-windows.cfg`,控制台顯示 🔒,其上限停下不動共用登入)。全部帳號滿 → 視窗排隊,重置時間到控制台送接續留言 | **只能 ASCII** |
| `core/tools/butler-close.ps1` | 完整關窗:對某個 T 窗的 claude.exe 送兩次 Ctrl+C,讓它正常結束、分頁自動收掉;不強制結束。控制台「關閉…」流程的最後一步與管家 `/close-window` 共用 | 只能 ASCII |
| `core/tools/butler-confirm.ps1` | 在桌面跳 Yes/No 確認框,答案寫到 `-Out`;呼叫端用 `Start-Process -Wait` 另起程序(在背景程序裡直接 MessageBox 會不顯示就回 No)。內文 `-Text64`、標題 `-Title64` 是 UTF-8 base64,可放中文。預設鈕 = 否 | 只能 ASCII |
| `core/tools/butler-usage.ps1` | 各帳號用量快照 → `coordination/live/accounts/claude-<key>.json`(控制台每 5 分鐘背景跑) | **只能 ASCII** |
| `core/tools/butler-hook.sh` | 各窗 hook:寫 `.state/.events`、拉起留言 watcher、擋不可逆指令、歸檔防護 | 純 bash builtin(每次 fork 要 0.6–1.4 秒) |
| `core/tools/butler-statusline.sh` | 各窗狀態列,同時寫心跳 `<sid>.usage`(含 5h/7d 用量) | — |
| `core/tools/butler-note-watcher.exe` | 把控制台留言即時送進閒置的窗 | C#,重編指令見下方「重編 exe」 |
| `core/tools/butler-launch.ps1` | 開窗唯一入口(spec 檢查、登記 ACTIVE_WINDOWS、`-Resume` 接回舊對話) | 只能 ASCII |
| `addons/mascot/butler-live-mascot.ps1` | 桌面提醒角色:取代 Windows 通知;右鍵換角色 / 大小 / 收起通知面板(不刪提醒)/ 隱藏角色(只留 🐾,點了回來);控制台上方「🐱 桌面角色」「🔔 Windows 通知」兩個開關(通知關 = `tmp\butler-toast.off`,butler-toast.ps1 直接丟棄);點泡泡或角色 = 控制台最大化 + 停靠該窗(管家窗只切過去)。多件在等 = 清單卡(一窗一列,最多 4 列 + 還有 N 件;離開清單 = 已處理 →「✔ 已處理 · 下一件 →」,點了才停靠) | UTF-8 有 BOM |
| `addons/slack/butler-live-slack.ps1` | Slack「推手機」:只看手動開關 `push_phone`(控制台頂列「📱 推手機」、角色右鍵、角色身上 📱)。紅件立即、黃件(decide)等滿 `yellow_after_min`、≥2 件時每 `digest_min` 最多一則彙總、`quiet` 時段只推紅;同一件一次(帳本 `tmp/butler-slack-sent.json`),重新打開開關 = 還在等的件補送一次;每小時上限 20 則。只送摘要(路徑換成 ‹路徑›)。`enabled=off` = 試跑,只寫 `tmp/butler-slack.log`。不經 Claude、不耗 token | UTF-8 有 BOM |
| `addons/slack/butler-slack-listen.ps1` | Slack → 視窗傳話:Socket Mode 常駐(slack.cfg `listen=on`,需 `%USERPROFILE%\.butler-slack\app-token`);**只轉「回覆在某窗看板卡片或推播訊息討論串」的訊息**,頂層訊息不轉;只收白名單(`owner_ids` + `user_id`,可在 Slack 下「白名單 / 白名單 加 U… / 白名單 移除 U… / 我的ID」)。寫 `<sid>.note` 由 butler-note-watcher 送進窗,留言標來源且不構成不可逆授權。進度符號:👀 收到 → 📨 送進視窗 → ✅ 開始處理 → 💬 回合結束後把完整回覆貼回該討論串(>3500 字分段);⚠️ 10 分未送達、❌ 找不到窗。進度存 `tmp/butler-slack-listen-pending.json` 跨重啟 | UTF-8 有 BOM |
| `addons/slack/butler-slack-board.ps1` | Slack 任務看板:控制台有變才寫 `tmp/butler-slack-board-in.json` + 心跳 `tmp/butler-slack-board.beat`,本程序(背景單一實例)每 5 秒同步:每窗一則訊息原地更新(同則 30 秒最多一次)、總覽一則永遠在最新、結束的窗改成 ✅ 已結束後不再追蹤;狀態檔 `tmp/butler-slack-board-state.json`。`slack.cfg board=off|dryrun|on`、`board_channel=C…`;dryrun 只寫 log。控制台心跳 90 秒沒更新或 board=off 即自行結束。唯讀鏡像,不是 SoT | ASCII only |
| `addons/slack/butler-slack.ps1` | 背景送一則 Slack 私訊;`-DryRun` 不連網、`-Test` 送固定測試句;讀 `slack.cfg` 的 `user_id` 與 `%USERPROFILE%\.butler-slack\bot-token`(不印不記) | ASCII only |
| `core/tools/butler-toast.ps1` | 通知出口:`tmp/butler-live-mascot.on` 45 秒內有更新 → 丟 `coordination/live/mascot/*.json` 給角色;否則 Windows 原生通知 | 只能 ASCII |

帳號相關資料:`coordination/live/accounts/` 下 `auto.cfg`(enabled / threshold / last / exclude)、`protected.cfg`(特殊帳號,一行一名)、`blocked.cfg`(被拒帳號 `key=恢復時間`)、`claude-<key>.json`(各帳號用量快照)、`switch.log`(每次切換、匯入、移除與自動接續留言)。登入存檔在帳號資料夾(`personal\butler.cfg` 的 `accounts_dir`,預設 `%USERPROFILE%\.claude-accounts`)的 `<key>\`;新增帳號時的暫存登入在 `_login\<add-MMdd-HHmmss>\`(匯入後自動刪);切換前備份在 `_backup\`(留 10 份)。**token 內容不讀、不印。**

### 帳號增刪

- **新增**:控制台底部「+ 帳號」→「開登入視窗」(`-Login add-MMdd-HHmmss`,另開終端機,`CLAUDE_CONFIG_DIR` 指到 `_login\<名>`)→ 登入後 /exit →「登入完成,匯入」(`-Import`)。**類型在開登入窗前選**:小窗「● 一般帳號 / ○ 🔒 特殊帳號」,選特殊時帶 `-Login <名> -Protect`,在該登入資料夾寫記號 `.butler-protect`;`-Import` 只把帶記號的那次登入的帳號加一行到 `protected.cfg`。只是加限制,所以不跳確認框。
- **匯入後清理**:存檔寫入並回讀確認是同一帳號後,刪掉該 `_login\<資料夾>`。資料不完整或存檔失敗的保留。沒完成登入且超過 2 小時(`$STALE_H`)沒動的資料夾,由 `-Import` 與 `-Login` 清掉;登入終端機還開著就先保留。
- **移除**:控制台點非使用中的帳號格 → 切換小窗「移除這個帳號…」(`-Remove <key>`)。使用中的帳號拒絕。確認框列出帳號、存檔時間、狀態、按「是」會做什麼、哪些不受影響。按是:刪該帳號存檔(先驗路徑);從 `auto.cfg`、`protected.cfg`、`blocked.cfg` 拿掉;刪 `claude-<key>.json`;記到 switch.log。
- **中文字串**:butler-account.ps1 只能 ASCII,所以確認框的中文放在 `$ZH64`(UTF-8 JSON 的 base64)。改字串:解碼成 JSON、修改後再編碼貼回:`[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(<json>))`。
- **測試**:帳號資料夾由 `butler-config.ps1` 決定;把工具包複製到暫存位置,`personal\butler.cfg` 的 `claude_config_dir` 指到一個空資料夾,就能用假資料測,不碰真的登入。

### 改完之後的固定步驟

1. 語法檢查:`[System.Management.Automation.Language.Parser]::ParseFile(<檔>, [ref]$null, [ref]$e)`,`$e.Count` 要是 0。改了 BOM 檔要確認前三位元組仍是 239 187 191;ASCII 檔確認沒有大於 127 的位元組。或直接跑 `setup.ps1 -Doctor`。
2. 能抽出來單獨跑的函式,先用 AST 取出函式本體、把畫面函式換成假的,用真實資料跑一次看輸出。
3. **重啟控制台前先問 user**,拿到明確同意才重啟。
4. 重啟:停掉命令列含 `butler-live-ui.ps1` 的 powershell → `Start-Process core\tools\butler-live.exe` → 等約 25 秒。
5. 驗證:用 `PrintWindow(hwnd, hdc, 2)` 截控制台主視窗(不搶焦點;`CopyFromScreen` 會截到擋在前面的別的視窗)。看 `tmp/butler-live-ui.log` 有沒有新錯誤。
6. **不得模擬點擊控制台**,要點的交給 user。

### 已踩過的坑

- PowerShell 變數不分大小寫:函式裡的 `$live` 會蓋掉全域的 `$LIVE`,`$mgr` 會蓋掉 `$MGR`。全域變數取名前先 grep 有沒有同名的小寫變數(現在管家名稱用 `$MgrName`、帳號資料夾用 `$ACCDIR`)。
- 控制台的 `Btn` 是 Border,不是 Button:要改字色就改 `.Child.Foreground`(要給 Brush 物件,不能給字串)。
- `{...}.GetNewClosure()` 內要改 `$script:` 狀態時,呼叫主範圍函式,不要直接寫。
- 閒置的窗每 30 秒仍回報「它最後一次請求時」的用量;同一個重置週期內要取最大值,不能取最新檔。
- 換帳號後,閒置窗會繼續回報舊帳號的數字;靠「5 小時與 7 天重置時間都相同」辨認並略過(只比 7 天會撞)。
- 被拒(上限)時 Claude Code 不觸發 Stop hook,hook 狀態會一直是 busy;改由對話紀錄最後一筆的 `"apiError"` 判斷。
- 額度依模型分開算(某個模型到上限時,同帳號的其他模型可能仍可用);目前被拒清單以帳號為單位,尚未分模型。
- 自動接續留言:同一窗在同一個帳號上只送一次;目前帳號已在被拒清單時不送。
- 新對話的狀態列 JSON 裡 context 用量是 null:解析數字要限定在該物件內,否則會抓到後面的額度數字。
- 兩套安裝在同一台電腦時視窗標題會一樣:非預設安裝的標題自動加 ` [window_tag]`,找窗只認自己的標記。

### 控制台維護窗

右上「🛠 控制台維護」按鈕讀 `coordination/live/console-maint.cfg`(`task= / project= / model= / dir= / primer=`,由管家開窗時寫入):窗活著 → 停靠;窗已關但有舊對話 → `butler-launch -Resume` 接回;都沒有 → 用 primer 開新窗。

## live 目錄格式(`coordination/live/`)
每窗數檔,key=value;hooks 與 statusline 各寫各的,事件只 append,合併由 butler-live 做。
- `<sid>.usage`(statusline,=心跳):name, task, project, model, ctx_pct, cost_usd, rl_5h, rl_7d, cwd, updated_at
- `<sid>.state`(hooks):state(busy/idle/waiting/closed), state_at, notif_type, message, last_msg, closed_reason
- `<sid>.session`(SessionStart):cwd, started_at, transcript, source, permission_mode
- `<sid>.events`(append):`epoch|kind|detail`,kind = reply_read / touched / mcp(ok|err|server|tool) / irreversible / toast / notif / clear_blocked / archive_denied / note_pushed / note_delivered
- `<sid>.note`(控制台寫,watcher 即時消費;hook 於下一句 prompt 備援消費):`epoch|text` 一行一則;送達後清空
- `<sid>.watcher`(butler-note-watcher.exe 寫,每 10 s 心跳):pid, status(watching|no-env), beat, sock(pipe 名)
- `coordination/requests/PANEL-*.md`(控制台寫,管家接手):關窗通知、自動註銷等固定用途請求;**視同 user 口頭交辦但不構成授權**
- `_env.json`(背景收集):at, took_s, git{dir:{branch,unpushed,sub}}, claude[{pid,started}]

## 重編 exe(工具包不附 .exe,安裝時由 setup.ps1 編)
在 PowerShell(不是 Git Bash,它會把 `/nologo` 當路徑)於 `core\tools\` 執行:
```
C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /target:winexe /out:butler-live.exe butler-live-launcher.cs
C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /codepage:65001 /target:winexe /out:butler-note-watcher.exe butler-note-watcher.cs
```
- `butler-live.exe`:無黑窗啟動 `butler-live-ui.ps1`(同目錄)。
- `butler-note-watcher.exe`:每窗一個,由 `butler-hook.sh` 拉起;預設盯 `<工具包根>\coordination\live`(由 exe 位置往上兩層推得)。沒有這個 exe 時,留言改在該窗下一句 prompt 帶入(功能不壞,只是不即時)。
