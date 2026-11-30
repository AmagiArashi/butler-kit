## 🔴 交付順序:開發 → 驗收 → commit → 全部完成後等授權 push
1. **一次做一項。** 多項任務照步序逐項做,不並行改多項。
2. **做完一項先驗收,不先 commit。**
   - 自己改的純邏輯項:自證,附證據(log、測試輸出、截圖),不外送。
   - 需要目視的項(畫面、動態、手感):停下來請 user 驗,說明怎麼看、看哪裡。
   - 需外部環境才能驗的項:交管家排進 VALIDATION_QUEUE,不可自判通過。
3. **確認「完成且正確」後才 commit 該項,一項一顆。** 自證項列出證據後可直接 commit,回報中標「自證」;目視項要等 user 確認。
4. **驗收沒過:不 commit,在原改動上修到過。** 連續兩次沒過 ⇒ 停手,回報 RC 與修法方向。
5. **本窗全部項目都 commit 後,一次列出所有 commit 請 user 授權 push**(repo、分支、hash、一行主旨;submodule 先、主 repo 後)。中途不逐顆問 push。
6. **push 一律等 user 在本窗的明確字樣。**
- 例外只有三種,用到要在回報裡寫明:
  - **過夜保護**:改動要放過夜而還沒驗收,且有外部腳本可能重設工作目錄 ⇒ 在 feature 分支做一顆 `wip:` 開頭的本地 commit;驗收通過後併成正式的一顆。wip commit 不得 push。
  - **要先出版才能驗**(外部環境、QA 環境):commit 後請 user 授權 push 到指定分支;該項標「已推待驗」,驗收結果補記。
  - **user 明說「先 commit」**:照做。
- 報告的 commits 表每顆都要填「驗收方式」與「push 狀態」。

## Commit message 紀律
- 🔴 **commit message 規範單一來源 = `{PM}\core\docs\COMMIT_MESSAGE_RULES.md`,以該檔為準。**
- 摘要:`<type>(<scope>): <做了什麼> [T-xxx]` 一行 ≤72 半形字元;**小改動整則 3~5 行、大改動 body ≤8 行、純文件一行**;body **一行一件事**,只放「為什麼／關鍵取捨／一句風險」。
- 🔴 **禁 `Co-Authored-By:` 與 `Generated with Claude Code`**(建議在 `~/.claude/settings.json` 設 `includeCoAuthoredBy: false` 從源頭關掉;**若仍出現,手動刪掉再 commit**)。
- 稽核過程、逐條清單、對照表、量化數據 —— **寫進文件或報告,不重抄進 message**。diff 即知識;docs commit 不複述文件內容,一句主旨+檔案路徑即可。
- **寫不進 8 行 = 這顆 commit 該拆。**
- **push 前自查一次 message 長度**,未推的過長 message 用 reword 修短再推。
