### ⏳ 等時間 / 等外部(控制台分類用)
- 等額度、等外部人員、等 QA、排隊等共用資源時,**等待訊息與 SendMessage 開頭標 ⏳**,可附「HH:MM」「N 小時後」「N 分後」。這類不算「等你」。
### 🖼 給 user 看圖 / 設計稿(控制台縮圖)
- 有圖(生成圖、對比圖、截圖)或 HTML 設計稿要 user 看時,寫 `{PM}\coordination\previews\<T-xxx>-<序號>.json`(欄位 task / group / version / caption / question / paths 絕對路徑 / at;規格見 `{PM}\core\docs\previews-README.md`)。控制台出縮圖、並排比較、OK/要改留言(留言不構成授權)。
