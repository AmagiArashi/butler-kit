---
name: resume-workers
description: 重開機或視窗全死後,把 worker 窗用 claude --resume 接回原 session(保留完整上下文),優先於 primer 續作窗。口語同義:「重開機了」「把窗接回來」「視窗都死了」。
---
開窗屬動 user 視窗 ⇒ **第 4 步前先把清單給 user 看,拿到 OK 才開**。

1. **先更新 `coordination/manager-peer.txt`**(本 session 的 peer 名;見 `/boot` 第 1 步)。
2. **找候選**:`ACTIVE_WINDOWS.md` 現行列 + `coordination/live/*.session`(內有 `cwd=`、`transcript=`、`sock=`)。
   - session id = live 檔名;`transcript=` 指向 `~/.claude/projects/<cwd 轉 dash>/<sid>.jsonl`。
   - live 檔不在時:到該 projects 目錄找當天修改的 `*.jsonl`,grep `T-xxx` 出現次數對應任務。
   - **transcript 在重開機後仍在寫入 = user 已自行接回,不重開**。
3. **查現場**:各窗 cwd 的 `git status`(含 submodule)確認未 commit 成果還在;讀 transcript 最後幾則判斷停在哪。
4. **列清單給 user**(T 號 / 專案 / session id 前 8 碼 / 停在哪 / 有無未 commit)→ user OK 後逐窗:
   `powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-launch.ps1 -Task T-xxx -Project <專案代號|PM> -Model <原 model> -Resume <完整 session id> [-Dir <原 cwd>] [-Desc "一句話"] [-Kind <原型態>]`(`-Kind` 取 `ACTIVE_WINDOWS.md` 該列的 `kind=`;是 `?` 就不帶)
   - `-Dir` 必須是該 session **原本的 cwd**(`personal/projects.csv` 預設目錄以外才需要帶)。
   - 🔒 該 session 列在 `coordination/live/accounts/special-windows.cfg` ⇒ **必帶同一個 `-Account <名稱>`**(session 紀錄在特殊設定目錄,不帶會找不到);清單上標 🔒 給 user 看。沒列名的窗**一律不帶** `-Account`。
   - butler-launch 已處理:清 child-session 環境變數、起手訊息要求對帳 status/replies、回報「T-xxx online (resumed)」、聲明不構成授權。
5. **收到 online (resumed)** ⇒ 把新的 `from=` 地址更新到 `ACTIVE_WINDOWS.md` 該列 📮(重開後地址全換)。
6. **transcript 不存在的窗**才用 primer 開續作窗:先掃 `coordination/replies/` 列「未清償交辦清單」進 primer。
7. 死窗的 `coordination/live/` 殘檔:列給 user,**user 確認後**才清(`core\tools\butler-live.ps1 -Prune`)。
