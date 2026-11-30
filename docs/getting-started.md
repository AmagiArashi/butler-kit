# 開始使用:裝好並看到控制台

做完這份,你會有一個「管家」視窗和一個「管家控制台」,而且看得到管家在控制台上。
有兩種裝法:**讓 Claude 幫你裝(推薦)**,或[自己一步一步裝](#自己一步一步裝)。

**開始前**
- [ ] 已裝 Claude Code、Git for Windows、Windows Terminal(怎麼確認見 [README 的需求表](../README.md#需求))
- [ ] 有一個能登入的 Claude 帳號
- [ ] 從 [Releases](https://github.com/AmagiArashi/butler-kit/releases/latest) 下載 zip(例 `butler-kit-v0.1.0.zip`);想用 git 也可以,網址是 `https://github.com/AmagiArashi/butler-kit.git`,不必另外申請權限

**大約需要**:10 分鐘

## 讓 Claude 幫你裝(推薦)
你只要開一個 Claude、貼一段話,其餘它會做;只有幾件事要你本人按(見下方「你需要親手做的事」)。

1. 在「終端機」,建一個工作資料夾並在裡面開 Claude:
   ```
   mkdir C:\work; cd C:\work; claude
   ```
   **做到了**:Claude 問「信任這個資料夾?」(見下表第 1 項)。
2. 在 Claude 的對話框,貼上下面整段「安裝指令」,把 `<zip 檔的路徑>` 換成你的 zip 位置(用 git 就換成網址),按 Enter。
   **做到了**:Claude 開始一步一步回報。
3. 照 Claude 的提示,做下表標【人工】的事。
   **做到了**:控制台出現「管家」那一列。

**怎麼算裝好了**:Claude 回報的最後輸出有「[7] 已開「管家…」分頁與控制台」,而且 exit code 是 0;接著做完下表第 5~8 項。

### 安裝指令(整段複製貼上)
```
請幫我安裝 butler-kit(Claude Code 任務派發 + 帳號自動接力工具),一步一步做,每一步做完用一句話告訴我結果。

來源:zip 檔在 <zip 檔的路徑>(若我給的是 git 網址,就改用 git clone 到 C:\work\butler-kit)。
我的專案放在:<專案資料夾,例 C:\work;不知道就寫「預設」>

步驟:
1. 檢查需求:git(where git)、Windows Terminal(where wt)、PowerShell 5.1、claude --version。缺什麼就停下來告訴我怎麼裝,不要自己裝軟體。
2. 把 zip 解壓到 %TEMP% 底下的新資料夾(git 的話就 clone 到 C:\work\butler-kit),找出裡面的 setup.ps1。
3. 讀那份 butler-kit 裡的 README.md 和 docs\getting-started.md;文件和實際狀況不同時,照實際狀況並記下差異。
4. 預演(不會寫入任何檔案):
   - zip:setup.ps1 -Zip "<zip 檔的路徑>" -InstallDir C:\work\butler-kit -ProjectsRoot <我的專案資料夾> -Yes -WhatIf
   - git:C:\work\butler-kit\setup.ps1 -ProjectsRoot <我的專案資料夾> -Yes -WhatIf
   (我寫「預設」就拿掉 -ProjectsRoot。)把預演結果給我看。
5. 我說可以,再拿掉 -WhatIf、加上 -Launch 正式執行。成功的樣子:最後有「[7] 已開「管家…」分頁與控制台」而且 exit code 是 0。
6. 健檢有 FAIL 或 -Launch 沒成功(exit code 不是 0):照 C:\work\butler-kit\docs\troubleshooting.md 處理,處理不了就停下來問我。
7. 最後條列「需要我親手做的事」(setup 結尾會印【人工】清單),以及說明書跟實際不一致的地方。
8. 把第 2 步你自己解壓到 %TEMP% 的那個資料夾刪掉(只刪那一個;git 安裝就跳過)。

每次需要我親手操作(按允許、確認、瀏覽器登入)時,開頭標【人工】,說清楚在哪個視窗、按什麼、做到了會看到什麼。
規則:只動 C:\work\butler-kit 和 Claude 設定資料夾裡本工具要加的項目;除了第 8 步那個暫存資料夾,不要刪除任何東西;不要 push 任何 git;不要讀或印出任何 token、.credentials.json、.key 檔;需要我決定或要我用瀏覽器的步驟一律停下來問我。
```

### 你需要親手做的事
| # | 時機 | 在哪裡 | 你要做什麼 | 為什麼 AI 不能代做 | 做到了會看到 |
|---|---|---|---|---|---|
| 1 | 第一次在資料夾開 `claude` | 終端機裡的 Claude,第一個畫面「Do you trust the files in this folder?」 | 選 Yes,按 Enter | 安全設計:只有本人能信任資料夾 | 出現可以打字的對話框 |
| 2 | 對話框出現後 | 同一個 Claude 視窗 | 貼上整段「安裝指令」,按 Enter | 要你下指令才開始 | Claude 開始逐步回報 |
| 3 | 全程,每次跳出時 | Claude 視窗下方「是否允許執行…」 | 看一下內容(解壓、執行 setup.ps1、開管家)→ 選 Yes;想少被問可選「這次對話都允許」 | 執行指令要本人把關 | Claude 繼續下一步 |
| 4 | 預演清單貼出來後 | 同一個 Claude 視窗 | 確認只會改 butler-kit 資料夾與 Claude 設定資料夾 → 回「可以」 | 會改 Claude 設定檔,要本人同意 | 正式安裝,出現「完成。」 |
| 5 | 安裝完、新的「管家」分頁打開後 | 新分頁「管家」(試裝時是「管家 [標籤]」);它開在現有終端機視窗的分頁列,不是新視窗 | 若問信任資料夾 → Yes | 同第 1 項 | 進到登入畫面 |
| 6 | 同上 | 「管家」分頁 → 瀏覽器 | 選登入方式 → 瀏覽器登入 claude.ai 按「授權」;瀏覽器沒開就複製分頁裡的網址;要代碼就把瀏覽器的代碼貼回分頁 | 要你本人的帳號與授權 | 分頁出現可以打字的對話框 |
| 7 | 登入後的首次設定 | 「管家」分頁 | 主題、安全提示等直接按 Enter | 個人偏好 / 本人確認 | 回到對話框 |
| 8 | 開機 | 「管家」分頁 | 輸入 `/boot` 按 Enter;過程中跳權限就 Yes | 管家是另一個 Claude 視窗,要在那裡下指令 | 控制台出現「管家」那一列,管家回報目前狀態 |
| 9 | (選做)加帳號接力 | 控制台底部「+ 帳號」 | 按「+ 帳號」→「開登入視窗」→ 在新視窗照第 6 項登入另一個帳號 → 輸入 `/exit`(視窗會自己關)→ 回控制台按「登入完成,匯入」 | 要本人登入 | 控制台底部多一格帳號(只登入、沒按匯入不算加好) |

## 自己一步一步裝
1. 把 butler-kit 放到 `C:\work\butler-kit`,兩種方式選一種:
   a. 有 git:在「終端機」執行
      ```
      git clone https://github.com/AmagiArashi/butler-kit.git C:\work\butler-kit
      ```
   b. 拿到 zip:在檔案總管對 zip 按右鍵 →「解壓縮全部」→ 目的地**改成 `C:\work`**(不要用預設的 `…\butler-kit-v0.1.0`,否則會多一層資料夾)。
   **做到了**:`C:\work\butler-kit` 裡看得到 `setup.ps1`。
2. 在「終端機」,走進這個資料夾:
   ```
   cd C:\work\butler-kit
   ```
   **做到了**:游標前面顯示 `C:\work\butler-kit>`。
3. 在「終端機」,開始安裝:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Ask
   ```
   **做到了**:畫面出現第一個問題「1/6 Claude 設定資料夾」。
4. 6 個問題都直接按 Enter(= 用括號裡的預設值)。
   **做到了**:最後出現「完成。」和「需要你本人做的事【人工】」清單。
5. 在「終端機」,做健康檢查:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Doctor
   ```
   **做到了**:表格裡都是「PASS」。
6. 在「終端機」,打開管家和控制台:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-manager.ps1
   ```
   **做到了**:出現標題「管家」的分頁,和一個「管家控制台」視窗。試裝(設定資料夾不是預設)時,標題後面會多一個標記,例如「管家 [butlertest]」。
7. 在「管家」分頁,照畫面登入你的 Claude 帳號(設定資料夾是新的時一定要登入一次;用平常的 `.claude` 且已登入過就不用)。
   **做到了**:「管家」分頁出現可以打字的對話框。
8. 在「管家」分頁,打 `/boot` 再按 Enter。
   **做到了**:控制台上出現「管家」那一列。

   ![管家控制台:左上是管家那一列,底部是帳號與用量](images/console.png)

## 出問題了?
- 「已停用指令碼執行」→ [疑難排解:安裝](troubleshooting.md#安裝)
- 看到「⚠ 已經有別的狀態列」→ 再跑一次安裝,最後加 ` -ForceStatusLine`
- 看到「⚠ … 底下沒有找到有 .git 的專案資料夾」→ 專案放在別處就加 `-ProjectsRoot <資料夾>` 再跑一次
- 控制台沒出現 → [疑難排解:控制台](troubleshooting.md#控制台)

## 下一步
- [開一個工作窗](how-to/open-worker.md)
- [新增帳號](how-to/add-account.md),再開[帳號自動接力](how-to/auto-switch.md)
- 想先試裝、不動平常的 Claude:[先試裝](how-to/test-install.md)
- 附屬功能(桌面角色、Slack、Codex、Gemini)不會自動打開;電腦有裝 Codex 也一樣,要用請看 [Codex](how-to/addon-codex.md)
