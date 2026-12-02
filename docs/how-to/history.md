# 打開本機歷史庫(改壞了可以還原)

看板、任務、status、reply、`personal\` 每次收報 / 結窗自動存一版。哪天整份看板被改壞或誤刪,可以拿回之前的版本。**預設關。**

- 只存在本機的 `.butler-history\` 資料夾,不上傳、不加遠端、不 push。
- 不是本工具包自己的 git:`.gitignore` 已排除它,用 git 安裝的人 `git status` 不會變髒,更新也不會碰到它。
- 存的只有:`TASK_BOARD.md`、`ACTIVE_WINDOWS.md`、`PENDING_DECISIONS.md`、`VALIDATION_QUEUE.md`、`INBOX.md`、`DONE_ARCHIVE.md`、`tasks\`、`coordination\status\`、`coordination\replies\`、`personal\`。檔名含 token、`.key`、`.pem`、`.pfx`、`.credentials.json`、`.env` 的一律不存。

**開始前**
- [ ] 這台電腦有 Git for Windows(hooks 本來就需要它)

**大約需要**:1 分鐘

## 步驟
1. 打開:二選一
   - 重跑 `setup.ps1 -Ask`,第 7 題回答 `y`;或
   - `setup.ps1 -Yes -History on`;或直接在 `personal\butler.cfg` 加一行 `history=on`。
   **做到了**:`setup.ps1 -Doctor` 的「本機歷史庫」那列顯示「開」。
2. 不用再做什麼。管家收報、結窗時會自動存一版(沒有改動就不存)。想手動存一版:
   `powershell -NoProfile -File core\tools\butler-history.ps1 -Snapshot -Why "手動"`
   **做到了**:印出 `history: saved <編號> …`;第一次會建立 `.butler-history\`。

## 看有哪些版本
`powershell -NoProfile -File core\tools\butler-history.ps1 -List -File TASK_BOARD.md`
每列是「編號 時間 原因」。不加 `-File` = 列全部。

## 還原一個檔
`powershell -NoProfile -File core\tools\butler-history.ps1 -Restore TASK_BOARD.md -At <編號>`
- `-At` 可以給編號,或時間(例 `-At "2026-12-01 18:00"` = 那個時間點以前最後一版);不給 = 最近一次存的版本。
- 不會刪任何東西:現在的檔先複製成 `TASK_BOARD.md.before-restore-<時間>`,再寫回舊版。確認沒問題後,那份複本要不要留由你決定。

## 關掉
把 `personal\butler.cfg` 的 `history=on` 改成 `history=off`(或 `setup.ps1 -Yes -History off`)。已存的版本留在 `.butler-history\`,不要了可以自己刪掉整個資料夾。
