---
name: butler-addon
description: 安裝 butler-kit 附屬功能(slack、mascot、codex、gemini)或說明怎麼打開。口語同義:「打開 Slack 功能」「裝 gemini」「桌面角色怎麼開」。用法 /butler-addon <名>。
---
附屬功能 = `addons/<名>/`;資料夾在,控制台就載入(核心不依賴它們)。每項的完整步驟在 `docs/how-to/addon-<名>.md`。

1. 讀 `docs/how-to/addon-<名>.md` 的「開始前」與「步驟」,先把前置需求講給 user(要裝的 CLI、要自建的 Slack App…)。
2. user 同意後跑:`powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Addon <slack|mascot|codex|gemini>`
   - gemini:把 agent 放到 `<設定資料夾>\agents\gemini.md`、允許清單加 `gemini-ask.ps1`(改 settings.json 前自動備份,記進 manifest,`-Uninstall` 會拿掉)。
   - slack:只建 `%USERPROFILE%\.butler-slack\` 並檢查 token 檔在不在;**token 由 user 自己放,不代填、不讀出、不印**。自建 Slack App 照 `docs/how-to/slack-app-setup.md`。
   - codex:印出 `claude mcp add codex …` 指令,請 user 自己在終端機跑。
   - mascot:不用安裝,說明控制台上方的開關。
3. 控制台要重開才吃到新功能:**重啟前先問 user**。
