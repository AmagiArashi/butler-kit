# 開始使用:裝好並看到控制台

做完這份,你會有一個「管家」視窗和一個「管家控制台」,而且看得到管家在控制台上。

**開始前**
- [ ] 已裝 Claude Code、Git for Windows、Windows Terminal(怎麼確認見 [README 的需求表](../README.md#需求))
- [ ] 有一個能登入的 Claude 帳號

**大約需要**:10 分鐘

## 步驟
1. 把 butler-kit 放到 `C:\work\butler-kit`,兩種方式選一種:
   a. 有 git:在「終端機」執行
      ```
      git clone <butler-kit 的網址> C:\work\butler-kit
      ```
   b. 沒有 git 或只拿到 zip:在檔案總管對 `butler-kit-v0.1.0.zip` 按右鍵 →「解壓縮全部」→ 目的地填 `C:\work`。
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
   **做到了**:畫面出現第一個問題「Claude 設定資料夾」。
4. 6 個問題都直接按 Enter(= 用括號裡的預設值)。
   **做到了**:最後出現「完成。」和「下一步:」。
5. 在「終端機」,做健康檢查:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Doctor
   ```
   **做到了**:表格裡都是「PASS」。
6. 在「終端機」,打開管家和控制台:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-manager.ps1
   ```
   **做到了**:出現標題「管家」的分頁,和一個「管家控制台」視窗。
7. 在「管家」分頁,照畫面登入你的 Claude 帳號。
   **做到了**:「管家」分頁出現可以打字的對話框。
8. 在「管家」分頁,打 `/boot` 再按 Enter。
   **做到了**:控制台上出現「管家」那一列。

   ![管家控制台:左上是管家那一列,底部是帳號與用量](images/console.png)

## 出問題了?
- 「已停用指令碼執行」→ [疑難排解:安裝](troubleshooting.md#安裝)
- 第 4 步看到「⚠ 已經有別的狀態列」→ 再跑一次第 3 步,最後加 ` -ForceStatusLine`
- 控制台沒出現 → [疑難排解:控制台](troubleshooting.md#控制台)

## 下一步
- [開一個工作窗](how-to/open-worker.md)
- [新增帳號](how-to/add-account.md),再開[帳號自動接力](how-to/auto-switch.md)
- 想先試裝、不動平常的 Claude:[先試裝](how-to/test-install.md)
