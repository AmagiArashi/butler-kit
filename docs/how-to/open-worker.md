# 開一個工作窗

請管家幫你開一個專門做某件事的 Claude 視窗,做完它會交報告回來。

**開始前**
- [ ] 管家窗開著(沒有的話:`powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-manager.ps1`)
- [ ] 要做的專案已在 `personal\projects.csv`(安裝時選的專案都在)

**大約需要**:3 分鐘

## 步驟
1. 在「管家」分頁,用一句話說要做什麼,例如:
   ```
   幫我開一個修登入畫面 bug 的視窗,專案是 app1
   ```
   **做到了**:管家回問範圍、要用哪個 model。
2. 回答管家的問題。
   **做到了**:管家說它建好任務單,問你可不可以開。
3. 說「可以」。
   **做到了**:多一個以任務代號(例 `T-001`)為標題的分頁;控制台多一張卡片。
4. 等它做。需要你的時候,控制台那張卡片會亮起來。
   **做到了**:做完時管家告訴你「收到報告」。

## 出問題了?
- 管家說「找不到專案」→ 在 `personal\projects.csv` 加一列(格式見 [設定值](../reference/settings.md#personal-其他檔))
- 控制台看不到新窗 → [疑難排解:控制台](../troubleshooting.md#控制台)

## 下一步
- 結束這個窗:在管家分頁說「關 T-001」
- 管家的其他指令:[指令表](../reference/commands.md)
