# 更新到新版本

你的 `personal\`、任務資料、帳號都不會被動到。

**怎麼知道有新版**:控制台上方出現「🆕 新版」。控制台一天查一次(重開控制台、上次查已超過 1 小時也會查;想立刻查就點標題旁的版本號);不想收到就在 `personal\butler.cfg` 加一行 `update_check=off`。
(v0.1.0 沒有這個功能,第一次要照下面「手動更新」做一次。)

**大約需要**:2 分鐘

## 更新會動到什麼、不會動到什麼

butler-kit 的檔案分兩類。**更新只換「框架」;你的個人資料一律不動。**

| 類別 | 位置 | 更新時 |
|---|---|---|
| 框架 | `core\`、`addons\`、`docs\`、`setup.ps1`、`CLAUDE.md`、`README.md`、`VERSION`、`CHANGELOG.md` 等 zip 裡有的檔 | **換成新版**。zip 安裝:舊檔先備份到 `tmp\update-backup\v<舊版>-<時間>\` 再覆蓋。git 安裝:有改過的核心檔就停下不更新 |
| 個人設定 | `personal\`(`butler.cfg`、`RULES.md`、`projects.csv`、`personal\plugins\` 插件…) | 不動 |
| 執行資料 | `coordination\`(各種開關 `*.cfg`、帳號、狀態)、`tasks\`、`reports\`、`tmp\`、`logs_drop\`、任務看板(`TASK_BOARD.md` 等) | 不動 |
| 安裝產物 | `.claude\`(skills、hook 設定)、`*.exe` | 由 setup 重新產生 |

**想長期保留的個人化(排版、按鈕、狀態判斷、Slack 指令…)要放 `personal\` 或插件**(寫法見 [插件](../reference/plugins.md)),不要直接改框架檔:zip 安裝更新後會被蓋掉,git 安裝則會卡住更新。

控制台目前不記住視窗大小、位置與欄寬;拖拉調整只在這次開著時有效(要固定可以用插件,見 [客製化](customize.md))。

## 想立刻檢查新版
點控制台標題旁的版本號(「↻ 檢查更新」)。有新版就跳出更新視窗;沒有就顯示「已是最新版」。

## zip 安裝改成 git 更新
更新視窗、或「已是最新版」視窗裡按「改用 git 更新…」。資料夾裡的檔案不會改,只是接上 GitHub 上同一版的紀錄;之後更新用 git 拉新版,遇到你改過的框架檔會先停下、不會蓋掉。需要 Git for Windows 與網路,失敗會自動還原。結果在 `coordination\live\to-git.json`。


## 在控制台按「更新」(建議)
1. 在「管家控制台」上方,點「🆕 新版」。
   **做到了**:跳出「butler-kit 新版」小視窗,寫著目前版本和最新版本。
2. (建議)按「看版本說明頁」,看一下這次改了什麼。
3. 按「更新到 v<版本>」。
   **做到了**:控制台下方顯示「更新中:…」;工作窗可以繼續開著。
4. 等結果視窗跳出來。
   **做到了**:「butler-kit 更新完成」,並寫出舊檔備份在哪裡。
5. 按「現在重開控制台」(或「稍後再重開」,下次開控制台時就是新版)。
   **做到了**:控制台關掉再自己打開;「🆕 新版」不見了。

已經開著的管家窗與工作窗不用關;之後新開的窗就是新版。

**它做了什麼**
- git 安裝:確認核心檔沒有被改過 → 抓最新的發版標籤 → 前進到那一版(`git merge --ff-only v<版本>`,不是 master 最新,發版後才推上去的 commit 不會被拿到)→ 重新安裝 → 健檢。
- zip 安裝:從版本頁下載 zip 和 `.sha256` → 核對 SHA256 與 zip 裡的版本號 → 把會被覆蓋的舊檔備份到 `tmp\update-backup\v<舊版>-<時間>\` → 放入新檔 → 重新安裝 → 健檢。
- 結果只有四種,結果視窗的標題會直接寫出是哪一種:
  - **更新完成**。
  - **已更新,但有地方要修**:新版已經裝好,健檢發現的問題(例如狀態列被別的工具佔用)會列出來,不會因此退回。
  - **更新失敗,已退回舊版**:重新安裝失敗,已退回舊版,而且確認過真的退回去了。下載或核對失敗則是什麼都沒改。
  - **更新失敗,退回也失敗**:現在的安裝狀態不確定,照視窗寫的修法處理,或請管家看紀錄。
- 按「看紀錄」可以看完整紀錄(`tmp\update-<時間>.log`)。

## 手動更新
不知道是哪一種安裝:跑 `setup.ps1 -Doctor`,看「版本」那一列寫「git clone 安裝」還是「zip 安裝」。

### git 安裝
1. 在「終端機」(butler-kit 資料夾),下載新版本:
   ```
   git fetch --tags origin
   git tag -l "v*" --sort=-v:refname
   git merge --ff-only v<第一行的版本>
   ```
   第二行列出的第一個就是最新發版,例如 `v0.1.8` ⇒ `git merge --ff-only v0.1.8`。只跟到發版標籤,不要用 `git pull`(會拿到還沒發版的 commit)。
   **做到了**:顯示更新了哪些檔,或「Already up to date.」。
2. 在「終端機」,重新安裝(會沿用你的設定):
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Yes
   ```
   **做到了**:出現「完成。」。
3. 在「終端機」,健康檢查:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Doctor
   ```
   **做到了**:都是 PASS。
4. 關掉控制台再開一次:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-manager.ps1
   ```

### zip 安裝
1. 到 [Releases](https://github.com/AmagiArashi/butler-kit/releases/latest) 下載新版的 `butler-kit-v<版本>.zip`。
2. 在「終端機」(butler-kit 資料夾),用新 zip 更新(會解壓到這個資料夾、蓋掉舊檔,再重新安裝;你的設定照舊):
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Zip <新 zip 的路徑> -InstallDir <butler-kit 資料夾> -Yes
   ```
   **做到了**:出現「完成。」;`personal\`、任務資料都還在(它們不在 zip 裡,不會被蓋掉)。
3. 在「終端機」,健檢:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Doctor
   ```
   **做到了**:「版本」那一列是新版本,其他都是 PASS。
4. 關掉控制台再開一次(同上)。

## 出問題了?
- 「butler-kit 資料夾裡有改過的核心檔」→ 你改過核心檔。個人化請放 `personal\`;不確定就請管家看,處理完再按一次更新
- 「沒辦法直接前進到 vX.Y.Z」→ 這個資料夾有不在遠端的 commit;請管家看 `git status`
- 「SHA256 不同」「VERSION 和版本標籤不同」→ 下載不完整或版本頁有問題,什麼都沒改;稍後再試,或改用手動更新
- 「健檢有 FAIL」→ 照健檢表說明處理,或看[疑難排解](../troubleshooting.md)
- 想退回舊版:zip 安裝把 `tmp\update-backup\v<舊版>-<時間>\` 裡的檔案複製回 butler-kit 資料夾,再跑 `setup.ps1 -Yes`;git 安裝照結果視窗寫的 commit `git checkout` 回去,再跑 `setup.ps1 -Yes`
- 新功能說明:[CHANGELOG](../../CHANGELOG.md)

## 下一步
- 也可以在管家分頁說「更新管家工具」(`/butler-update`),讓管家帶你做
