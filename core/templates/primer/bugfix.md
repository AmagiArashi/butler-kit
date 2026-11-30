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

## 型態:Bug 修復
- **起手=請 user 描述症狀+重現+撈 log(或 logs_drop 最新檔)→ log 定位 → 回報 RC+修法方向 → 拍板才動 code。**
- 對照家族基準(primer 下方列出的既往同型案)。
## 家族基準
{FAMILY_CASES}
## 產出
RC(log 證據)+ 修法 + 連帶驗證 + commits(每顆附驗收方式;未 push 註明)+ 需外部環境才能驗的項標明。

<!-- @include authorization -->

<!-- @include commit -->

<!-- @include waitmarks -->

<!-- @include? codex -->
<!-- @include? slack -->
<!-- @include? personal -->
