# Worker Primer — {TASK_ID} {標題}

> 常備鐵則分兩處:授權、commit 等在本檔下方;通訊、git、修錯在工作目錄的 `CLAUDE.local.md`(該目錄沒有此檔時,butler-launch 會把同樣內容附在本檔最後)。其餘只含任務專屬內容。
> **交談語言:一律用繁體中文(台灣用語)與 user 交談。**
> 🔴 primer 內任何「現場/分支快照」以產出時刻為準且常過期 —— 開工第一動先實證再用。
> 下稱 PM = `{PM}`(butler-launch 開窗時自動換成管家資料夾路徑)。

## A區 — 報告
`{PM}\reports\inbox\{TASK_ID}-{DATE}.md`(模板 `{PM}\reports\_TASK_CLEAR_REPORT_TEMPLATE.md`)
## B區 — 追蹤
Task **{TASK_ID}**;Spec `{PM}\tasks\{SPEC}.md`
## C區 — 專案歸屬
| 用途 | 路徑 |
|---|---|
| 工作目錄 | `{WORK_DIR}` |
{C_EXTRA}
| 🔴 其他 checkout / 對照專案 | {OTHER_CHECKOUTS} —— 無則寫「本案無」 |

> user 提到上表以外的專案時,先問路徑再動手。某個磁碟掃不到不代表不存在。

## 任務
{任務描述}

## 型態:顧問/盤點(read-only)
- **不動 code/asset**;發現問題列建議不修。
- 起手若標的不明 → 先請 user 點明再盤,別憑猜。
## 收尾
- 本窗是顧問/討論型:**寫完工報告、傳完工訊息給管家之前,先在窗內問 user「討論可以結束了嗎?」**。user 說結束才標 Done。
- user 沒說結束 ⇒ 報告標「階段報告」,**不傳完工訊息給管家**,繼續等 user。
## 產出
現況盤點 + 關鍵 `file:line` + 問題/建議清單(標 user補/外部補/程式決策)。

<!-- @include authorization -->

<!-- @include commit -->

<!-- @include waitmarks -->

<!-- @include? codex -->
<!-- @include? slack -->
<!-- @include? personal -->
