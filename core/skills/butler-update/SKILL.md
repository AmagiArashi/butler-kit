---
name: butler-update
description: 更新 butler-kit 到新版本(保留 personal 與執行資料)。git clone 與 zip 安裝都適用。口語同義:「更新管家工具」。
---
**最簡單**:請 user 在控制台點「🆕 新版」→「更新到 v…」(兩種安裝都適用,按了才做,失敗自動還原)。user 要管家代跑時,**先問 user**,拿到同意再跑 `powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-update.ps1 -Print`,把結果與備份位置回報給 user。下面是手動流程。

0. **先看是哪種安裝**:本資料夾有沒有 `.git\`(`Test-Path .git`)。**沒有 = zip 安裝**,不要跑任何 git 指令(會報 not a git repository),直接走下面「zip 安裝」。

## git clone 安裝
1. `git status`:核心檔不該有本機改動;有就先列給 user(個人化請放 `personal\`,不要改核心)。
2. `git fetch --tags` 後列出最新發版標籤(不是 master 最新)與變更摘要;**前進到那個標籤(`git merge --ff-only v<版本>`)前 user 拍板**。
3. 更新後重跑 `setup.ps1`(帶原本的參數,或直接不帶:會沿用 `personal\butler.cfg`)— 它會補新 hook、重裝 skills、重編較新的 exe;再跑 `/butler-doctor`。

## zip 安裝
1. 告訴 user 目前版本(`setup.ps1 -Doctor` 的「版本」列,或 `CHANGELOG.md` 第一個版本號),請 user 自己下載新版 zip(管家不代下載)。
2. 請 user 先關掉控制台與所有用這套工具開的窗。
3. 用新 zip 覆蓋更新:`setup.ps1 -Zip <新 zip> -InstallDir <本資料夾> -Yes`(會沿用 `personal\butler.cfg`)。`personal\`、任務資料、`coordination\` 不在 zip 裡,不會被蓋掉。
4. 重跑 `setup.ps1`(不帶參數即沿用 `personal\butler.cfg`)與 `setup.ps1 -Doctor`;版本列應顯示新版本。
- 新版刪掉的舊檔會留在資料夾裡,通常無害;要乾淨就解壓到新資料夾,再把舊資料夾的 `personal\`、`coordination\`、`tasks\`、`reports\`、任務板檔搬過去(搬之前先問 user)。

## 兩種都一樣
- 控制台與已開的窗要重開才吃到新版:**重啟前先問 user**。
- `personal/`、`coordination/`、任務資料不在 git / zip 內,更新不會動到。
