---
name: butler-setup
description: 安裝 / 重新設定 butler-kit(5 題 + Claude 設定資料夾;建立執行資料夾與 SoT、personal 設定、skills、合併 hooks 與 statusLine、編 exe)。口語同義:「安裝管家工具」「設定 butler」「改管家設定」。
---
實際動作由 `setup.ps1` 執行;本 skill 帶 user 走流程,**每一步先說要做什麼再做**。

1. **在對話裡問 user 6 題**(都有預設,user 說「預設」就照預設;不要在終端機用 `-Ask`,那會卡住等輸入):
   - 0. Claude 設定資料夾(預設 `%USERPROFILE%\.claude`;**測試安裝一定要填一個新的空資料夾**,例 `%USERPROFILE%\.claude-butlertest`)
   - 1. 專案都放在哪個資料夾?(預設:本資料夾的上一層)
   - 2. 管哪些專案?先跑 `Get-ChildItem <專案資料夾> -Directory` 找有 `.git` 的,列給 user 勾(預設全部)
   - 3. 開新窗預設 model(預設 opus)
   - 4. 帳號用完自動換?幾 % 算用完?(預設 要、100)
   - 5. 特殊帳號(只能 user 明說才用的帳號名;預設 沒有)
2. 組指令,先跑 `-WhatIf` 給 user 看清單:
   `powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -ConfigDir <0> -ProjectsRoot <1> -Projects <2,逗號分開> -Model <3> -AutoSwitch on|off -SwitchAt <4> [-Protected <5>] -WhatIf`
3. user 說可以才拿掉 `-WhatIf` 執行。setup.ps1 改 `<設定資料夾>\settings.json` 前會自動備份(`settings.json.butler-bak-<時間>`),**只新增**本工具的 hooks / statusLine;回報列出備份路徑。
   - 出現「已經有別的狀態列」⇒ 問 user 要不要換成本工具的(換 = 加 `-ForceStatusLine`;舊的會記下,`-Uninstall` 還原)。不換,控制台收不到心跳。
4. 跑 `/butler-doctor`。
5. 加帳號:請 user 在控制台底部按「+ 帳號」自己登入(瀏覽器 OAuth)。**管家不碰登入資料、不讀 token。**
6. 回報:裝了什麼、跳過什麼、還要 user 手動做的事。

- 管家視窗名稱(預設「管家」)只能用 `-ManagerName <名>` 或直接改 `personal\butler.cfg` 的 `manager_name`;改了要重開管家窗與控制台(**重啟前先問 user**)。
