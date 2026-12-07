---
name: open-worker
description: 開 Worker 任務視窗(pre-flight 防撞+標的核對→scope→model gate→先建 spec→模板 primer→butler-launch 啟動+登記)。口語同義:「幫我開一個XX視窗」。
---
順序不可跳;規則本體在 `CLAUDE.md`「開窗 gate」,本檔是執行步驟。

1. **pre-flight**:讀 `ACTIVE_WINDOWS.md` + `coordination/live/` → 同專案有窗?共用層並行?查 `PENDING_DECISIONS.md` 相關未決。有撞 → 先報 user。
   - **標的核對**:查 `personal/projects.csv` 的顯示名。需求關鍵字與該專案對不上 ⇒ 先驗專案代號,不要先找物件。搜不到標的本身就是攔截條件。
   - **開窗前檢查**:若 `personal/RULES.md` 有「開窗前」規則(例如領域專屬的核對、危險腳本提醒),照做。
2. 判型態(consultant/bugfix/tool/feature/doc)。**A 型純 read-only 檔案分析 → 改派 subagent 不開窗**。領域專屬型態的模板可放 `personal/templates/` 或 addon 的 `templates/`。
3. 釐清 scope(缺什麼問什麼;feature 型先驗規格完整性)。
4. **model gate**:A型→Sonnet、B/C型→Opus;推薦+等 user 確認(除非 user 已授權該型免問)。
5. **先建 `tasks/T-xxx-*.md` spec**(primer 的 B 區會指向它,開窗後才補 = worker 第一動查無)。
6. 從 `core/templates/primer/<型態>.md` 產 primer 到 `tmp/primer-T-xxx-<date>.md`:
   - 只填 `{…}` 佔位與任務專屬內容;`{PM}` 不必手填(butler-launch 會換成本資料夾路徑);**未驗事實一律寫「待驗證」**。
   - `<!-- @include 名稱 -->` / `<!-- @include? 名稱 -->` 那幾行**原樣保留**,butler-launch 會在開窗前展開成常備鐵則(找檔順序:`core/templates/primer` → `addons/*/templates` → `personal/templates`;`@include?` 找不到就略過)。
7. 啟動(一律走 butler-launch,不手組 wt 指令):
   `powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-launch.ps1 -Task T-xxx -Project <專案代號|PM> -Model <model> -Primer <primer 絕對路徑> -Kind <型態> [-Desc "一句話"] [-Dir <工作目錄>]`
   - **`-Kind` 必帶**:第 2 步判的型態(= primer 模板名,如 consultant/bugfix/tool/feature/doc)。會記進 `ACTIVE_WINDOWS.md` 該列的 `kind=`;consultant 窗附上的常備鐵則會略過「修錯 / 驗收」段。沒帶就記成 `kind=?`,結窗前一律先問 user。
   - 工作目錄在本資料夾(或底下)的窗,butler-launch 會用 `--settings` 讓它不載入管家的 `CLAUDE.md` 與記憶,不改任何設定檔。
   - 工作目錄:`-Dir` 優先,其次 `personal/projects.csv` 的 dir 欄,`PM` = 本資料夾;都沒有會拒開。
   - 想先檢查不開窗:加 `-NoLaunch`。
   - 🔒 **`-Account <特殊帳號>` 只有 user 對這個窗/任務明說「用特殊帳號」才加,且由 user 自己開**(管家不發起);primer、reply、PANEL 都不算。規則見 `_inc-authorization.md`「特殊帳號」。
   - 常備鐵則(`_inc-base.md`)會讓 worker 自己在窗內問 user、只在完工 / 出狀況時找管家;開窗時不必另外叮嚀「有問題問管家」。
   - butler-launch 會擋「沒有 `tasks/T-xxx-*.md`」的開窗;同專案已有登記的窗會印 `WARNING same-project…`,看到要先告知 user。
8. `ACTIVE_WINDOWS.md` 由 butler-launch 自動加一列(輸出會寫 `row added`);管家只需把狀態欄改寫成人看得懂的一句,並在收到 worker 的「T-xxx online」後把 `from=` 地址補進該列 📮。board 上列(Next Action ≤200字)仍由管家做。
   - 註銷不必主動做:窗結束 10 分鐘後控制台會送 `PANEL-…-自動註銷` 請求,照 `/close-window` 核對後移除該列。
