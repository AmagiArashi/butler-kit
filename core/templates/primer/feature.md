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

## 型態:Feature 開發(規格驅動)
- **起手=規格完整性檢查**:通讀規格,匡列缺漏/矛盾/未定參數(標 user補/外部補/程式決策)→ 清單回報 → 補齊才進實作。
- 分支/WIP 現況先核對(勿棄他人 WIP)。
## 規格
{SPEC_PATH}
## 產出
缺漏矛盾清單 → (拍板後)實作 + 驗證 + commits。

<!-- @include authorization -->

<!-- @include commit -->

<!-- @include waitmarks -->

<!-- @include? codex -->
<!-- @include? slack -->
<!-- @include? personal -->
