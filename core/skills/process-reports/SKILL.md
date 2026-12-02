---
name: process-reports
description: 收報+mini-sediment(背景監看叫醒或 user 叫)。口語同義:「請檢查報告」。
---
0. **只讀報告第一段**:結果 / user 裁示 / 留給管家的事。第一段沒有留給管家的事 ⇒ 不往下讀,細節留 tasks 與 commit。第一段缺這三件 ⇒ 回請 worker 補。user 裁示(含 status 的 `DECISION:` 行)在結窗時搬進 `tasks/T-xxx` 歷程。
1. 掃 `reports/inbox/`,逐份:讀(第一段)→ 移 `reports/processed/`(同名已存在就加 -b/-c 後綴)→ follow-up 分流(驗收類→`VALIDATION_QUEUE.md`;doc 沉澱→沉澱桶;其餘→INBOX 帶 P 級)。
2. board 更新:狀態+摘要(≤200字);完整歷程 append 進 `tasks/T-xxx.md`「## 歷程」。Done/Closed→立即搬 `DONE_ARCHIVE.md`(Result Note 完整),board 不留;Review 列→搬 `VALIDATION_QUEUE.md`,board 不留。
3. 同步 `ACTIVE_WINDOWS.md`(關窗即移除該列)+ `coordination/status`。
4. **mini-sediment**:PENDING 已決搬歷史;檢查 board 有沒有殘留的 Done / Review 列,有就搬走。
5. **收報時檢查**:若 `personal/RULES.md` 有「收報時」規則(例如領域專屬的稽核結果、健檢 gate),逐份核對;缺則回請補。
6. **完工報告 ⇒ 立刻跑結窗檢查**:讀完某窗的完工報告後,接著照 `/close-window` 逐項檢查;全過就由管家自己關窗(不先問 user),缺口才列給 user。未完工的中途報告不關。
7. 回報 user:每份一行重點(自動關掉的窗註明「已關」)+ 等 user 的事項清單。

## 收報核對:交付順序
- 報告有 commit 時,核對 commits 表每一顆都填了「驗收方式」(自證附證據 / user 確認 / 待外部環境驗)與「push 狀態」(已推 / 待授權 / 已推待驗)。缺或對不到驗收紀錄 ⇒ 回請補。
- 「待授權」的 commit 彙整成一份清單給 user 一次問;「已推待驗」的記進 `VALIDATION_QUEUE.md`。規則本體在 `core/templates/primer/_inc-commit.md`。

## 收完之後
這次是背景監看叫醒的 ⇒ 處理完用 Bash `run_in_background` 再啟動一次 `core/tools/butler-inbox-watch.sh`(見 `/boot` 第 6 步)。
