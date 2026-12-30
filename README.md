# butler-kit

**Claude Code 任務派發 + 帳號自動接力工具**(Windows)。

- **派發任務**:「管家」視窗幫你開工作視窗、收報告;控制台一眼看到誰在等你。
- **帳號接力**:一個帳號額度用完,自動換到下一個,視窗接著做。
- **多個 Codex 帳號**:控制台底部「+ Codex」可以直接登入 Codex;登入後多一個「⚙ Codex 帳號」,每個工作窗可以指定用哪個 Codex 帳號,看得到 email 與方案。

## 快速開始
1. 到 [Releases](https://github.com/AmagiArashi/butler-kit/releases/latest) 下載最新的 `butler-kit-v<版本>.zip`。
2. **推薦:請 Claude 幫你裝。** 在空資料夾開 `claude`,貼上 [開始使用](docs/getting-started.md#讓-claude-幫你裝推薦) 裡的整段安裝指令,其餘它會做;只有登入、按允許這幾件事要你本人來。

**自己裝**:`powershell -NoProfile -ExecutionPolicy Bypass -File <解壓出來的 setup.ps1> -Zip <zip 路徑> -Ask`,它會放到 `C:\work\butler-kit` 再安裝。

**用 git(可選)**:想用 git 管理版本的話,不必另外申請權限,直接 clone:
```
git clone https://github.com/AmagiArashi/butler-kit.git C:\work\butler-kit
```
```
cd C:\work\butler-kit
```
```
powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Ask
```
詳細步驟看 [docs/getting-started.md](docs/getting-started.md)。

![管家控制台](docs/images/console.png)

## 需求
| 東西 | 怎麼確認有 | 沒有的話 |
|---|---|---|
| Windows 10 / 11 + PowerShell 5.1 | 開始選單找得到「Windows PowerShell」 | Windows 內建 |
| Claude Code(建議原生安裝版) | 終端機打 `claude --version` 有數字;`where claude` 看到 `claude.exe` | 照 Claude Code 官網安裝。npm 版(只有 `claude.cmd`)也能開窗,但控制台的關窗與存活偵測需要 `claude.exe` |
| Git for Windows | 終端機打 `where git` 有結果(安裝在哪都可以,健檢會自己找 Git Bash) | https://git-scm.com/download/win |
| Windows Terminal | 開始選單找得到「終端機」 | Microsoft Store 搜尋「Windows Terminal」 |
| Claude 帳號 | 能登入 claude.ai | 先註冊 |

## 文件導覽
| 我想… | 看這份 |
|---|---|
| 第一次安裝 | [開始使用](docs/getting-started.md) |
| 先試裝,不動平常的 Claude | [先試裝](docs/how-to/test-install.md) |
| 開一個工作窗 | [開一個工作窗](docs/how-to/open-worker.md) |
| 好幾個窗都要跑整套測試 | [整套測試排隊](docs/how-to/test-queue.md) |
| 對話太長,換新窗 / 重啟管家 | [換新窗](docs/how-to/new-window.md)、[重啟管家](docs/how-to/restart-manager.md) |
| 加帳號 / 自動換帳號 | [新增帳號](docs/how-to/add-account.md)、[帳號自動接力](docs/how-to/auto-switch.md) |
| 多個 Codex 帳號 / 和 Claude 帳號差在哪 | [多個 Codex 帳號](docs/how-to/addon-codex.md#多個-codex-帳號)、[為什麼不一樣](docs/how-to/addon-codex.md#claude-帳號和-codex-帳號為什麼不一樣) |
| 桌面角色 / Slack / Codex / Gemini | [mascot](docs/how-to/addon-mascot.md)、[slack](docs/how-to/addon-slack.md)、[codex](docs/how-to/addon-codex.md)、[gemini](docs/how-to/addon-gemini.md) |
| 在手機上按核准 / 推送清單 | [在手機上按核准](docs/how-to/addon-slack.md#在手機上按核准)、[推送清單](docs/how-to/addon-slack.md#推送清單) |
| 更新 / 移除 | [更新](docs/how-to/update.md)、[客製化又能一直更新](docs/how-to/customize.md)、[移除](docs/how-to/uninstall.md) |
| 查參數、設定、指令、檔案 | [setup 參數](docs/reference/setup-options.md)、[設定值](docs/reference/settings.md)、[指令](docs/reference/commands.md)、[檔案](docs/reference/files.md) |
| 了解原理 | [管家與任務窗:誰做什麼](docs/explanation/manager-and-task-windows.md)、[運作方式](docs/explanation/how-it-works.md) |
| 資安風險與注意事項 | [資安](docs/explanation/security.md) |
| 出問題了 | [疑難排解](docs/troubleshooting.md) |

## 個人化與隱私
個人化擴充請在本機請管家處理,個人化資料不要上傳。
你的設定(`personal\`)、帳號、Slack token、任務資料都只在你的電腦上,已列在 `.gitignore`。
詳見 [隱私與個人資料](docs/explanation/privacy.md)、[資安風險與注意事項](docs/explanation/security.md)。

## 回報問題
到本 repo 的 GitHub「Issues」頁開一則,附上 `setup.ps1 -Doctor` 的表格(先遮掉路徑裡的使用者名稱)。

## 授權
[MIT](LICENSE)。可以自由使用、修改、再散布;軟體照現況提供,不附任何保證。

## 給維護者
要 commit 回這個 repo,先在 clone 裡設定:
```
git config --local user.email <ID>+<帳號>@users.noreply.github.com
```
```
git config --local core.hooksPath .githooks
```
`.githooks` 會擋下作者 / 提交者信箱不是 GitHub noreply 的 commit 與 push。版本紀錄見 [CHANGELOG](CHANGELOG.md);發版步驟見 [發版](docs/reference/release.md)。
