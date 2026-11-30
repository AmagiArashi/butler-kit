# 發版步驟(維護者)

同事的控制台靠 GitHub Release 知道有新版、下載新版。少一步,一鍵更新就會停下來(這是故意的)。

## 每一版
1. 改 `VERSION`(例 `0.1.1`)和 `CHANGELOG.md`(把「未發佈」那段改成 `## v0.1.1(日期)`)。
2. commit。時間用 UTC、信箱用 GitHub noreply(`.githooks` 會擋)、訊息不寫任務號:
   ```
   TZ=UTC git commit -m "release: v0.1.1"
   ```
3. 打標籤(要和 `VERSION` 一樣,前面加 `v`):
   ```
   git tag v0.1.1
   ```
4. 打包 zip。最上層資料夾要是 `butler-kit\`:
   ```
   git archive --format=zip --prefix=butler-kit/ -o butler-kit-v0.1.1.zip v0.1.1
   ```
5. 產生 `.sha256`,格式是「64 位 hash、兩個空白、檔名」(`sha256sum` 在檔名前多一個 `*` 也可以):
   ```
   sha256sum butler-kit-v0.1.1.zip > butler-kit-v0.1.1.zip.sha256
   ```
6. push commit 與標籤。
7. 在 GitHub 建 Release:標籤選 `v0.1.1`、說明貼 CHANGELOG 那一段、上傳 `butler-kit-v0.1.1.zip` 和 `butler-kit-v0.1.1.zip.sha256` 兩個附件。

## 發完檢查
- 用一台舊版安裝跑 `powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-update-check.ps1 -Print`,`latest` 是新版、`newer` 是 True。
- 一鍵更新會擋下的情況:附件檔名不對、少 `.sha256`、hash 不符、zip 裡 `VERSION` 和標籤不同。

## 相關
- [更新到新版本](../how-to/update.md)
- [資安風險與注意事項](../explanation/security.md) 第 13 項
