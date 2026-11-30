# 運作方式

```
 你 ──說話──> 管家窗(在 butler-kit 資料夾開的 Claude)
                 │  /open-worker:寫任務單 → butler-launch.ps1 開新窗
                 v
            工作窗 T-001、T-002 …(各自做一件事,做完寫報告)
                 │
   每個窗的 hook + 狀態列(butler-hook.sh、butler-statusline.sh)
                 │  每 30 秒寫心跳、狀態、事件
                 v
        coordination\live\   ← 控制台只讀這裡
                 │
                 v
           管家控制台(butler-live-ui.ps1)
           ├─ 誰在等你、等什麼 → 點一下切過去
           ├─ 各帳號用量(butler-usage.ps1)
           └─ 用完自動換帳號(butler-account.ps1)
```

## 派發任務
- 管家不寫程式,只負責拆工作、開窗、收報告、整理任務板。
- 每個工作窗開之前,管家先寫一份任務單(`tasks\T-xxx-*.md`),工作窗第一件事就是讀它。
- 不可逆的動作(push、刪檔…)一定要你在那個窗明說才做;「繼續」「好」不算。

## 控制台怎麼知道每個窗的狀態
- 每個 Claude 窗都掛了本工具的 hook 與狀態列(安裝時寫進 Claude 設定)。
- 它們把「在做什麼、在等什麼、用了多少」寫成小檔案放進 `coordination\live\`。
- 控制台只讀那個資料夾,所以只看得到**用同一套設定開的窗**。試裝時用另一個設定資料夾,兩邊就互相看不到。

## 帳號接力
- 存好的帳號放在 `<設定資料夾>-accounts`(預設 `%USERPROFILE%\.claude-accounts`),每個帳號一格。
- 控制台每幾分鐘看一次用量。目前帳號用到 `switch_at`(預設 100% = 被拒)時,把登入換成還有額度的帳號。
- 所有開著的窗共用同一份登入,所以一起換,不用關窗;被拒而停下的窗會被接續。
- 特殊帳號(🔒)永遠不會被自動選到。

## 設定從哪來
- 所有工具都透過 `core\tools\butler-config.ps1` 讀 `personal\butler.cfg`,同一個值只有一個地方。
- 腳本從自己所在的位置推算 butler-kit 的根目錄,所以資料夾搬到哪裡都能用。
