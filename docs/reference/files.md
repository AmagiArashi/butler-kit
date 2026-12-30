# 檔案:哪些上傳、哪些不上傳

## 會進 git(大家共用)
| 路徑 | 內容 |
|---|---|
| `CLAUDE.md` | 管家規則 |
| `setup.ps1` | 安裝器 |
| `VERSION` | 目前版本號(setup 健檢與控制台的新版提醒都讀它) |
| `core\tools\` | 開窗、hook、狀態列、控制台、帳號、關窗腳本;`butler-config.ps1` 讀設定;`butler-inbox-watch.sh` 管家的背景監看 |
| `core\skills\` | 管家指令 |
| `core\templates\` | primer 範本、任務板骨架、報告範本、settings 範本 |
| `core\docs\` | 執行期規則、commit 規範、匯流排協定、控制台維護手冊 |
| `addons\` | 附屬功能(slack、mascot、codex、gemini) |
| `personal.example\` | 個人層範本 |
| `docs\`、`README.md`、`CHANGELOG.md` | 說明書 |
| `.githooks\` | 維護者用:擋非 noreply 信箱的 commit |

## 不進 git(個人資料,已列在 .gitignore)
| 路徑 | 內容 | 誰產生 |
|---|---|---|
| `personal\` | 你的設定、專案清單、個人規則;自己的插件放 `personal\plugins\` | setup.ps1(插件是你放的) |
| `TASK_BOARD.md` 等任務板、`tasks\`、`reports\` | 你的任務資料 | 管家 |
| `coordination\` | 視窗之間的訊息、心跳、帳號設定;管家背景監看提醒過的檔名 `coordination\live\manager-notified.txt`;換新窗的交接檔 `coordination\handover\` | 工具執行時 |
| `tmp\`、`logs_drop\` | 暫存、log;一鍵更新的舊檔備份 `tmp\update-backup\` 與紀錄 `tmp\update-*.log` 也在這裡 | 工具執行時 |
| `.claude\` | 安裝進來的 skills 與專案設定 | setup.ps1 |
| `*.exe` | 安裝時編的程式 | setup.ps1 |

## 不在 butler-kit 資料夾裡的個人資料
| 位置 | 內容 |
|---|---|
| `<設定資料夾>`(預設 `%USERPROFILE%\.claude`) | Claude 登入、設定、對話紀錄 |
| `%USERPROFILE%\.claude-accounts\`(或 `<設定資料夾>-accounts`) | 存好的其他帳號 |
| `%USERPROFILE%\.claude-special\`(或 `<設定資料夾>-special`) | 特殊帳號各自的設定資料夾 |
| `%USERPROFILE%\.butler-slack\` | Slack token |

## 附屬功能的檔
| 路徑 | 做什麼 |
|---|---|
| `addons\slack\butler-live-slack.ps1` | 控制台的 Slack 模組:推手機、傳話、核准開關 |
| `addons\slack\butler-slack.ps1` | 背景送一則私訊 |
| `addons\slack\butler-slack-listen.ps1` | 收你在 Slack 的回覆,送進對應視窗 |
| `addons\slack\butler-slack-board.ps1` | 任務看板(每窗一則訊息原地更新) |
| `addons\slack\butler-slack-approve.ps1` | 在 Slack 放行權限的 hook(預設不裝) |
| `addons\slack\butler-slack-cards.ps1` | Slack 卡片:總覽、選項題、推送清單(由傳話程式載入) |
| `addons\slack\templates\_inc-slack.md` | 工作窗的 Slack 授權規則(primer 自動帶入) |
| `addons\mascot\butler-live-mascot.ps1`、`skins\` | 桌面角色與造型圖 |
| `addons\codex\templates\_inc-codex.md` | Codex 生圖規則(primer 自動帶入) |
| `addons\codex\codex-account.ps1` | 多個 Codex 帳號:新增 / 列出(含 email、方案)/ 改名 / 移除登入(帳號資料夾在 `codex_slots_dir`) |
| `addons\gemini\gemini-ask.ps1`、`agents\gemini.md` | Gemini 包裝與小幫手定義 |
- 程式裡的 `'^xoxb-'`、`'^xapp-'` 只是檢查 token 格式的字首,不是 token。
