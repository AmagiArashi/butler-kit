# personal.example — 個人層範本

把這個資料夾**複製成 `personal\`**(`setup.ps1` 第一次安裝會自動複製),再改成你自己的內容。
`personal\` 已列在 `.gitignore`,**不會進 git**;要備份請自己另外處理,且不要放 token / 密碼。

| 檔 | 誰讀 | 放什麼 |
|---|---|---|
| `butler.cfg` | 所有工具(`core/tools/butler-config.ps1`) | 管家名稱、預設 model、Claude 設定資料夾、專案資料夾、自動換帳號門檻。`setup.ps1` 產生 |
| `RULES.md` | 管家(開機讀一次)、worker(base 規則指向它) | 你/你的領域專屬規則,依「開窗前 / 收報時 / 結窗前 / push 前」分段。只能**加嚴**核心規則 |
| `projects.csv` | butler-launch、控制台、狀態列 | 專案清單 `project,name,dir`:專案代號、顯示名、工作目錄(butler-launch 的預設 `-Dir`) |
| `shared-layer.txt` | butler-hook.sh | 「共用層」路徑樣式 `標籤=glob`,有窗改到就記事件,控制台「協作風險」顯示多窗並行 |
| `git-subdirs.txt` | 控制台背景收集 | 每個專案底下要另外查分支 / 未 push 的子 repo 相對路徑(一行一個) |
| `usage-accounts.csv` | butler-usage.ps1 | 用量表的帳號顯示名 `provider,key,label` |
| `templates/_inc-personal.md` | butler-launch | 會被附進每份 primer 的個人常備規則(`<!-- @include? personal -->`) |
| `templates/<型態>.md` | 管家 | 領域專屬的 primer 型態模板 |
| `skills/` | `setup.ps1` | 領域 skill;安裝時一併放到 `.claude/skills/` |

不放這裡的東西:
- **帳號登入資料**:在 Claude 設定資料夾(預設 `~\.claude`)與它旁邊的 `-accounts`、`-special` 資料夾(預設 `~\.claude-accounts`、`~\.claude-special`),工具不搬、不讀 token。**所有帳號(一般、特殊)都是個人資料,不上傳、不跨電腦共用,每人自己新增管理。**
- **特殊帳號名單**:`coordination\live\accounts\protected.cfg`(執行資料,一行一個帳號名;控制台「+ 帳號」勾「特殊帳號」會自動加)。
- **Slack token**:`%USERPROFILE%\.butler-slack\`。
