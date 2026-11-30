# 版本紀錄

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
