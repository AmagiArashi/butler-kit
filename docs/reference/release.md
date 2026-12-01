# 發版步驟(維護者)

同事的控制台靠 GitHub Release 知道有新版、下載新版。少一步,一鍵更新就會停下來(這是故意的)。

## 每一版
1. 改 `VERSION`(例 `0.1.1`)和 `CHANGELOG.md`(把「未發佈」那段改成 `## v0.1.1(日期)`)。
   **框架檔清單**(v0.1.7 起;讓 zip 安裝的人更新前知道自己改過哪些框架檔):在第 2 步 commit 之後、第 3 步打標籤之前做:從這個 commit 打一包暫時的 zip 解開,用它產生 `core\framework-files.txt`,再另外 commit 這一個檔(清單不含它自己,其他檔不變,所以清單仍然正確):
   ```
   git -c core.autocrlf=true archive --format=zip --prefix=butler-kit/ -o pre.zip HEAD
   Expand-Archive pre.zip pre
   powershell -NoProfile -ExecutionPolicy Bypass -File core\tools\butler-manifest.ps1 -Write -Root pre\butler-kit
   copy pre\butler-kit\core\framework-files.txt core\
   ```
   第 4 步打好正式 zip 後再驗一次:解開跑 `butler-manifest.ps1 -Root <解開的 butler-kit>`,`changed` 和 `missing` 都要是空的。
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
   git -c core.autocrlf=true archive --format=zip --prefix=butler-kit/ -o butler-kit-v0.1.1.zip v0.1.1
   ```
(用 `core.autocrlf=true` 打包:沒有 .gitattributes 規則的文字檔在 zip 裡是 CRLF。`butler-to-git.ps1` 把 zip 安裝轉成 git 安裝時用同樣的規則比對,兩邊要一致。)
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
