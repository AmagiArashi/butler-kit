# 疑難排解

先跑一次健檢,很多問題它會直接說怎麼修:
```
powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Doctor
```

## 安裝
| 症狀(你看到什麼) | 原因 | 解法 |
|---|---|---|
| 「因為這個系統上已停用指令碼執行」 | 指令少了 `-ExecutionPolicy Bypass`,或公司原則鎖住 | 整行照抄說明書的指令。還是不行,請公司 IT 開放 |
| 指令貼上後被拆成兩行、跑出奇怪錯誤 | 終端機把長指令斷行了 | 指令要整行貼上。路徑有空白時用 `"` 包起來 |
| zip 解壓後執行出現「無法載入…未經數位簽署」或檔案被封鎖 | 從網路下載的 zip 被 Windows 標記 | 指令照抄帶 `-ExecutionPolicy Bypass`;還不行就在 butler-kit 資料夾跑 `Get-ChildItem -Recurse \| Unblock-File` |
| `git pull` 或 `/butler-update` 出現「not a git repository」 | 這份是用 zip 安裝的,沒有 git 紀錄 | 照 [更新](how-to/update.md#用-zip-安裝的怎麼更新) 的 zip 做法 |
| 「找不到 Git 的 bash.exe」(doctor FAIL) | 沒裝 Git for Windows,或裝在很特別的地方 | 安裝 [Git for Windows](https://git-scm.com/download/win);已經裝了就確認 `where git` 有結果,或設環境變數 `CLAUDE_CODE_GIT_BASH_PATH` 指到 `bash.exe` |
| doctor「Claude Code」WARN:npm 版 | 只有 `claude.cmd`(用 npm 裝的) | 能用,但關窗與存活偵測需要原生版;照 Claude Code 官網改裝原生版 |
| 解壓後多一層資料夾(`…\butler-kit-v0.1.0\butler-kit\`) | 「解壓縮全部」的預設目的地 | 用 `setup.ps1 -Zip <zip> -InstallDir C:\work\butler-kit`,或解壓時目的地改成 `C:\work` |
| 預演(`-WhatIf`)看起來像裝好了 | — | 預演最後會寫「預演完畢,沒有寫入任何檔案」;拿掉 `-WhatIf` 才會真的安裝 |
| doctor:hooks FAIL | 設定檔裡沒有指向這個資料夾的 hook | 重跑 `setup.ps1`(沒換資料夾就不用帶參數) |
| doctor:statusLine FAIL「是別的狀態列」 | 你已經裝過別的狀態列 | 要換成本工具的:`setup.ps1 -ForceStatusLine`(舊的會記下) |
| doctor:.ps1 編碼 FAIL | 檔案被編輯器存掉了 BOM | 用 `git checkout -- <檔名>` 還原,或重新 clone |
| 「編譯失敗」或沒有 exe(WARN) | 找不到 .NET Framework 4 的 `csc.exe` | 控制台改用 `powershell -STA -File core\tools\butler-live-ui.ps1` 開;留言會改在下一句帶入 |

## 控制台
| 症狀 | 原因 | 解法 |
|---|---|---|
| 控制台沒出現 | exe 沒編,或已經開著一個(只能開一個) | 看工作列有沒有「管家控制台」;沒有就跑 `core\tools\butler-live.exe` |
| 看不到某個視窗 | 那個窗不是用這套設定開的(別的設定資料夾、別的狀態列) | 用管家開窗(`/open-worker`);狀態列 30 秒更新一次,稍等 |
| 開了兩個同名的控制台 | 平常的一個 + 試裝的一個 | 各自只顯示自己那套設定的窗,不會互相影響 |
| 按「停靠」或「切過去」跑到另一套安裝的窗 | 兩套安裝的視窗標題一樣 | 試裝的窗標題會自動加 ` [butlertest]` 之類的標記;更新後要關掉舊的管家窗再用 `butler-manager.ps1` 重開 |
| 工作窗回報「online 送不到」 | 開過兩個管家窗,地址記成已關掉的那個 | 在留下來的管家窗打 `/boot`,它會更新 `coordination\manager-peer.txt` |
| 卡片紅框加一行「⚠ 控制台留言沒進窗」或「換號後沒接續」 | 留言已送進那個窗,但 Claude Code 把它放在佇列裡沒開始處理(控制台已自動試著喚醒一次) | 點那張卡片停靠過去,在窗內點一下;放出來後紅字自己消失 |
| 預覽大圖只看得到左上角 | v0.3.2 以前預覽不會縮放,有些圖還會被放大好幾倍 | 更新到新版;預設縮到視窗,要看原圖按「原始大小(可捲動)」 |
| 新開的工作窗一直沒回報上線 | v0.1.0~v0.3.2 開窗時讀錯 `manager-peer.txt` 的位置,工作窗沒拿到上線指示 | 更新到新版;已開著的窗可在窗內請它把「T-xxx online」傳給管家 |
| Unity MCP 顯示管家占了一個連線 | v0.4.0 以前,管家窗會連上第一個找到的 Unity | 更新到新版,重開管家窗 |
| 開很久的窗突然每個指令都失敗 | 外掛重複寫入環境設定,檔案太長 | 更新到新版,控制台會自動清;已經壞掉的窗要關掉再接回 |
| 「重啟管家」停在等交接 | 舊管家在忙,或沒看到留言 | 控制台 3 分鐘後會問你:再等、跳過、取消 |
| `claude` 找不到 | Claude Code 沒裝,或裝完沒重開終端機 | 裝好 Claude Code 後重開終端機 |

## 帳號
| 症狀 | 原因 | 解法 |
|---|---|---|
| 按「開登入視窗」沒反應 | Windows Terminal 沒裝 | 從 Microsoft Store 裝 Windows Terminal |
| 「還沒有偵測到完成的登入」 | 登入視窗還沒 `/exit` | 在登入視窗打 `/exit`,再按「登入完成,匯入」 |
| 沒有自動換帳號 | 只存了 1 個帳號,或「自動切換 關」 | 至少加 2 個帳號;點控制台底部「自動切換」打開 |
| 紅字「切換到 … 失敗:它存的登入已經失效」 | 那個帳號存的登入過期了,已自動換回原帳號 | 底部那格會變成橘色「⟳ 需要重登」;點它 →「開登入視窗」→ 登入後 `/exit`,控制台自動匯入並切過去 |
| 帳號格顯示「⟳ 需要重登」 | 存的登入失效,自動換號會跳過它 | 同上;不想再用這個帳號就在同一個小窗按「移除這個帳號…」 |
| 匯入時說登入終端機還開著(`wait …`) | 登入視窗還沒關。開著的登入視窗之後會自己更新登入,存檔那份就會再失效 | 在登入視窗打 `/exit`,再匯入一次 |
| 重新登入過,隔天又切不過去 | 匯入時登入視窗還開著(舊版沒擋) | 更新到新版,重新登入一次,記得 `/exit` |
| 換帳號後各窗都要重新用瀏覽器登入 | v0.1.0~v0.1.5 會把過期的舊登入換回去 | 更新到新版;要重新登入的帳號用「+ 帳號」重新匯入 |
| 換帳號後視窗停在「This session belongs to another account」 | v0.4.0 以前每個窗都要自己按;或寫了 `approve_moves=off`;或目標是特殊帳號 | 選「Continue」就會接續。要自動同意就更新到新版,並把 `approve_moves` 設成 `on` |
| 卡片寫「目前帳號不能用 …(要另購用量額度,不是額度用完)」 | 這個帳號的方案不能用那個模型 | 在窗內 `/model` 換模型,或換到能用的帳號 |
| 額度滿後有的窗沒收到接續通知、一直停著 | v0.1.0~v0.1.5 認不得新版 Claude Code 的「Usage limit reached」寫法 | 更新到新版;停著的窗手動送一句「繼續」 |

## Slack
| 症狀 | 原因 | 解法 |
|---|---|---|
| 手機收不到 | `enabled=off`(試跑)、沒填 `user_id`、或「📱 推手機」沒開 | 看 [addon-slack](how-to/addon-slack.md) 第 4 步 |
| 收得到但回話沒送進視窗 | `listen=off`,或沒開 Socket Mode / 沒訂 `message.im` | `listen=on`;照 [slack-app-setup](how-to/slack-app-setup.md) 第 2、4 步 |
| 看板卡片按鈕沒反應 | Interactivity 沒開 | slack-app-setup 第 6 步 |
| 頂列只有一顆「Slack」,看不到其他 Slack 按鈕 | 總開關是關的 | 按一下打開 |
| 按「🔌 Slack」打開後還是什麼都沒送 | 其他開關預設是關的,或 `enabled=off` | 按「📱 推手機」「💬 Slack 傳話」;`slack.cfg` 寫 `enabled=on` |
| Slack 沒出現核准按鈕,推播寫「請回電腦按」 | 沒掛 hook、沒填 `board_channel`、「🔐 Slack 核准」沒開,或那個指令只能在電腦按 | 看推播上寫的原因;照 [在手機上按核准](how-to/addon-slack.md#在手機上按核准) |
| 「Slack 核准」後面寫「(不含指令)」 | 舊版同意過的範圍不含指令 | 按一下關掉,再按一次看完新說明後打開 |
| 傳圖片後說沒有讀檔權限 | App 沒有 `files:read` | 加上後到「Install App」按「Reinstall」 |
| 推送單沒有收 | repo 有自訂的 git 設定,或單的格式不對 | 看視窗收到的原因;[哪些 repo 不收](reference/slack-push-list.md#哪些-repo-不收) |
| 核准推送後,電腦還是跳出詢問 | 指令和單上不同,或超過 2 小時 | 在電腦上看清楚再按,或請視窗重新排單 |
| 改了權限還是不行 | 改 scope 後沒重新安裝 App | App 設定頁「Install App」→「Reinstall」 |

## 桌面角色
| 症狀 | 原因 | 解法 |
|---|---|---|
| 角色不見了,只剩 🐾 | 被隱藏 | 點 🐾 |
| 完全沒有角色 | 「🐱 桌面角色:關」 | 控制台上方打開 |

## 舊版問題
| 症狀 | 原因 | 解法 |
|---|---|---|
| 寫檔被擋:「reports/processed/… 已存在。歸檔不可覆蓋」,但你寫的不是那裡 | 舊版歸檔防護只看內容或指令文字有沒有提到路徑 | v0.1.0 起:寫檔只看目標路徑;指令只看「搬移 / 複製到歸檔夾」那一段,提到路徑的 echo、刪暫存不會再被擋 |

## 常見問題
- **會不會動到我平常用的 Claude?** 試裝時用新的設定資料夾就不會,見 [test-install](how-to/test-install.md)。
- **token 會被上傳嗎?** 不會,見 [privacy](explanation/privacy.md)。
