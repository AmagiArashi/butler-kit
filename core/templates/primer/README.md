# primer 模板庫

- 5 份型態模板:`bugfix` `consultant` `doc` `feature` `tool`。只含該型態專屬內容。領域專屬型態(例如某種轉製流程)放 `personal/templates/` 或 addon 的 `templates/`。
- 常備鐵則抽成 `_inc-*.md`,模板內以 `<!-- @include 名稱 -->` 引用;`<!-- @include? 名稱 -->` = 選用,找不到就略過:

| include | 內容 | 位置 |
|---|---|---|
| `authorization` | 續作指令處理、結窗分支清理、與管家通訊、「繼續」不等於授權、特殊帳號 | 本資料夾(必要) |
| `commit` | 交付順序(開發→驗收→commit→push)+ commit message 紀律 | 本資料夾(必要) |
| `waitmarks` | ⏳ 🖼 等待標記 | 本資料夾(必要) |
| `codex` | Codex 生圖規則 | `addons/codex/templates/`(選用) |
| `slack` | Slack 核准與留言的授權界線 | `addons/slack/templates/`(選用) |
| `personal` | 個人 / 領域常備規則 | `personal/templates/_inc-personal.md`(選用) |
| `base` | 通訊、git、修錯 | **不寫進模板**:工作目錄沒有 `CLAUDE.local.md` 時由 butler-launch 自動附在 primer 最後 |

- **找檔順序**:`core/templates/primer` → `addons/*/templates` → `personal/templates`,先找到的為準(核心鐵則不會被覆蓋)。
- **`{PM}`**:primer 與 include 內的 `{PM}` 由 butler-launch 換成管家資料夾的實際路徑。
- **展開時機**:`core/tools/butler-launch.ps1` 開窗前把 primer 內的 include 行就地展開(worker 讀到的是單一完整檔)。必要的 include 檔不存在會拒開。
- **改一條鐵則 = 只改對應的 `_inc-*.md`**,不要回頭改模板。
- 不經 butler-launch 開窗時,primer 內的 include 行不會展開 —— 不要手組 wt 指令。
