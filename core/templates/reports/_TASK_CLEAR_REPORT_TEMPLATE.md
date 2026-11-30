# Task Clear Report

## Task ID

T-xxx

## Task Title

<任務名稱>

## Result

<Done / Review / Partial / Blocked / Dropped 擇一>

## Time Spent

<例:1h 20m>

## Summary

<本次完成內容的簡短說明,2~5 句>

## Done Items

- <已完成項目,逐條>

## Changed Files

- <已異動檔案,含完整路徑;若無異動寫「無」>

## Commits(必填;無 commit 寫「無」)

> 順序:開發 → 驗收 → commit → 全部完成後等授權 push。每顆 commit 都要對得到一筆驗收。

| Repo / 分支 | Hash | 主旨 | 驗收方式(自證+證據 / user 確認 / 待外部環境驗) | push 狀態(已推 / 待授權 / 已推待驗) |
|---|---|---|---|---|
| | | | | |

## Verification

請勾選已驗證項目;若為「部分驗收」(例:改動影響多個專案,只跑了一兩個),勾 `Partial` 並在下方備註說明:

- [ ] Compile passed
- [ ] Unit tests passed
- [ ] Run / play-through checked(實際執行過)
- [ ] Manual QA flow checked
- [ ] **Partial verified**(部分驗收 — 請在下方備註說明哪些跑了 / 哪些沒跑 / 為什麼)
- [ ] Not verified

**Partial 備註:**
<例:共用層改動影響 A/B/C 三個專案,只跑了 A(log 驗證 OK),B/C 未跑因環境不可用;建議拆 follow-up 補驗收>

## 領域健檢(選用)

> 若 `personal/RULES.md` 定義了進測 / 交付前的健檢清單,在此附結果與 waiver;沒有就寫「N/A」。

## Remaining Issues

- <仍待處理項;若全部完成寫「無」>

## New Findings

- <過程中發現、但不在任務範圍內的事項;將被管家評估是否拆 follow-up>

## Suggested Follow-up Tasks

| Suggested ID | Title | Priority | Reason |
|---|---|---|---|
| T-NEW | | | |

(若無 follow-up,寫「無」)

## Blockers

- <被阻塞的項目(管家記在任務板 Blocker 欄);若無寫「無」>

## Risk

- <潛在風險;若無寫「無」>

## Process Feedback

<本次流程哪裡卡、哪裡順,用來疊代 skill 與 prompt 模板。例:>
- 卡點:Worker Prompt 的「禁止修改範圍」太寬,差點誤改 CommonAssets
- 順暢:report 寫入 reports/inbox/ 流程簡單,不用複製貼上

## Manager Update Suggestion

- **Status:** <建議 Manager 將本任務狀態更新為>
- **Reason:** <原因>
- **Next Action:** <下一步建議>
