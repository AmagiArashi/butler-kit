---
name: sediment
description: 完整沉澱(觸發詞「沉澱」)。封存+歸檔+刷新+記憶。
---
1. Done:確認 board 沒有 Done/Closed 列,有就搬 `DONE_ARCHIVE.md`(更新計數);board 不留。
2. PENDING:已決搬「歷史已決」;新冒未決補 Open(照寫作規範)。
3. `VALIDATION_QUEUE.md` + ACTIVE_WINDOWS 刷新(board 上殘留的 Review 列搬進 QUEUE);INBOX 快篩(驗收→QUEUE/沉澱→沉澱桶)。
4. 記憶:本期新教訓(user feedback/流程坑)寫 memory + MEMORY.md 索引。**沉澱只產生提案,不自動分享 memory、不 push;機密不進任何檔。**
5. **長度門檻(只提醒,不自動搬)**:數值取自 `personal/butler.cfg`,沒設就用預設。超過的**只列清單給 user 裁示**,不自行搬動、不自行結案:
   - `INBOX.md` 超過 `limit_inbox_lines`(預設 150 行)、`VALIDATION_QUEUE.md` 超過 `limit_vq_lines`(預設 300 行):列出可搬走的已驗收 / 已結段落,user 同意後才搬(只搬不刪)。
   - `TASK_BOARD.md` 有列 Next Action 最後日期超過 `limit_board_days`(預設 30)天沒動:列清單請 user 逐列裁示(結案 / 保留 / 併入)。
   - `coordination\status`、`replies`、`tmp` 裡已結任務的檔 → `core\tools\butler-archive.ps1 -Task T-xxx`(先試算再 `-Apply`);批次整理前(有開本機歷史庫時)先 `butler-history.ps1 -Snapshot -Why "sediment"`。
   - **若派 subagent 動檔**:照 `CLAUDE.md`「派 subagent 改檔的三條規則」(不用與內建 alias 同名的 function、先在複本上跑、備份放被改資料夾之外)。
6. 回報:封存數/歸檔數/現況一頁。
