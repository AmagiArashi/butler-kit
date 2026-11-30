# 先試裝,不動平常的 Claude

用一個新的 Claude 設定資料夾和另一個安裝位置試裝。平常的 Claude、帳號、控制台都不會被改到。

**開始前**
- [ ] 已裝 Claude Code、Git for Windows、Windows Terminal

**大約需要**:10 分鐘

## 步驟
1. 在「終端機」,下載到試裝的位置:
   ```
   git clone https://github.com/AmagiArashi/butler-kit.git C:\Users\<你>\butler-kit-test\butler-kit
   ```
   **做到了**:那個資料夾裡看得到 `setup.ps1`。
2. 在「終端機」,走進去:
   ```
   cd C:\Users\<你>\butler-kit-test\butler-kit
   ```
3. 在「終端機」,用新的設定資料夾安裝:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -ConfigDir C:\Users\<你>\.claude-butlertest
   ```
   **做到了**:出現「完成。設定資料夾:C:\Users\<你>\.claude-butlertest」。
4. 在「終端機」,健康檢查:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Doctor
   ```
   **做到了**:「Claude 設定資料夾」那列顯示 `.claude-butlertest`,其他都是 PASS。
5. 在「終端機」,打開試裝的管家:
   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-manager.ps1
   ```
   **做到了**:新分頁要你登入。這是新的設定資料夾,所以要重新登入一次。
6. 用要測試的帳號登入。
   **做到了**:試裝的控制台出現「管家」;平常的控制台**沒有**多出這個窗。

## 試完要清掉
- 移除設定:`powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Uninstall`
- 再自己刪掉 `C:\Users\<你>\butler-kit-test\` 和 `C:\Users\<你>\.claude-butlertest*` 三個資料夾。

## 出問題了?
- 開了兩個同名控制台 → 正常,一個平常的、一個試裝的,見 [疑難排解:控制台](../troubleshooting.md#控制台)

## 下一步
- 沒問題就照[開始使用](../getting-started.md)正式安裝
