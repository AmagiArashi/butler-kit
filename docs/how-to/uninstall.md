# 移除 butler-kit

拿掉本工具加進 Claude 設定的東西。你的任務資料、`personal\`、帳號都會留著。

**開始前**
- [ ] 關掉控制台和所有用這套工具開的窗

**大約需要**:2 分鐘

## 步驟
1. 在「終端機」(butler-kit 資料夾),先看會拿掉什麼:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Uninstall -WhatIf
   ```
   **做到了**:列出一串「What if: …」,沒有真的改。
2. 在「終端機」,真的移除:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Uninstall
   ```
   **做到了**:顯示「已從 …settings.json 拿掉:…」。
3. (選用:)連資料都不要了,自己刪掉 butler-kit 資料夾。

## 出問題了?
- 「沒有 install-manifest.json」→ 這台電腦沒用 setup.ps1 裝過,或已經移除過;不會動任何設定
- 移除前的設定有備份:`<設定資料夾>\settings.json.butler-bak-<時間>`

## 下一步
- 想重裝:[開始使用](../getting-started.md)
