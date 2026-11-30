---
name: boot
description: 管家開機程序(新 session 第一動):更新 manager-peer、報 in-flight、未收報告、未決與可驗摘要、重掛 Monitor、報 model。口語同義:「開機」「管家上線」。重開機後窗全死改用 /resume-workers。
---
規則本體在 `CLAUDE.md`「開機程序」。照順序做,最後一則彙整回報,不逐步打斷 user。

1. **peer 名**:`ListAgents` 第一行「This session is …」→ 寫進 `coordination/manager-peer.txt`(只一行)。新開的 worker 靠它回報上線,**先做這步**。
2. **個人規則**:`personal/RULES.md` 存在就讀一次(開窗前 / 收報時 / 結窗前 / push 前 各段在對應 skill 步驟照做)。
3. **in-flight**:讀 `ACTIVE_WINDOWS.md` 現行列 + `coordination/live/*.state`(`state=closed` 的略過)→ 列出每窗:T 號、專案、狀態、在等什麼。
   - live 有、登記表沒有(或相反)⇒ 列為「待對帳」,不要自行刪 live 檔。
   - 多數窗的 pipe 已失效(剛重開機)⇒ 提示改跑 `/resume-workers`。
4. **待處理量**:`reports/inbox/` 檔數、`coordination/requests/` 檔數(該目錄剩下的 = 還沒處理完的)。
5. **PENDING_DECISIONS** Open 前幾項(只讀到「## 歷史已決」之前)、**VALIDATION_QUEUE**「現在就能驗」摘要。
6. **重掛 Monitor**:盯 `reports/inbox/` 與 `coordination/requests/` 新檔 → 觸發 `/process-reports`、`/reply-request`。
7. **報 model**:重啟後可能被 pin 到別的 model;管家預設 Opus,不是就提醒 user 切回。
8. 回報格式:一段「現在有誰在等你、等什麼」放最前面,其餘用表。
