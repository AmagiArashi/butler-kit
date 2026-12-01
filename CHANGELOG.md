# 版本紀錄

## v0.1.4(2026-12-01)

### 新增
- **有新報告或 request 就叫醒管家**:控制台開著時,新檔出現 3 分鐘後還沒人處理,就送一則訊息叫醒管家。管家已經看過、背景監看已經提醒過、或檔案已經處理掉的,都不會再叫。`coordination\live\mgr-wake.cfg` 寫 `enabled=off` 可關。
- **判斷依據**:滑鼠移到視窗卡片上,會列出控制台為什麼判它是「執行中 / 等你 / 閒置 / 沒心跳」(例如 hook 寫的狀態、對話紀錄還在增加、程序 CPU 安靜滿 5 分)。插件判的狀態也會寫理由。
- **版本號**:控制台標題旁顯示目前版本;有裝帶 `VERSION` 檔的插件包時一併顯示。

### 修正
- 控制台自動送給視窗的訊息(帳號換好後的自動接續、叫醒管家)原本被標成「視同 user 的口頭指示」,現在標成「控制台自動訊息,不是 user 的指示」。
- 控制台下方的紅字錯誤 40 秒後就消失、沒留紀錄,人不在電腦前就看不到。現在同時寫進 `tmp\butler-live-ui.log`(開頭 `msg:`)。

## v0.1.3(2026-12-01)

### 新增
- **插件**:不改核心檔就能加自己的功能(控制台按鈕、上方數字、底列、卡片狀態、Slack 指令與按鈕),kit 更新不會蓋掉。放在 `personal\plugins\` 或 `butler.cfg` 的 `plugin_dirs`;`plugins=off` 全部關掉;插件出錯不影響其他功能。寫法見 `docs\reference\plugins.md`。
- **關窗後自動註銷**:控制台「關閉」流程結束後,同時符合五項就自己刪掉 `ACTIVE_WINDOWS.md` 那一列、不叫醒管家:
  1. 視窗正常結束;
  2. 報告已歸檔;
  3. 沒有未結 request;
  4. 沒有未讀 reply;
  5. 工作目錄沒有未 commit 改動、也沒有未 push 的 commit。

  只差報告還沒歸檔時會等,最多 30 分鐘;其他情況照舊寫 PANEL 通知管家。紀錄在 `coordination\live\auto-deregister.log`。
- **卡片提醒**:長時間或高花費的窗顯示 🟡/🔴「建議寫交接、換新窗」;顧問、分析類的窗用 Opus 時顯示「💡 可改 Sonnet 省額度」。只是提醒,門檻在 `coordination\live\reminders.cfg`。
- `/validation-day` 驗收日指令。
- 工作窗的 primer 寫明 Slack 核准的範圍與界線。

### 修正
- 用 `butler-update.ps1 -Print`(管家代跑或手動)更新時,一定判成失敗並自動還原(控制台的「更新」按鈕不受影響):`-Print` 印出的紀錄被當成 setup 的結束碼。

## v0.1.2(2026-12-01)
修正版,建議 v0.1.1 以前的都更新。

### 修正
- **不可逆指令攔截漏洞**:`git` 與子指令中間夾全域選項時(例如 `git -C <資料夾> branch -D`、`git -c <設定> push`、`git --git-dir=<路徑> push`),以及 `git branch --delete`、`git update-index --cacheinfo 160000`,原本都不會跳確認。現在都會要你在窗內按允許。
- **管家每 30 分鐘被叫醒一次**:開機程序原本用 Monitor 工具監看新報告,它 30 分鐘就到期,每次到期都會叫醒管家重掛,很耗額度。改成背景監看 `core/tools/butler-inbox-watch.sh`:有沒提醒過的新檔才叫醒一次,每個檔只提醒一次,留在原地等你決定的 request 也不會一直叫醒。已經開著的管家窗,下次開機(`/boot`)才會換成新做法;想馬上換,跟管家說「改用背景監看」。
- 更新後 `.claude\settings.json` 的開機提示還是舊版:現在 setup 會換掉自己寫的那一行開機提示,其他設定照舊保留。

## v0.1.1(2026-11-30)

### 新增
- 控制台的新版本提醒:一天查一次,有新版時上方出現「🆕 新版」,點一下看版本說明和更新方法;只提醒,不會自動下載或更新。git 安裝用 `git ls-remote` 查標籤,zip 安裝查 GitHub Release。`personal\butler.cfg` 的 `update_check=off` 可以關掉。
- 一鍵更新:新版提醒的說明框多了「更新」按鈕,按了才做。git 安裝跑 `git pull --ff-only`;zip 安裝從 GitHub Release 下載 zip,核對 `.sha256` 與版本號、先備份被覆蓋的檔案,失敗就自動還原;完成後問你要不要重開控制台。`update_install=off` 可以拿掉按鈕。
- 版本號改成只寫在根目錄的 `VERSION` 檔(setup 與控制台都讀它)。
- 維護者發版步驟(`docs/reference/release.md`)。

### 修正
- 重跑 `setup.ps1` 會把 `personal\butler.cfg` 裡手改的設定(例 `show_codex`、`window_tag`)洗掉:現在只更新它自己管的 6 項,其他保留。
- 用 `setup.ps1 -Zip` 更新時,專案資料夾會被改成安裝資料夾的上一層:現在沿用原本的設定。
- 更新後 exe 沒有重編(新檔的時間比 exe 舊),或 exe 正在執行時換不掉:改成比對原始碼內容,執行中的 exe 先改名再放新的。

## v0.1.0(2026-11-30)
第一個可以安裝的版本。

### 新增
- 管家視窗(`CLAUDE.md` + 13 個 skill)與控制台:開窗、收報告、看誰在等你、停靠、關窗流程。
- 帳號接力:存多個帳號,用完自動換;特殊帳號(`protected.cfg`)不會被自動選到。
- `setup.ps1`:`-Ask` 問 6 題安裝、`-WhatIf`、`-Doctor` 健檢、`-Addon`、`-Uninstall`;改 Claude 設定前先備份,只新增。
- `personal\butler.cfg`:管家名稱、預設 model、Claude 設定資料夾、自動換帳號門檻集中在一處。
- 指定 Claude 設定資料夾(`-ConfigDir`):可以試裝,不動平常的 Claude。
- 附屬功能:桌面提醒角色、Slack(推手機、傳話、任務看板、核准第 1 階段)、Codex、Gemini。
- 說明書:開始使用、操作指南、參考、原理(含資安風險與注意事項)、疑難排解。
- 維護者用 `.githooks`:擋非 noreply 信箱。
