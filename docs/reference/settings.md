# 設定值

## personal\butler.cfg
`setup.ps1` 產生,一行一個 `名稱=值`,`#` 開頭是註解。手改後要重開控制台與管家窗。

| 名稱 | 預設 | 可填什麼 | 說明 | 範例 |
|---|---|---|---|---|
| `manager_name` | 管家 | 任何名字 | 管家視窗的名字(視窗標題、控制台顯示、任務代號) | `manager_name=總管` |
| `default_model` | `opus` | Claude Code 的 model 名 | 開新窗沒指定時用的 model | `default_model=sonnet` |
| `claude_config_dir` | `%USERPROFILE%\.claude` | 資料夾路徑 | Claude Code 設定資料夾。不是預設時,開窗會帶 `CLAUDE_CONFIG_DIR` | `claude_config_dir=C:\Users\<你>\.claude-butlertest` |
| `projects_root` | butler-kit 的上一層 | 資料夾路徑 | 你的專案放哪 | `projects_root=C:\work` |
| `auto_switch` | `on` | `on`、`off` | 帳號用完自動換(沒有 `auto.cfg` 時的預設) | `auto_switch=off` |
| `switch_at` | `100` | 50~100 | 用到幾 % 算用完;100 = 被拒才換 | `switch_at=95` |
| `approve_moves` | `on` | `on`、`off` | 換帳號時,先替一般帳號回答 Claude Code 的「This session belongs to another account」,開著的窗不會停下來等你按。特殊帳號永遠不包含在內。`off` = 每個窗自己確認(已寫進 `.claude.json` 的同意不會收回) | `approve_moves=off` |
| `accounts_dir` | 見說明 | 資料夾路徑 | 存帳號登入的地方。預設:設定資料夾是預設時 `%USERPROFILE%\.claude-accounts`,否則 `<設定資料夾>-accounts` | (通常不用填) |
| `show_codex` | `auto` | `auto`、`on`、`off` | 控制台顯示 Codex 用量與「⚙ Codex 帳號」。`auto` = 這台電腦登入過 Codex 就顯示;還沒登入過時只顯示「+ Codex」,點了從控制台登入。`off` = 完全不顯示 | `show_codex=off` |
| `codex_slots_dir` | `%USERPROFILE%\.codex-slots` | 資料夾路徑 | 第二個以後的 Codex 帳號放在這裡,一個帳號一個資料夾(見[打開 Codex 功能](../how-to/addon-codex.md#多個-codex-帳號)) | (通常不用填) |
| `window_tag` | 見說明 | 英數字、`none` | 加在視窗標題後的標記 ` [標記]`,讓同一台電腦上兩套安裝的控制台只找自己的窗。預設:設定資料夾是預設時不加,否則用設定資料夾名(例 `butlertest`);`none` = 不加 | `window_tag=lab` |
| `update_check` | `on` | `on`、`off` | 控制台一天查一次有沒有新版,有就在上方顯示「🆕 新版」;只提醒、不會自動更新。`off` = 不連線查 | `update_check=off` |
| `update_install` | `on` | `on`、`off` | 新版提醒的說明框提供「更新」按鈕(按了才做)。`off` = 不提供,只能手動更新 | `update_install=off` |
| `update_api` | `https://api.github.com` | 網址 | zip 安裝查版本、下載時用的 GitHub API 位址 | (通常不用填) |
| `update_repo` | 官方 repo | `擁有者/名稱` | zip 安裝查新版時問 GitHub 的哪個 repo(git 安裝查的是你自己的 origin,不看這個) | (通常不用填) |
| `framework_edit_warn` | `on` | `on`、`off` | 管家要改框架檔(`core\`、`addons\`、`docs\`、`setup.ps1`、`CLAUDE.md`…)時,先跳權限確認框說明「更新會換掉它,建議改放 `personal\` 或做成插件」:按允許才改(同一個窗、同一個檔之後不再問),按拒絕就不改。`off` = 不跳 | `framework_edit_warn=off` |
| `heavy_mem_min` | 看電腦大小 | GB 數字 | [整套測試排隊](../how-to/test-queue.md):可用記憶體要有這麼多才開跑。預設 = 總記憶體的 20%,最少 2、最多 12 | `heavy_mem_min=4` |
| `heavy_cpu_max` | `70` | 百分比 | 同上,CPU 用量在這個數字以下才開跑 | `heavy_cpu_max=80` |
| `history` | `off` | `on`、`off` | 本機歷史庫:結窗、沉澱時把看板、任務檔、status、replies、`personal\` 存一版到 `.butler-history`(只在這台電腦,永不上傳),誤刪可以救回。需要 git。見 [本機歷史庫](../how-to/history.md);安裝時 `setup.ps1 -History on` 或 `-Ask` 第 7 題 | `history=on` |
| `limit_inbox_lines` | `150` | 數字 | `/sediment` 發現 `INBOX.md` 超過這個行數時列給你看(只提醒,不自動搬) | `limit_inbox_lines=200` |
| `limit_vq_lines` | `300` | 數字 | 同上,`VALIDATION_QUEUE.md` 的行數 | `limit_vq_lines=400` |
| `limit_board_days` | `30` | 數字 | 同上,`TASK_BOARD.md` 有列超過這麼多天沒動時列給你裁示(不會自己關) | `limit_board_days=45` |
| `plugins` | `on` | `on`、`off` | 載入插件(`personal\plugins\` 與 `plugin_dirs`);`off` = 全部不載入。見 [插件](plugins.md) | `plugins=off` |
| `plugin_dirs` | (無) | 資料夾路徑,`;` 分隔 | 另外放插件的地方(例如自己的私人 repo) | `plugin_dirs=D:\my-plugins` |
| `special_root` | 見說明 | 資料夾路徑 | 特殊帳號各自的設定資料夾。預設同上規則,結尾 `-special` | (通常不用填) |

## personal\ 其他檔
| 檔 | 格式 | 說明 | 範例 |
|---|---|---|---|
| `projects.csv` | `project,name,dir`(舊版欄名 `game` 也讀得到) | 專案代號、顯示名、工作目錄。`PM` 那一列是管家自己 | `app1,我的 App,C:\work\app1` |
| `RULES.md` | Markdown | 你的專屬規則,分「開窗前 / 收報時 / 結窗前 / push 前」;只能加嚴 | 見 `personal.example\RULES.md` |
| `shared-layer.txt` | `標籤=glob` | 共用層路徑;多窗同時改到會在控制台警示 | `Common=*/Common/*` |
| `git-subdirs.txt` | 一行一個相對路徑 | 每個專案底下另外查分支的子 repo | `libs\shared` |
| `usage-accounts.csv` | `provider,key,label` | 用量表的帳號顯示名 | `claude,1a2b3c4d,工作帳號` |
| `templates\_inc-personal.md` | Markdown | 會附進每份 primer 的個人規則 | |

## coordination\live\ 執行時設定
| 檔 | 誰寫 | 說明 |
|---|---|---|
| `accounts\auto.cfg` | setup / 控制台 | `enabled=0|1`、`threshold=N`;控制台底部「自動切換」點一下就切換 |
| `accounts\protected.cfg` | setup / 控制台 | 特殊帳號名單,一行一個 |
| `accounts\live-owner.cfg` | `butler-account.ps1`(切換 / 每 5 分鐘同步) | 目前登入是哪個帳號的(`key`、`label`、`at`、`how`)。控制台、用量、自動切換都先看它,不看 `.claude.json`(開著的視窗可能把舊帳號寫回去)。不用手改 |
| `accounts\relogin.cfg` | `butler-account.ps1` | `key=時間`:存的登入已經失效的帳號。自動切換跳過、手動切換拒絕;用「+ 帳號」重新登入匯入後自動清掉 |
| `accounts\account-alert.txt` | `butler-account.ps1` | `時間\|內容`:要你馬上知道的事(切換檢查失敗已換回、共用登入變成沒核准的特殊帳號)。控制台有新內容就跳紅字一次 |
| `accounts\orgs.cfg` | `butler-account.ps1` | 每個帳號屬於哪個組織(`key=組織編號`),換帳號免確認用。不用手改 |
| `codex-health.json` | `butler-usage.ps1` | 每個 Codex 帳號最近一次派工的結果,控制台底部顯示用。`show_codex=off` 時不寫 |
| `accounts\switch.log` | `butler-account.ps1` / 控制台 | 切換、同步、接續通知的紀錄 |
| `slack.cfg` | 控制台(第一次開時產生) | Slack 附屬功能設定,每行後面有說明。`slack` 是總開關;`slim`、`ask_buttons`、`pushq`、`approve_all` 是「🧩 Slack 選項」的四個開關,預設都是 `off`。做法見 [addon-slack](../how-to/addon-slack.md) |
| `slack-approve.cfg` | 控制台「🔐 Slack 核准」鈕 | 你同意過哪些範圍。不要手改 |
| `approve\` | Slack 傳話程式、核准 hook | 等你按的請求、推送清單和核准票。不要手改;視窗也不得寫入 |
| `reminders.cfg` | 你(選填) | 卡片提醒門檻,`key=value` 一行一個:`life1_usd=300`、`life1_days=7`(🟡 建議寫交接、換新窗)、`life2_usd=500`、`life2_days=14`(🔴);`ctx_handover=60`:內文用到幾 % 建議[換新窗](../how-to/new-window.md),`0` = 不提醒;`model_hint=off` 關掉「💡 可改 Sonnet」;`model_hint_words=顧問\|分析\|…` 哪些型態算顧問類。只是提醒,不會自動做任何事 |
| `mgr-wake.cfg` | 你(選填) | `enabled=off` 關掉「有新報告 / request 就叫醒管家」(預設開)。管家自己的背景監看已經提醒過的檔不會再叫;`interval_min=<分鐘>`(預設 10,1~120):新檔先收集,每 N 分鐘最多叫醒一次、合成一則,省下管家重讀上下文的額度 |
| `manager-notified.txt` | 管家的背景監看 | 已提醒過的報告 / request 檔名,每個只提醒一次 |
| `reply-ack.txt` | 控制台「已處理(對應窗看過了)」鈕 | 已確認處理的 reply(`檔名|修改時間`);檔案再改過就會重新提醒 |
| `start-card.cfg` | 控制台「不再顯示」鈕 | `hide=1` 時不顯示「開始使用」卡 |
| `to-git.json` | 「改用 git 更新…」(`core\tools\butler-to-git.ps1`) | 轉換結果:`state`、`message`、`changed`(和安裝版本不同的框架檔) |
| `auto-deregister.log` | 控制台 | 關窗後自動註銷的紀錄:條件全過就自己刪 `ACTIVE_WINDOWS.md` 那一列,沒過就寫 PANEL request 通知管家 |
