# 更新到新版本

你的 `personal\`、任務資料、帳號都不會被動到。

**怎麼知道有新版**:控制台上方出現「🆕 新版」時就是有新版,點它可以看版本說明和更新方法。控制台一天查一次,只提醒、不會自動更新;不想收到就在 `personal\butler.cfg` 加一行 `update_check=off`。(v0.1.0 沒有這個提醒,要先手動更新一次。)

**開始前**
- [ ] 沒有工作窗正在做事(更新後要重開)

**大約需要**:5 分鐘

## 步驟
1. 在「終端機」(butler-kit 資料夾),下載新版本:
   ```
   git pull
   ```
   **做到了**:顯示更新了哪些檔,或「Already up to date.」。
2. 在「終端機」,重新安裝(會沿用你的設定):
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1
   ```
   **做到了**:出現「完成。」。
3. 在「終端機」,健康檢查:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Doctor
   ```
   **做到了**:都是 PASS。
4. 關掉控制台和管家窗,再開一次:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-manager.ps1
   ```

## 用 zip 安裝的怎麼更新
不知道是哪一種:跑 `setup.ps1 -Doctor`,看「版本」那一列寫「git clone 安裝」還是「zip 安裝」。

1. 下載新版的 `butler-kit-v<版本>.zip`。
2. 關掉控制台和所有用這套工具開的窗。
3. 在「終端機」(butler-kit 資料夾),用新 zip 更新(會解壓到這個資料夾、蓋掉舊檔,再重新安裝):
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Zip <新 zip 的路徑> -InstallDir C:\work\butler-kit
   ```
   **做到了**:出現「完成。」;`personal\`、任務資料都還在(它們不在 zip 裡,不會被蓋掉)。
4. 在「終端機」,健檢:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Doctor
   ```
   **做到了**:「版本」那一列是新版本,其他都是 PASS。

## 出問題了?
- zip 安裝的人跑 `git pull` 會出現「not a git repository」→ 照上面「用 zip 安裝的怎麼更新」做
- `git pull` 說有本機改動 → 你改過核心檔。個人化請放 `personal\`;不確定就請管家看
- 新功能說明:[CHANGELOG](../../CHANGELOG.md)

## 下一步
- 也可以在管家分頁打 `/butler-update`,讓管家帶你做
