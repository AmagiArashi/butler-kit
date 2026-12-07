---
name: close-window
description: 結窗核可:user 說「關 T-xxx」或 worker 回報完工時,檢查報告、未讀 reply、未結 request、未 commit/未 push、未驗項、已併分支,再登記關閉。口語同義:「關 T-xxx」「這窗可以收了嗎」。
---
依據 `core/docs/RUNTIME_RULES.md` §5。**user 發起即該次關窗的授權**。**worker 完工、報告送達後,管家自己跑完下列檢查:任務已完成且每一項都過 ⇒ 管家直接關窗,不先問 user,關完用一行告知;任何一項沒過 ⇒ 列給 user、不關。** 檢查結果一次列完,不逐項打斷。

0. **窗型態**:看 `ACTIVE_WINDOWS.md` 該列的 `kind=`(或 spec 寫的型態)。**`consultant`、`kind=?`,或報告出現「未決/未動/待討論/只列方案」⇒ 沒有 user 說「可以關」就不關**,一行問 user;這一項不適用「全部通過就直接關」。worker 交完一輪報告,不代表 user 已經談完。
1. **報告**:`reports/inbox/` 或 `reports/processed/` 有晚於開窗的 `T-xxx-*.md`?
   - 沒有 → 兩個選項給 user:請它寫完再關 / 直接關(需原因,記入 `tasks/T-xxx` 歷程)。
   - 有且還在 inbox → 先跑 `/process-reports` 收掉。
2. **未清償交辦**:逐則讀 `coordination/replies/` 中點名本窗的 reply,把「指派給本窗的動作」對帳為已做/未做(不是掃檔名)。`coordination/requests/` 還有本窗未結的 → 列出。
3. **git 現場**(到該專案自己的 checkout 讀):分三種一次列給 user,任一種存在都不可帶著關窗:①**未驗收的改動**(請 user 驗,或明說放棄)②**已驗收未 commit**(請 worker commit;`wip:` commit 也算這類,要併成正式的一顆)③**已 commit 未 push**(一次列出 repo/分支/hash/主旨請 user 授權 push;user 說先不推 ⇒ 記進 `VALIDATION_QUEUE.md`「待 push」段,窗不關)。另查已併入主線的 `feature/*` 分支(列本機+遠端清單請 user 裁示;**刪除要 user 明說**)。
4. **未驗項分流**:①本窗自己改的純邏輯項 → 關窗前由 worker 自證,不外送 ②需 user/QA 目視或需外部環境才能驗 → 進 `VALIDATION_QUEUE.md`。
5. **其他佔用**:`coordination/locks/` 持有的鎖 → 先釋出。
6. **結窗前檢查**:若 `personal/RULES.md` 有「結窗前」規則(例如領域專屬的驗收分類、工具鎖),照做。
7. **判定**:全過(任務已完成、無未驗收改動、無已驗未 commit、無未 push 的 commit、無未結 request / 未讀 reply、報告第一段「留給管家 / user 的事」是空的)→ 直接往下關窗,不問 user;有任一缺口 → 缺口一次列給 user,不關,等 user 裁示([仍要關閉] / [取消])。push、刪檔、動共用層仍需 user 在該窗的明確字樣,自動關窗不改變這點。
8. **收尾**:SendMessage 請 worker 寫 HANDOVER 到 status 檔 → 第 7 步判定全過(或 user 已說關),管家執行 `powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-close.ps1 -Task T-xxx [-SessionId <完整 sid>]`(送兩次 Ctrl+C 讓 Claude 正常結束;開窗時外面包了一層會回傳 0 的 cmd,所以分頁會真的消失。更新前開的舊窗沒有這層,可能留下一個黑色「process exited」分頁,手動關掉即可)。
   - exit 0 = 已關;4 = 窗在忙或停在權限提示 → 等它停下再試;2/3 = 找不到 / 不唯一 → 核對 T 號與 session id;5/6 = 送不進或逾時 → 改請 user 到該窗輸入 `/exit`(注入的 `/exit` 不生效)。
   - **不得強制終止**(taskkill 會留空分頁);工具只關 T 號窗,管家窗不在範圍。
9. **登記**:`ACTIVE_WINDOWS.md` 移除該列、board 更新(Done 即搬 `DONE_ARCHIVE.md`;「交 QA 即 Done」需 user 明說)、解鎖、follow-up 分流(驗收→QUEUE / 沉澱→沉澱桶 / 其餘→INBOX)。
   - **裁示入歷程**:把該窗 status 中所有 `DECISION:` 行 append 到 `tasks/T-xxx` 的「## 歷程」。
   - **歸檔**:先(有開本機歷史庫時)`powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-history.ps1 -Snapshot -Why "close T-xxx"`(沒開歷史庫它會靜默結束,可略);再跑 `powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-archive.ps1 -Task T-xxx`(**先試算**,看清單無誤)→ 加 `-Apply` 實際搬。它把該 T 號的 `coordination\status\T-xxx*`、`coordination\replies\T-xxx-*`、`tmp\primer-T-xxx-*` 搬進 `coordination\status_archive\`、`coordination\replies_archive\`、`tmp\_archive\`:**只搬不刪**;目標同名就略過並回報;任務仍在 `TASK_BOARD.md`(非 Done)時會拒絕,除非 `-Force`(需有理由)。
10. **回報**:自動關窗的,對 user 一行:「T-xxx 已完成並關窗:<結果一句話>(報告路徑)」;無報告註明原因。
