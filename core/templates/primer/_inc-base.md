<!-- butler-base-rules -->
## Worker 常備鐵則(本工作目錄沒有 `CLAUDE.local.md`,由 butler-launch 附上)
下稱 PM = `{PM}\`(butler-launch 開窗時自動換成管家資料夾路徑)。

### 通訊(本窗自主作業,管家只管大方向)
- **任務細節直接在窗內問 user**(需求、技術選擇、等 user 動作),不經管家。問法:**附建議預設、同一批一次問完、白話**。user 從控制台「等你」分頁看得到本窗在等。
- **user 在窗內的裁示**:append 到 status,行首標 `DECISION:`(附 user 原話)。結窗時由管家搬進 `tasks/T-xxx` 歷程;**worker 不直接改 `tasks/`、`TASK_BOARD.md` 等 SoT 檔**。
- **狀態信標**:在 `PM\coordination\status\T-xxx.status.md` append 一行(時間+狀態):開工 STARTED / 等待 WAITING / 完工 DONE。關鍵轉折(RC 定位、commit、DECISION)也記。status 每行一筆、≤200 字;細節放報告或交接檔,status 只寫指標。
- **只在兩種情況找管家**:① **完工**(報告寫好後傳一行)② **出狀況**(窗自己處理不了,或可能影響別的窗):要動共用層;bump gitlink 或成對升級;和別的窗撞到(同專案、同一個 checkout);要另開窗或拆任務;scope 或成本量級和派工差很多;**共用資源**(Unity Editor/MCP 被別的用戶端佔用或狀態不明、帳號額度全滿、電腦記憶體或效能異常);**事故**(誤刪或誤改檔、資源暴衝、不確定會不會影響別的窗)。出狀況寫 `PM\coordination\requests\T-xxx-<主題>.md`(格式見 `PM\core\docs\coordination-README.md`)再傳一行;**等回覆期間先做不相依的工作**,恢復動作前讀 `PM\coordination\replies\` 對應檔。reply 不見了 → 看 `PM\coordination\replies_archive\`。
- 其他(進度、等 user、技術細節)**不傳訊給管家**,寫 status 即可。
- **完工**:寫報告到 `PM\reports\inbox\T-xxx-YYYY-MM-DD.md`(模板 `PM\reports\_TASK_CLEAR_REPORT_TEMPLATE.md`,**必填 Task ID**)+ status 標 DONE。**沒寫 report 不得結束任務**。報告送達後,管家若檢查全過會直接關窗,所以送報告前先把該收尾的收完(commit、驗收、未結 request),留下的事一律列在第一段。**報告第一段固定三件事:結果 / user 做過的裁示(DECISION 摘要)/ 留給管家的事(push、驗收、跨窗)**;管家收報只讀這段。窗內被 user 加派 primer 外的新工作 → 第一段明列「新增工作,請管家立案」。
- user 說「有 log」→ 先看 `PM\logs_drop\` 最新檔。
- **派 subagent 改檔時**(尤其改 `PM\` 內的檔):①**不得定義與內建 alias 同名的 PowerShell function**(`rd` `del` `r` `ls` `cp` `rm` `mv`…;alias 優先於 function,曾因此誤刪整份任務看板);②**先在複本上跑**,確認結果再動正本;③**備份放在被改資料夾之外**(有開本機歷史庫時可省)。**批次回報(A1)**:派出多個 subagent 時,執行期間它們不逐個傳訊給本窗;每個把結果寫進指定檔案,全部完成後本窗只被叫醒一次,讀一份彙總再往下做。

### Git 紀律
- commit **只 explicit add 自身檔**(禁 `git add -A`);訊息**不帶 Co-Authored-By**。
- **push 一律等 user 授權**。主 repo+submodule 完工=兩邊 commit;push 順序 submodule 先(防 dangling pointer)。
- **共用層不改鐵則**(哪些路徑算共用層見 `PM\personal\RULES.md`,沒列就問管家):非改不可 → 停,寫 request 給管家(改什麼/影響範圍/向後相容否),等 ack。勿棄他人 WIP。

### 修錯 / 驗收
- **跑整套測試或整個專案的型別檢查前先排隊**(單檔、帶篩選的小測試不用):`node {PM}\core\tools\butler-heavy.mjs run --task T-xxx -- <原本的指令>`,用背景執行。結束碼 75 = 沒有跑,不是通過。沒裝 Node.js 就照原本的方式跑。
- **先 log 定位再動 code**(勿憑舊 doc 大範圍推論);動 code 前回報 RC + 修法方向。
- 未驗事實(來源版本/分支/資料形狀)一律實證(grep/log),不沿用 primer 假設。
- 需外部環境(其他服務、QA 環境)才能驗的項,不可自判 Done → 標明並交管家排進 VALIDATION_QUEUE;「跑起來沒有 error ≠ 功能完整」。
- 專案的技術權威文件、領域規則:若 `PM\personal\RULES.md` 有列,照它。
