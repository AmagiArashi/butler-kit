# 打開 Codex 功能

讓工作視窗呼叫 Codex 生圖或給第二意見。

**開始前**
- [ ] 已裝 Codex CLI 並登入過一次

**大約需要**:3 分鐘

## 步驟
1. 在「終端機」(butler-kit 資料夾),檢查並取得註冊指令:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Addon codex
   ```
   **做到了**:畫面印出一行 `claude mcp add codex …`,並說控制台會開始顯示 Codex 用量(沒裝 Codex 的人控制台完全不會出現 Codex)。
2. (選用:)用的是試裝的設定資料夾時,先在同一個終端機打:
   ```
   set CLAUDE_CONFIG_DIR=C:\Users\<你>\.claude-butlertest
   ```
3. 在同一個終端機,執行第 1 步印出的那行:
   ```
   claude mcp add codex -s user -- codex mcp-server
   ```
   **做到了**:沒有錯誤訊息。之後開的工作窗會自動帶入生圖規則。

## 出問題了?
- 「找不到 codex 指令」→ 先裝 Codex CLI

## 下一步
- [打開 Gemini 功能](addon-gemini.md)
