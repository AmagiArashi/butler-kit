---
name: status-brief
description: 全局狀態簡報(隨叫;同 boot-briefing)。口語同義:「現在狀況」「還有什麼待處理」。也處理「用量」「額度還剩多少」這類查詢。
---
**只問用量時**(「用量」「額度」「還剩多少」):只跑下面這行,用一兩句話回覆各家 5 小時/7 天百分比與多久後重置;`as of` 很舊就照實說是舊數字。
`powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-usage.ps1`

**問全局狀況時**:
只讀各窗 `coordination/live/*.state`、status 最後一行與 `DECISION:` 行,不讀整份檔。輸出四塊,各≤5行:
1. **在飛**:ACTIVE_WINDOWS+status(窗/狀態/等誰)。
2. **待收**:reports/inbox 數 + coordination/requests 未回數。
3. **等決策**:PENDING Open 條目。
4. **可驗**:VALIDATION_QUEUE 摘要(按前置分「現在就能驗」/「等環境」)。
