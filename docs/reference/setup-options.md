# setup.ps1 參數

在 butler-kit 資料夾執行:`powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 <參數>`。
沒給的參數沿用 `personal\butler.cfg`;那裡也沒有,就用下表的預設。

## 模式(一次選一個,不選 = 安裝)
| 參數 | 做什麼 | 範例 |
|---|---|---|
| (不帶)或 `-Yes` | 安裝或重新安裝,不問問題(請 Claude 代裝時用這個) | `setup.ps1 -Yes -ConfigDir C:\Users\<你>\.claude-butlertest` |
| `-Zip <zip> [-InstallDir <資料夾>]` | 把 zip 解壓到正確位置(預設 `C:\work\butler-kit`,不會多一層),再用那裡的 setup 安裝或更新;其他參數照樣傳過去 | `setup.ps1 -Zip C:\Downloads\butler-kit-v0.1.0.zip` |
| `-Ask` | 安裝,一題一題問(Enter = 預設) | `setup.ps1 -Ask` |
| `-WhatIf` | 只列出會做的事,不寫任何檔 | `setup.ps1 -WhatIf` |
| `-Doctor [-ConfigDir <資料夾>]` | 健檢,唯讀;有 FAIL 時 exit 1。帶 `-ConfigDir` 就檢查那個設定資料夾(並註明與 `personal\butler.cfg` 不同) | `setup.ps1 -Doctor` |
| `-Addon <名>` | 安裝附屬功能:`slack` `mascot` `codex` `gemini` | `setup.ps1 -Addon gemini` |
| `-Uninstall` | 拿掉本工具加進 Claude 設定的項目,資料保留 | `setup.ps1 -Uninstall` |

## 安裝選項
| 參數 | 預設 | 可填什麼 | 說明 | 範例 |
|---|---|---|---|---|
| `-ConfigDir` | `%USERPROFILE%\.claude` | 資料夾路徑 | Claude 設定資料夾。試裝時填新的空資料夾 | `-ConfigDir C:\Users\<你>\.claude-butlertest` |
| `-ProjectsRoot` | butler-kit 的上一層 | 資料夾路徑 | 你的專案放哪 | `-ProjectsRoot C:\work` |
| `-Projects` | 全部有 `.git` 的子資料夾 | 資料夾名,逗號分開 | 要管哪些專案 | `-Projects app1,app2` |
| `-Model` | `opus` | `opus`、`sonnet`… | 開新窗預設 model | `-Model sonnet` |
| `-AutoSwitch` | `on` | `on`、`off` | 帳號用完自動換 | `-AutoSwitch off` |
| `-SwitchAt` | `100` | 50~100 | 用到幾 % 算用完 | `-SwitchAt 95` |
| `-Protected` | 沒有 | 帳號名,逗號分開 | 特殊帳號(只有 user 明說才用) | `-Protected boss` |
| `-ManagerName` | 管家 | 任何名字 | 管家視窗的名字 | `-ManagerName 總管` |
| `-NoExe` | 會編 | 開關 | 不編 `butler-live.exe`、`butler-note-watcher.exe` | `-NoExe` |
| `-Launch` | 不開 | 開關 | 安裝完先健檢,全部通過就直接開管家與控制台 | `-Launch` |
| `-ForceStatusLine` | 不換 | 開關 | 已經有別的狀態列時,也換成本工具的(舊的會記下,`-Uninstall` 還原) | `-ForceStatusLine` |

## setup.ps1 會改哪些地方
| 位置 | 改法 |
|---|---|
| butler-kit 資料夾內 | 建執行資料夾、任務板、`personal\`、`.claude\skills\`、`.claude\settings.json` |
| `<設定資料夾>\settings.json` | 先備份成 `settings.json.butler-bak-<時間>`,**只新增** hooks / statusLine(gemini 另加一條權限) |
| `<設定資料夾>\agents\gemini.md` | 只有 `-Addon gemini` 時 |
| `<設定資料夾>-accounts\`、`<設定資料夾>-special\` | 設定資料夾不是預設時,帳號存檔與特殊帳號放在它旁邊(加帳號時才產生);預設時是 `%USERPROFILE%\.claude-accounts`、`.claude-special` |
| `personal\butler.cfg` 的 `show_codex` | `-Addon codex` 時改成 `on`。沒寫時是 `auto`:這台電腦登入過 Codex,控制台就顯示 Codex 用量與「⚙ Codex 帳號」;還沒登入過時顯示「+ Codex」 |
| `personal\install-manifest.json` | 記下加了什麼,給 `-Uninstall` 用 |
