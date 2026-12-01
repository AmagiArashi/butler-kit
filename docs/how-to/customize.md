# 客製化,又能一直更新主線

butler-kit 的檔案分兩類:**框架**(更新時換成新版)和**個人**(更新永遠不動)。
想改的東西放在「個人」這一側,就能一邊照自己的習慣用、一邊一直更新到最新版。

## 想改什麼 → 放哪裡

| 想改的 | 放哪裡 | 怎麼做 |
|---|---|---|
| 管家名稱、預設 model、自動換帳號門檻、要不要檢查新版 | `personal\butler.cfg` | 一行一個 `key=value`,全部設定見 [設定](../reference/settings.md) |
| 控制台各種開關(桌面角色、通知、Slack…)、提醒門檻 | `coordination\live\*.cfg` | 多半在控制台上按一下就會寫好 |
| 管家要多守的規則(開窗前、收報時、push 前…) | `personal\RULES.md` | 範本在 `personal.example\RULES.md` |
| 專案清單、共用層路徑 | `personal\projects.csv`、`personal\shared-layer.txt` | 範本在 `personal.example\` |
| 每個工作窗都要帶的固定說明 | `personal\templates\_inc-personal.md` | 範本在 `personal.example\templates\` |
| 自己的指令(skill) | `personal\skills\<名稱>\SKILL.md` | 說明在 `personal.example\skills\README.md` |
| 控制台的按鈕、數字、底列、卡片狀態、視窗大小;Slack 指令;判斷視窗在等什麼 | **插件** `personal\plugins\<名稱>\` | 用下面的指令產生骨架,寫法見 [插件](../reference/plugins.md) |

**不要直接改框架檔**(`core\`、`addons\`、`docs\`、`setup.ps1`、`CLAUDE.md` 等):
- zip 安裝:下次更新會換成新版,舊檔只留一份備份;
- git 安裝:更新會停下來,要先處理掉你的改動才能更新。

## 建一個插件
在 butler-kit 資料夾開終端機:
```
powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-plugin-new.ps1 -Name my-tweaks
```
**做到了**:出現 `personal\plugins\my-tweaks\ui.ps1` 和 `README.md`;重開控制台,上方多一顆「my-tweaks」按鈕。
- 要判斷視窗狀態、收集資料:加 `-Data`;要 Slack 指令:加 `-Listen`。
- 暫時關掉:把資料夾改名成 `_my-tweaks`。
- 不會寫?把想要的效果講給管家聽,請它照 `docs\reference\plugins.md` 幫你寫進這個插件。

## 插件做不到時
插件只能掛在 kit 開放的位置(看 [插件](../reference/plugins.md) 的清單)。真的需要改框架才能做到時:
1. **先回報**:把「想做什麼、為什麼插件做不到」告訴維護 kit 的人(或請管家整理成一段話)。最好的結果是 kit 多開一個掛勾,大家都能用插件做到。
2. **等不及、一定要先改框架**:先在控制台按「改用 git 更新…」(更新視窗或「已是最新版」視窗裡都有),再改。git 安裝會記住你改了哪些檔,更新時遇到它們會停下,不會默默蓋掉;到時請管家幫你把改動搬到新版或改成插件。

## 更新前怎麼知道自己改過哪些框架檔
- **zip 安裝**:v0.1.7 起,更新視窗會列出「你改過的框架檔」,按「更新」前先看一眼。也可以自己查:
  ```
  powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-manifest.ps1
  ```
  `changed` 裡列的就是和你安裝的版本不同的框架檔。
- **git 安裝**:在 butler-kit 資料夾跑 `git status`,列出來的就是。

## 檢查新版
- 控制台一天自動查一次;控制台重開、而且上次查已超過 1 小時,也會再查。
- 想立刻查:點控制台標題旁的版本號(「↻ 檢查更新」)。
