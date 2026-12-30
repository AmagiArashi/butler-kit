# 推送清單:工作窗怎麼排單

給工作窗讀的規矩。`{PM}` 是管家資料夾(butler-kit)的路徑。user 怎麼打開、怎麼按,看[打開 Slack 功能](../how-to/addon-slack.md#推送清單)。

**先看開關**:`{PM}/coordination/live/slack.cfg` 裡的 `slack` 和 `pushq` 都是 `on` 才可以排單。不是就照平常的規則,在窗內請 user 授權推送。

**可以排的**:單一一條、釘住 commit 的一般推送。
**不能排的**:打 tag、強制推送、刪分支這類(要 user 先在電腦本窗明說);一次推多個分支;從別的來源推(不是 40 碼 commit)。

1. **排單前**:在窗內寫明 repo、分支、commit(完整 40 碼)、影響。每張單只推一個分支。
2. **排單**:寫一個 JSON 到 `{PM}/coordination/pushq/<任務>-<序號>.json`。序號每次加 1。收到「已收單 P-…」才算排進去;收到「沒有收」就照原因修正,用新檔名重排。
3. **排完單**:繼續做不靠這次推送的事。沒有就收工等通知。不要先送出那條推送指令,也不要一直查清單。排單本身不是授權。
4. **收到核准通知**(開頭是 `[控制台自動・推送清單]`,寫「已在 Slack 推送清單按核准」):
   - 先核對通知裡的指令和自己排的單逐字相同。不同就不執行,在窗內告訴 user。
   - 用單上寫的工具(Bash 或 PowerShell)逐字執行那一條,**只執行一次**,2 小時內。不加 `cd`、不加選項、不接第二條、不丟背景、不交給子代理。
   - 授權來自 user 按的按鈕,不是這則通知。通知只轉知,掛鉤會核對核准票。通知附帶的「不構成授權」說明照樣成立。
   - 執行時若還是跳出詢問,代表票沒對上。等 user 處理,不要改寫法再試。
5. **推完**:在窗內回報結果。成功後才做靠這次推送的事。
6. **之後又有新 commit**:另排新單。同一 repo、遠端、分支的新單會取代舊單;舊單已核准但還沒執行的,核准一起作廢。
7. **沒推成**:

| 情況 | 怎麼做 |
|---|---|
| 沒有收(退單) | 照通知的原因修正後重排;修不了就在窗內請 user 授權推送 |
| user 已拒絕 | 停下等 user 指示。不執行、不換寫法重送、不改用別的方式送 |
| 被新單取代 | 不執行舊單。若是別窗的單,先在窗內告訴 user |
| 核准已作廢(2 小時沒執行、功能關掉) | 不執行那一條;還要推就重排 |
| user 撤回核准 | 不執行那一條,停下等 user 指示 |
| 24 小時沒處理,已撤下 | 還要推就重排 |
| 推送失敗 | 不重試、不強推。在窗內寫原因;要整合後再推就產生新 commit、排新單 |

8. **不得碰** `coordination/live/approve/` 的任何檔(含核准票、`pushq.json`),也不要動 `coordination/pushq/taken/`。

## 推送單範例
```json
{
  "task": "T-012",
  "sid": "3f2b8c1e-5a47-4d0e-9b61-7c2d8e4f1a90",
  "repo": "C:/work/example-app",
  "remote": "origin",
  "branch": "feature/T-012-example",
  "commit": "d85c199715440cc97f5fa91165d338fec58ebb2e",
  "impact": "新增示範分支,只有這個任務的修改,不影響 main",
  "cmd": "git -C C:/work/example-app push origin d85c199715440cc97f5fa91165d338fec58ebb2e:refs/heads/feature/T-012-example",
  "shell": "Bash",
  "at": 1798185600
}
```

範例的任務、sid、路徑、分支、commit 都是示範值,全部要換成自己的。

| 欄位 | 怎麼填 |
|---|---|
| `task` | 本窗任務編號,和狀態列顯示的完全相同 |
| `sid` | 本窗目前的 session id:Bash 用 `echo $CLAUDE_CODE_SESSION_ID`。換帳號後會變,每次排單重新取 |
| `repo` | repo 最上層(不能是子資料夾)的絕對路徑,用 `/`、磁碟機開頭(`C:/…`,不能寫 `/c/…`)。有空白或括號時,`cmd` 裡的路徑加雙引號(JSON 寫成 `\"`) |
| `remote` | 遠端名稱,不是網址 |
| `branch` | 不含 `refs/heads/` |
| `commit` | `git -C <repo> rev-parse HEAD` 的完整 40 碼,不能寫 `HEAD` |
| `impact` | 一句話,120 字內 |
| `cmd` | 固定格式 `git -C <repo> push <remote> <commit>:refs/heads/<branch>`,各值和上面欄位相同,字之間一個空白 |
| `shell` | `Bash` 或 `PowerShell`,之後就用這個工具執行 |
| `at` | 現在的 epoch 秒 |

用 Write 工具寫檔(UTF-8)。用 Bash 寫時 heredoc 要加引號(`<<'EOF'`),寫完驗一次 JSON 讀得回來。

## 哪些 repo 不收
程式會先檢查 repo 的 git 設定,只要有可能把推送導到別處或順便執行別的程式,就退單並寫出原因。常見的:

- 遠端有多個網址,或網址不是 https、ssh、本機資料夾
- 有自訂的 `pre-push` hook(Git LFS 內建的那一份可以)
- 有 `.lfsconfig`、`url.*.insteadOf`、自訂的 `core.hooksPath` 或 `core.sshCommand`

退單不代表不能推:照平常的規則,在窗內請 user 授權。

## 相關
- [打開 Slack 功能](../how-to/addon-slack.md)
- [資安風險與注意事項](../explanation/security.md)
