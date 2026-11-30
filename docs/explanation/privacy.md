# 隱私與個人資料

## 原則
- **個人化擴充請在本機請管家處理,個人化資料不要上傳。**
- butler-kit 的 git repo 只放大家共用的程式與說明書。你的設定、任務、帳號、token 都只在你的電腦上。

## 為什麼
- 每個人的專案、帳號、Slack 都不一樣;放進共用 repo,別人裝了反而會壞。
- 帳號登入與 token 等於密碼。進了 git 就很難真正刪掉(歷史紀錄會留著)。
- 公司資料可能有保密規定。

## 什麼東西放哪
| 東西 | 放哪 | 進 git? |
|---|---|---|
| 你的設定、專案清單、個人規則 | `personal\` | 不進(`.gitignore`) |
| 任務板、任務單、報告 | butler-kit 資料夾裡的執行資料 | 不進 |
| Claude 登入 | Claude 設定資料夾 | 不在 repo 裡 |
| 其他帳號、特殊帳號 | `<設定資料夾>-accounts`、`-special` | 不在 repo 裡 |
| Slack token | `%USERPROFILE%\.butler-slack\` | 不在 repo 裡 |
完整清單:[檔案](../reference/files.md)。每項風險與防護:[資安風險與注意事項](security.md)。

## 工具自己守的規矩
- 不讀出、不印出 token 與登入資料;只檢查檔案在不在。
- 新版本提醒只問「最新版本號是多少」,一鍵更新只下載新版的 zip;兩者都不送出你的設定、專案或帳號資料。不想連線就在 `personal\butler.cfg` 加 `update_check=off`(細節見[資安風險與注意事項](security.md))。
- 所有帳號(一般、特殊)都是個人資料,不跨電腦共用,每人自己新增。
- 從 Slack 或控制台傳進視窗的話,一律標明來源,而且**不構成** push、刪檔等不可逆動作的授權。
- 維護者 commit 時,`.githooks` 會擋下不是 GitHub noreply 的信箱,避免個人或公司信箱進到公開紀錄。
