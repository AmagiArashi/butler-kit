# 打開 Gemini 功能

讓 Claude 請 Gemini 讀很長的文件、看圖、給第二意見(唯讀,不改檔)。

**開始前**
- [ ] 已裝 Gemini CLI:`npm install -g @google/gemini-cli`
- [ ] 在終端機打過 `gemini` 並登入一次
- [ ] 確認公司允許把資料送給 Gemini(送出的內容會離開你的電腦)

**大約需要**:3 分鐘

## 步驟
1. 在「終端機」(butler-kit 資料夾),安裝 gemini 小幫手:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Addon gemini
   ```
   **做到了**:顯示「gemini:agent 放在 …\agents\gemini.md」。
2. 重開管家窗。
3. 在「管家」分頁說「請 gemini 幫我讀 `<檔案>`,摘要重點」。
   **做到了**:回答開頭標「Gemini output — needs Claude review」。

## 出問題了?
- 「找不到 gemini 指令」→ 回「開始前」裝 Gemini CLI
- 想拿掉:`setup.ps1 -Uninstall` 會一起移除

## 下一步
- 全部附屬功能:[README](../../README.md#附屬功能)
