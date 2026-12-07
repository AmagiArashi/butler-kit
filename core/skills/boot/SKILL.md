---
name: boot
description: 管家開機程序(新 session 第一動):更新 manager-peer、報 in-flight、未收報告、未決與可驗摘要、啟動背景監看、報 model。口語同義:「開機」「管家上線」。重開機後窗全死改用 /resume-workers。
---
規則本體在 `CLAUDE.md`「開機程序」。照順序做,最後一則彙整回報,不逐步打斷 user。

1. **peer 名**:`ListAgents` 第一行「This session is …」→ 寫進 `coordination/manager-peer.txt` 第一行;**第二行寫 `pipe=<本 session 的 cc-msg 管道>`**(`coordination/live/<本 sid>.session` 的 `sock=`;控制台靠它認出哪個是管家窗,同資料夾的測試窗不會被誤認)。新開的 worker 靠第一行回報上線,**先做這步**。
2. **個人規則**:`personal/RULES.md` 存在就讀一次(開窗前 / 收報時 / 結窗前 / push 前 各段在對應 skill 步驟照做)。
3. **in-flight**:讀 `ACTIVE_WINDOWS.md` 現行列 + `coordination/live/*.state`(`state=closed` 的略過)→ 列出每窗:T 號、專案、狀態、在等什麼。
   - live 有、登記表沒有(或相反)⇒ 列為「待對帳」,不要自行刪 live 檔。
   - 多數窗的 pipe 已失效(剛重開機)⇒ 提示改跑 `/resume-workers`。
4. **待處理量**:`reports/inbox/` 檔數、`coordination/requests/` 檔數(該目錄剩下的 = 還沒處理完的)。
5. **PENDING_DECISIONS** Open 前幾項(只讀到「## 歷史已決」之前)、**VALIDATION_QUEUE**「現在就能驗」摘要。
6. **啟動背景監看**:用 Bash 的 `run_in_background` 跑 `bash {PM}/core/tools/butler-inbox-watch.sh`(`{PM}` 換成本資料夾,斜線用 `/`)。
   - 它每 30 秒看一次 `reports/inbox/` 與 `coordination/requests/`;出現沒提醒過的新檔才結束,這時你會被叫醒一次。叫醒後照輸出跑 `/process-reports` 或 `/reply-request`,**處理完再啟動一次**。
   - 每個檔只提醒一次:留在原地等 user 決定的 request 不會再叫醒你。重複啟動也沒關係,舊的會自己退出。
   - **不要用 Monitor 工具**:它 30 分鐘就到期,每次到期都會叫醒你重掛,一天最多 48 次,大多是快取已冷的叫醒,很耗額度。
7. **報 model**:重啟後可能被 pin 到別的 model;管家預設 Opus,不是就提醒 user 切回。
8. 回報格式:一段「現在有誰在等你、等什麼」放最前面(只讀 `live/*.state` 與 status 最後一行 / `DECISION:` 行,不讀整份檔),其餘用表。

## 管家換窗節奏(建議,非規定)
- **跨日或對話已很長時,建議開新的管家 session 跑 /boot**;不換也可以。狀態都在 SoT 檔,換窗不丟資料。
- 舊管家窗收工前:把當天未轉告 user 的事、進行中的分析寫進 `coordination/status/manager.status.md` 末段「HANDOVER」,新窗 /boot 時讀它最後 20 行。
- 管家讀檔紀律:status/log 只讀最後 3~5 行或 grep 關鍵字;報告只讀第一段;大檔(長報告、長 log)交 subagent 讀、只帶結論回來。
