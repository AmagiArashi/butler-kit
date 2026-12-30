# 指令

在管家視窗裡打(也可以用口語說,例如「開機」「現在狀況」)。

## 安裝維護
| 指令 | 做什麼 | 背後跑的 |
|---|---|---|
| `/butler-setup` | 問 6 題後安裝或改設定 | `setup.ps1` |
| `/butler-addon <名>` | 裝附屬功能:slack、mascot、codex、gemini | `setup.ps1 -Addon <名>` |
| `/butler-doctor` | 健檢 | `setup.ps1 -Doctor` |
| `/butler-update` | 更新到新版本(先問你) | `git pull` + `setup.ps1` |
| `/butler-uninstall` | 移除本工具加進設定的項目 | `setup.ps1 -Uninstall` |

## 管家日常
| 指令 | 做什麼 |
|---|---|
| `/boot` | 開機:報在飛的窗、待處理數量 |
| `/open-worker` | 開一個工作窗(先建任務單、選 model) |
| `/process-reports` | 收工作窗交回來的報告 |
| `/reply-request` | 回覆工作窗的請求 |
| `/close-window` | 結束一個工作窗(先檢查有沒有沒做完的) |
| `/resume-workers` | 重開機後把工作窗接回來 |
| `/status-brief` | 全局狀態:誰在等你、等什麼 |
| `/sediment` | 整理:封存完成的任務、更新紀錄 |

## 終端機指令
| 指令 | 做什麼 |
|---|---|
| `powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-manager.ps1` | 開管家窗 + 控制台。可加 `-Model <名>`、`-FixedName`(固定視窗名字)、`-Boot`(自動執行 `/boot`)、`-NoPanel`(不開控制台) |
| `node core\tools\butler-heavy.mjs status` | 看整套測試的排隊狀況(需要 Node.js),見[整套測試排隊](../how-to/test-queue.md) |
| `core\tools\butler-live.exe` | 只開控制台 |
| `powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-account.ps1 -List` | 列出存好的帳號 |
