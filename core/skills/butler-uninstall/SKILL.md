---
name: butler-uninstall
description: 移除 butler-kit 加進 Claude 設定的項目(hooks、statusLine、權限、gemini agent、skills),資料保留。口語同義:「移除管家工具」。
---
每一步先問 user。

1. 先 `-WhatIf` 給 user 看:`powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Uninstall -WhatIf`
2. user 同意才執行 `setup.ps1 -Uninstall`。它只拿掉 `personal\install-manifest.json` 記錄裡本工具加過的項目(先備份 settings.json);狀態列若是用 `-ForceStatusLine` 換掉的,會還原成原本的。其他設定不動。
3. 資料(SoT、tasks、reports、coordination、personal)與帳號登入資料一律保留;要刪資料夾須 user 明說,而且由 user 自己刪。
