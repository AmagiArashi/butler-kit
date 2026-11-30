# 插件:在 kit 上加自己的功能

不想改 kit 的核心檔、又想加只有自己用得到的功能(例如公司流程、特定工具的狀態),就寫成插件。kit 更新時不會動到插件,一鍵更新照常可用。

## 放在哪裡
- `personal\plugins\<插件名>\`(`personal\` 不進 git,更新不會蓋掉);或
- 任何資料夾,在 `personal\butler.cfg` 加 `plugin_dirs=<路徑>`(多個用 `;` 分隔)。路徑可以直接是一個插件資料夾,也可以是放很多插件資料夾的上層。
- 資料夾名稱以 `_` 或 `.` 開頭的會被略過(暫時關掉單一插件:改名成 `_名稱`)。
- `butler.cfg` 寫 `plugins=off` 全部關掉。

改完要重開控制台;Slack 傳話的插件在下次開「💬 Slack 傳話」時載入。

## 一個插件有哪些檔(都可省略)
| 檔 | 由誰載入 | 用 |
|---|---|---|
| `data.ps1` | 資料層 `butler-live.ps1`(也在控制台背景執行緒) | 判斷視窗狀態、收集資料 |
| `ui.ps1` | 控制台 `butler-live-ui.ps1` | 加按鈕、上方數字、底列、卡片狀態、頁尾 |
| `listen.ps1` | Slack 傳話 `addons\slack\butler-slack-listen.ps1` | Slack 指令、按鈕、定時檢查 |

每個檔用一個登記函式告訴 kit 它要掛哪些點。檔案含中文就存成 UTF-8 **有 BOM**(PowerShell 5.1)。插件可以用 kit 的函式(例 `ReadKv`、`NowEpoch`、`LastEvent`、`TB`、`KpiC`、`SbSeg`、`Btn`、`Flash`)與變數(`$PM` = kit 資料夾、`$LIVE`、`$BUTLER`、`$MgrName`、`$C` 顏色)。

## data.ps1
```powershell
Register-ButlerData @{
  name     = 'my-plugin'
  collect  = { param($cx) ... }      # 慢速收集(背景,約 10 分鐘一次);回傳值存在 env.plugins.<name>
  classify = { param($cx) ... }      # 視窗停下來時判斷在等什麼;回傳 $null 或 @{ waitType; extKind; dueAt; dueText; why }
  build    = { param($m) ... }       # 每輪整理資料時;可改 $m
}
```
- `collect` 的 `$cx`:`sessions`、`cpu`、`cpuGate`(CPU 高於這個數字時別做重的事)。
- `classify` 的 `$cx`:`sid`、`task`、`project`、`cwd`、`state`、`notif`、`waitText`(視窗最後一則訊息)、`now`。只有在 kit 自己判不出來(不是等權限、訊息也不是 ⏳ 開頭)時才問插件,第一個回答的插件算數。
  - `waitType = 'external'`:不是在等你,列到「等時間」;可再給 `extKind`(圖示由 ui.ps1 的 `extIcons` 決定)、`dueAt`(epoch)、`dueText`。
  - 其他名稱(例 `'unity'`):算「在等你」,狀態文字由 ui.ps1 的 `status` 決定。
  - `why`:一句判斷理由,顯示在卡片滑鼠提示的「判斷依據」(沒給就寫「插件 <名稱> 判為 <waitType>」)。
- `build` 的 `$m`(整個控制台的資料):
  - `$m.plugins.<name> = ...`:放自己的資料,給 ui.ps1 用;
  - `$m.redItems`、`$m.alerts`、`$m.timers`(加完 kit 會重新排序)、`$m.waitTypes`;
  - 只能放資料(字串、數字、陣列、hashtable),不能放 scriptblock 或 WPF 物件:資料會從背景執行緒交給畫面。

## ui.ps1
```powershell
Register-ButlerUi @{
  name      = 'my-plugin'
  init      = { param($win) ... }           # 控制台開啟時一次;可往 $win.FindName('TopActions') 加按鈕
  tick      = { param($m) ... }             # 每次有新資料
  kpis      = { param($m) ... }             # 回傳上方數字(用 KpiC 建)
  pills     = { param($m) ... }             # 回傳底列項目(用 SbSeg 建)
  occupy    = { param($m, $key) ... }       # CHECKOUT 列每個專案多幾行:字串或 WPF 元件
  foot      = { param($m) ... }             # 頁尾文字
  sig       = { param($m) ... }             # 你的資料摘要字串;它變了控制台才會重畫
  close     = { ... }                       # 控制台關閉時
  boardMenu = { param($task, $kind) ... }   # Slack 看板卡片 ⋯ 選單多幾項:@(@{ text = '...'; id = 'my_action' })
  status    = @{ unity = @{ icon = '🎮'; text = '需你操作 Unity'; color = 'warn' } }   # 自訂 waitType 的顯示
  extIcons  = @{ myqueue = '🔁' }           # 自訂 extKind 的圖示
}
```
畫面上的東西有變化時,記得在 `sig` 回傳會跟著變的字串,否則控制台以為沒變就不重畫。

## listen.ps1
```powershell
Register-ButlerListen @{
  name   = 'my-plugin'
  event  = { param($cx) ... }        # 擁有者傳來的訊息;回傳 $true = 已處理,kit 不再處理
  action = { param($a, $cx) ... }    # 按鈕;自己看 $a.action_id(卡片 ⋯ 選單是 quick_menu,值為 quick|<任務>|<id>)
  poll   = { ... }                   # 約每 2 秒一次
}
```
- `event` 的 `$cx`:`text`、`ch`、`ts`、`th`、`user`、`channelType`、`cfg`。
- `action` 的 `$cx`:`who`、`owners`、`isOwner`、`ch`、`mts`、`cfg`。**只處理 `isOwner` 為真的按鈕。**
- 可以用 listener 的 `Api`、`Write-Log`、`Read-Cfg`、`Find-Sid`。

## 出錯時
插件丟出的錯誤會被接住:其他插件與 kit 照常運作,控制台底列出現紅色「插件錯誤 N」,滑鼠移上去看是哪個插件、哪個掛點、第幾行;Slack 傳話的錯誤寫在 `tmp\butler-slack.log`。

## 安全
插件跟 kit 一樣以你的身分執行,能讀寫你能讀寫的一切。只裝你自己寫的或信得過的插件;不要把 token 寫在插件裡(放 repo 外,插件只記路徑)。
