# addons — 附屬功能

核心(`core/`)**不依賴**任何 addon:資料夾不存在時控制台照常載入(`butler-live-ui.ps1` 先 `Test-Path` 才 dot-source),
butler-launch 的 `<!-- @include? 名稱 -->` 找不到 addon 的 include 就略過。

| addon | 內容 | 啟用方式 |
|---|---|---|
| `slack/` | 推手機、Slack 傳話、Slack 核准、任務看板 | 見 `docs/how-to/addon-slack.md`(需自建 Slack App 與 token) |
| `mascot/` | 桌面提醒角色(取代 Windows 通知) | 見 `docs/how-to/addon-mascot.md` |
| `codex/` | Codex 生圖規則(primer include) | 見 `docs/how-to/addon-codex.md` |
| `gemini/` | Gemini CLI 唯讀子工作者 | 見 `docs/how-to/addon-gemini.md` |

新增 addon:`addons/<名>/`,腳本根目錄一律用 `Split-Path (Split-Path $PSScriptRoot -Parent) -Parent` 推得;要進 primer 的規則放 `addons/<名>/templates/_inc-<名>.md`。
