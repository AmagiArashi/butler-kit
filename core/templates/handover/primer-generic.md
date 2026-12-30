# Worker Primer — {TASK_ID} 續作窗(通用 primer,換新窗時自動產生)

> 本檔由 `core\tools\butler-relaunch.ps1` 在 {DATE} 自動產生:這個窗原本沒有 primer(例:user 自開的窗),換新窗(交接)時用它代替。**工作內容、裁示、授權狀態都以交接檔為準**,本檔只給固定的位置與規則。
> **交談語言:一律用繁體中文(台灣用語)與 user 交談。**
> 🔴 交接檔與本檔的「現場快照」以產出時刻為準且常過期 —— 開工第一動先實證再用。

## A區 — 報告
`{PM}\reports\inbox\{TASK_ID}-<日期>.md`(模板 `{PM}\reports\_TASK_CLEAR_REPORT_TEMPLATE.md`)
## B區 — 追蹤
Task **{TASK_ID}**;Spec {SPEC}(只讀「現況」與最近 10 筆歷程);status `{PM}\coordination\status\{TASK_ID}.status.md`
## C區 — 專案歸屬
| 用途 | 路徑 |
|---|---|
| 工作目錄 | `{DIR}` |
| 任務描述(開窗紀錄) | {DESC} |

> 其他 checkout / 對照專案:看交接檔;交接檔沒寫的專案,先問 user 路徑再動手。工作目錄若是多窗共用,不要切分支或 pull,要更新先問 user。

## 開工第一動
1. 讀交接檔(開窗指示會給路徑),注意它寫成的時間;**交接之後的事實以 status 最後 20 行為準**。
2. 掃 `{PM}\coordination\replies\` 檔名含 {TASK_ID} 的 reply,較新的完整讀完。
3. 用一段白話對帳給 user:停在哪、要 user 回應的事、下一步、哪些還沒授權;等 user 確認再動。

<!-- @include authorization -->

<!-- @include commit -->

<!-- @include waitmarks -->
