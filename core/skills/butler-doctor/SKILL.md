---
name: butler-doctor
description: 檢查 butler-kit 安裝是否健康(根目錄推算、hooks / statusLine 指向、腳本語法與編碼、exe、執行資料、設定值)。口語同義:「檢查管家工具」「控制台怪怪的」。
---
唯讀檢查,不修任何東西。

1. 跑 `powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Doctor`,把 PASS / WARN / FAIL 表貼給 user。
2. 每個 FAIL / WARN 給一句修法(多半是「重跑 setup.ps1」;狀態列被別的工具佔用 = 問 user 要不要 `-ForceStatusLine`)。
3. 要修的動作照 `/butler-setup` 的流程,先問 user 再做。
