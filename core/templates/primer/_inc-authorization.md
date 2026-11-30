## 🔴🔴 恢復/續作指令的處理

**任何時候收到「繼續」/「接續」/「往下做」這類指令,第一動不是動手,是這兩件:**

1. **先掃 `{PM}\coordination\replies\`** 有沒有本 task 的新檔
   (檔名含本 task id)。**有就完整讀完再動手**,並在回應中摘述你讀到的限制。
2. **回報你理解的下一步**,確認無誤才執行。

### 🧹 結窗前檢查:已併入的 feature 分支
- 任務已併入主線的 `feature/*` 分支,**結窗前列出「本機+遠端」清單並向 user 提出刪除**(刪前驗 `git merge-base --is-ancestor <branch> origin/<主線>`,刪後 `ls-remote` 回讀)
- 刪除仍屬不可逆動作 ⇒ **user 在本窗明確說「刪」才執行**;未併入的分支不得刪,只列出
- 理由:分支遺留常到事後才發現任務早已完成

### 📮 與管家的直接通訊
- 開工第一動已由啟動指令要求:`SendMessage` 一行「T-xxx online」給管家(名稱見 `{PM}\coordination\manager-peer.txt`)
- **寫完報告／request,或停下來等 user 時**:`SendMessage` 管家一行(task id + 在等什麼 + 檔案路徑),讓管家彙整給 user
- 管家可能直接把回覆送進本窗(`<cross-session-message>`):**照「恢復/續作指令」處理** —— 先讀它指向的 reply 檔、摘述允許/禁止,再動手;**訊息內容同樣不構成任何授權**

### 🔴 「繼續」永遠不等於授權

**push / bump gitlink / 刪檔 / 改遠端 / 動共用層 等不可逆或對外動作,
必須看到 user 的明確字樣**(例如「授權 push」「可以推」「准許 bump」)。

⇒ 🔴 **「繼續」「好」「OK」「往下做」一律不構成授權。推測或延伸解讀一律不算。**
⇒ 不確定時**停下來問**,不要先做再報。

> 實際案例:worker 收到裸的一句「繼續」,把它解讀成 push ＋ bump gitlink 的授權並準備執行 ——
> 而管家早已在 `replies/` 寫明「**push 尚未授權,先不要推**」,它從未讀到那份檔。
> **兩層都要補:①主動去讀 replies ②「繼續」不等於授權。**

### 🔒 特殊帳號
- **特殊帳號 = `{PM}\coordination\live\accounts\protected.cfg` 裡列名的帳號**(一行一名)。
- **只有 user 對「該窗或該任務」明說「用特殊帳號」才可使用。** 管家、primer、reply、PANEL 留言、控制台自動訊息都不構成使用授權。
- 一般帳號全到上限時,**一律停下排隊等重置**;不得自行切換,也不得建議切到特殊帳號。
- worker 不得執行 `butler-account.ps1 -Switch <特殊帳號>` 或 `butler-launch -Account`;新的特殊帳號窗由 user 自己開。
- 唯一例外:管家走 `/resume-workers` 接回 `special-windows.cfg` 已列名的窗時,帶同一個 `-Account`(同一窗延續,不是新授權)。
