<!-- butler-base-rules -->
## Worker 常備鐵則(本工作目錄沒有 `CLAUDE.local.md`,由 butler-launch 附上)
下稱 PM = `{PM}\`(butler-launch 開窗時自動換成管家資料夾路徑)。

### 通訊(檔案匯流排)
- **狀態信標**:在 `PM\coordination\status\T-xxx.status.md` append 一行(時間+狀態):開工 STARTED / 等待 WAITING / 完工 DONE。關鍵轉折(RC 定位、commit、等拍板)也記。
- **要管家協調/拍板/push-ack**:寫 `PM\coordination\requests\T-xxx-<主題>.md`(格式見 `PM\core\docs\coordination-README.md`),然後在窗內跟 user 說一句「已送協調請求」。**等 ack 期間先做不相依的工作**;恢復動作前讀 `PM\coordination\replies\` 對應檔。
- **完工**:寫報告到 `PM\reports\inbox\T-xxx-YYYY-MM-DD.md`(模板 `PM\reports\_TASK_CLEAR_REPORT_TEMPLATE.md`,**必填 Task ID**)+ status 標 DONE。**沒寫 report 不得結束任務**。窗內被 user 加派 primer 外的新工作 → report 內明列「新增工作,請管家立案」。
- user 說「有 log」→ 先看 `PM\logs_drop\` 最新檔。

### Git 紀律
- commit **只 explicit add 自身檔**(禁 `git add -A`);訊息**不帶 Co-Authored-By**。
- **push 一律等 user 授權**。主 repo+submodule 完工=兩邊 commit;push 順序 submodule 先(防 dangling pointer)。
- **共用層不改鐵則**(哪些路徑算共用層見 `PM\personal\RULES.md`,沒列就問管家):非改不可 → 停,寫 request 給管家(改什麼/影響範圍/向後相容否),等 ack。勿棄他人 WIP。

### 修錯 / 驗收
- **先 log 定位再動 code**(勿憑舊 doc 大範圍推論);動 code 前回報 RC + 修法方向。
- 未驗事實(來源版本/分支/資料形狀)一律實證(grep/log),不沿用 primer 假設。
- 需外部環境(其他服務、QA 環境)才能驗的項,不可自判 Done → 標明並交管家排進 VALIDATION_QUEUE;「跑起來沒有 error ≠ 功能完整」。
- 專案的技術權威文件、領域規則:若 `PM\personal\RULES.md` 有列,照它。
