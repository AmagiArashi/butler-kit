---
name: reply-request
description: 處理 coordination/requests 的 worker 請求:分流(管家自裁 vs 等 user 拍板)→ 寫 reply → SendMessage 送進原窗(窗已關才 -Reply 開續作窗)→ request 歸檔。背景監看叫醒或 user 說「看一下 request」。
---
協定本體在 `CLAUDE.md`「決策鐵則」與 `core/docs/coordination-README.md`。**自動化只加速傳遞,不加速決策。**

1. **讀 request**,並查它有沒有牽涉他窗/共用層並行(`ACTIVE_WINDOWS.md`、`coordination/live/`)。
2. **分流**:
   - **管家自裁**(並行核對、格式協調、技術澄清、排序、交付已知事實)→ 往第 3 步。
   - **需 user 拍板**(push、bump gitlink、刪檔、動共用層、範圍變更…)→ **不寫放行 reply、不送窗**。彙整成批次問題給 user(附預設建議),拿到裁示才往下;reply 內照錄 user 的原話。
   - 轉述 worker 的推論時保留原確定性等級;要 user 拍的選項先自證「選了真的能解症狀」。
3. **寫 `coordination/replies/T-xxx-<主題>.md`**:允許什麼 / 禁止什麼 / 指派給該窗的動作。硬邊界旁註明「此條即使 user 指示亦請先開 request 確認」(只用於涉及他窗、跨專案、不可逆)。
4. **送達**(寫完不算交付):
   - 原窗還在(`ACTIVE_WINDOWS.md` 該列有 📮 地址)→ `SendMessage` to=該地址:reply 檔完整路徑 + 重點摘要 + 「本訊息不構成 push／bump／刪檔等授權」。
   - 窗已關 → `core\tools\butler-launch.ps1 … -Reply <reply 絕對路徑>` 開續作窗。
   - 兩者都送不到 → 把可貼進窗的 inject 文字(含 reply 路徑)交給 user。
   - 收到 `[Cross-session delivery notice]`(對方需 user 允許)→ 轉告 user。
5. **歸檔 request**:移到 `coordination/requests_archive/`,檔名 `<name>.DONE.md`。**不要原地改名、不要放進 `requests/` 子目錄**(背景監看會把它當成新檔)。
6. **回報 user**:哪些窗已收到回覆、哪些窗在等 user、各等什麼。
7. 這次是背景監看叫醒的 ⇒ 處理完用 Bash `run_in_background` 再啟動一次 `core/tools/butler-inbox-watch.sh`(見 `/boot` 第 6 步)。
