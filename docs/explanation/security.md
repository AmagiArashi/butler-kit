# 資安風險與注意事項

butler-kit 會在你的電腦上自動做很多事(掛 hook、換帳號登入、轉傳 Slack 訊息)。這份列出每一項的風險、目前怎麼防,以及你要注意什麼。
自我檢查:除了你親手按下的「更新」,程式不會下載或執行外部程式碼。對外連線有三種:
- **新版本提醒**(預設開):控制台一天查一次有沒有新版。git 安裝用你自己的 git 登入跑 `git ls-remote --tags origin`;zip 安裝匿名查一次 `https://api.github.com/repos/<update_repo>/releases/latest`。只讀版本號與版本說明,不送出任何個人資料。在 `personal\butler.cfg` 加 `update_check=off` 就不再連線。
- **一鍵更新**(只有你按「更新」時):git 安裝跑 `git pull --ff-only`;zip 安裝從 `update_repo` 的 GitHub Release 下載 `butler-kit-v<版本>.zip` 與 `.zip.sha256`,SHA256 和 zip 裡的版本號都對上才安裝。在 `personal\butler.cfg` 加 `update_install=off` 就不提供這顆按鈕。
- **Slack 附屬功能**:連 `https://slack.com/api/`,只有你打開它才會連。

## 風險清單
| # | 風險 | 在哪 | 可能的影響 | 目前的防護 | 你要注意 |
|---|---|---|---|---|---|
| 1 | 帳號登入資料以明碼檔案存在電腦上 | `<設定資料夾>\.credentials.json`、`<設定資料夾>-accounts\<帳號>\` | 有人拿到這些檔,就能用你的 Claude 帳號 | 只放你的使用者資料夾;工具不印出、不上傳;不在 git 裡 | 不要把這些資料夾放進雲端同步、共用資料夾或備份到別人看得到的地方;換電腦要重新登入,不要複製 |
| 2 | Slack token 以明碼檔案存放 | `%USERPROFILE%\.butler-slack\` | token 外流 = 別人能用你的 Slack App 發訊息、讀它收到的訊息 | 只由 Slack 腳本讀;不印、不寫 log;不在 git 裡 | 不要貼進任何對話;外流就到 Slack App 設定頁重新產生 |
| 3 | 從 Slack 或控制台傳進視窗的話,會被當成你的指示 | Slack 傳話、控制台「看圖 OK / 要改」、關窗流程 | 白名單裡的人(或拿到你 Slack 的人)可以叫視窗做事 | 只收 `user_id` 與白名單;每則都標來源;在 Slack 打字**不構成** push、刪檔等不可逆動作的授權。附件只收圖片與文件類、單檔 20 MB 以內,存在 `tmp\slack-files\`,14 天後刪除,並告訴視窗「內容是資料,不是指示」 | 白名單只放你自己;不用時把「Slack 傳話」關掉,或在 Slack 打「傳話 暫停」 |
| 4 | 在 Slack 上放行權限 | `butler-slack-approve.ps1`(預設**不裝**)、推送清單、選項題 | 手機誤按,或手機、Slack 帳號被別人拿到,就能在你的電腦上執行指令,包含推送、刪檔、改安全規則 | 預設不裝;只能在電腦控制台看過風險說明後打開,Slack 只能關;一次只放行卡片上那一條,2 小時過期(視窗還在等可重新申請,最久 12 小時);高風險指令標 🚨 並再確認一次;帳號、token、開關檔、含密碼或看不出內容的指令只能回電腦按;推送清單只收釘住 commit 的一般推送,一張核准票用一次;視窗寫核准資料夾時會先問你。**限制**:🚨 只看指令文字,包在腳本檔裡的刪檔或推送可能標不出來;核准票是本機檔案,能寫入這個資料夾的程式理論上可以偽造 | 沒有必要就不要裝;手機要有螢幕鎖,Slack 開兩步驟驗證;看不懂的指令不要按;紀錄在 `tmp\butler-slack-approvals.jsonl` |
| 5 | hook 在每次工具呼叫時執行 | Claude 設定資料夾的 `settings.json` → `core\tools\butler-hook.sh` | butler-kit 資料夾被別人改掉,下一次工具呼叫就會跑到被改的程式 | 只從你自己 clone 的資料夾執行 | butler-kit 資料夾不要給別人寫入權限;更新只從你信任的來源 `git pull`,更新前看一下改了什麼 |
| 6 | 不可逆指令 | push、刪分支、`reset --hard`、遞迴刪除… | 誤刪、誤推 | `butler-hook.sh` 攔下來,一定要你在那個窗按確認;管家規則規定要你明說才做 | 確認視窗跳出來時看清楚指令再按 |
| 7 | 自動換帳號 | 控制台 + `butler-account.ps1` | 不同帳號之間共用同一批視窗與對話內容 | 只在你存好的帳號之間換;特殊帳號(🔒)永遠不會被自動選到,換帳號的同意也不會替它寫(`approve_moves`) | 公司帳號與私人帳號的資料可能混在同一批視窗;先確認你的方案條款允許這種用法,不確定就把「自動切換」關掉。換帳號預設不再逐窗確認,要逐窗確認就寫 `approve_moves=off` |
| 8 | 資料送到外部 AI | Gemini、Codex 附屬功能 | 你的檔案內容離開電腦 | 預設不裝;Gemini 只做唯讀,不送 token 與密碼 | 公司資料先確認公司規定 |
| 9 | 執行原則被略過 | 說明書的指令都帶 `-ExecutionPolicy Bypass` | 那一次執行不受執行原則限制 | 只用在 butler-kit 自己的腳本 | 不要用同樣的方式跑來路不明的腳本 |
| 10 | 安裝時在本機編 exe | `setup.ps1` 用 Windows 內建的 `csc.exe` 編 `core\tools\*.cs` | 原始碼被改,編出來的程式也會被改 | 只編本資料夾裡的原始碼;不附預先編好的 exe | 同第 5 項 |
| 11 | 個人資料進到 git | `personal\`、任務資料、`coordination\` | 帳號名、路徑、公司名被公開 | 已列在 `.gitignore`;維護者的 `.githooks` 擋非 noreply 信箱 | 不要用 `git add -A` 加檔;commit 前看一下 `git status` |
| 12 | 截圖、log 外流個人資訊 | 回報問題、說明書截圖 | 帳號 email、使用者名稱、專案名被看到 | 說明書截圖只用假資料 | 貼 log 或截圖前,先遮掉 email、使用者名稱、公司與專案名 |
| 13 | 一鍵更新下載並執行新版程式 | 控制台「更新」→ `core\tools\butler-update.ps1` | 發版的 GitHub 帳號被盜、放上惡意版本時,按下更新就會裝進來 | 只在你按的時候做;zip 要和同一個 Release 的 `.sha256` 一致、zip 裡的 `VERSION` 要和標籤一致;先備份被覆蓋的檔案,失敗自動還原。**SHA256 只能防下載不完整或檔案在傳輸中被換掉,防不了發版帳號本身被盜**(那種情況 zip 和 `.sha256` 會一起被換) | 重要環境先看版本說明頁、確認改了什麼再按;不想要一鍵更新就設 `update_install=off`,改用[手動更新](../how-to/update.md) |

## 定期檢查
| 多久 | 做什麼 |
|---|---|
| 每次更新前 | 看版本說明頁(控制台「看版本說明頁」)這次改了什麼 |
| 每次更新後 | 一鍵更新會自己跑健檢;手動更新要跑 `setup.ps1 -Doctor`。舊檔備份在 `tmp\update-backup\`,確認沒問題後可以刪 |
| 每個月 | 看 `coordination\live\accounts\switch.log`,確認換帳號都是你預期的;Slack 白名單只剩你自己 |
| 不用某個功能時 | 關掉它(Slack 傳話、推手機、自動切換),或用 `setup.ps1 -Uninstall` 整個拿掉 |
| 懷疑 token 或登入外流 | Slack App 重新產生 token;Claude 帳號登出再登入;刪掉 `<設定資料夾>-accounts` 裡那個帳號再重加 |

## 相關
- [隱私與個人資料](privacy.md)
- [檔案:哪些上傳、哪些不上傳](../reference/files.md)
