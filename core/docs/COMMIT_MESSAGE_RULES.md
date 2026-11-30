# COMMIT_MESSAGE_RULES — commit message 單一來源

> **本檔是 commit message 規範的唯一來源**;`CLAUDE.md` 決策鐵則與 primer 模板都指向這裡,不再各自抄一份。

---

## 一、格式

```
<type>(<scope>): <做了什麼> [T-xxx]
                                    ← 空行
<body:一行一件事>
```

- **subject**:一行,**≤72 半形字元**,祈使句,句尾不加句號
- **body**:與 subject 之間空一行;**一行一件事**,不寫成段落

### type / scope

| type | 用在 |
|---|---|
| `feat` | 新功能 |
| `fix` | 修缺陷 |
| `refactor` | 不改行為的重構 |
| `docs` | 只動文件 |
| `chore` | 版本、設定、檔案搬移 |

`scope` = **專案代號或模組**:`app` / `shared` / `auth` / `build-tool`…
`[T-xxx]` 是本機任務編號,放 subject **結尾**,方便 `git log --grep`。要公開的 repo 可以不寫。

---

## 二、長度

| 改動規模 | 上限 |
|---|---|
| **小改動**(單一檔、單一目的) | **整則 3~5 行**(subject + 2~4 行 body) |
| 大改動(跨檔、含取捨) | subject + body **≤8 行** |
| 純文件 / 檔案搬移 | **subject 一行即可**,必要時加 1 行說明落點 |

**寫不進 8 行 = 這顆 commit 該拆。**

---

## 三、body 只放三件事

1. **為什麼**(不是「改了什麼」——那是 diff 的工作)
2. **關鍵取捨**:為何選 A 不選 B,一行帶過
3. **一句風險 / 警告**:如「不可 cherry-pick」「須配某相依套件 ≥ 2.1」

---

## 四、禁止事項

| 禁 | 為什麼 |
|---|---|
| **`Co-Authored-By:` 任何一行** | 不加 AI 署名。可在 Claude Code 設定 `includeCoAuthoredBy: false` 從源頭關掉;**若仍出現,手動刪掉再 commit** |
| **`🤖 Generated with Claude Code`** | 同上 |
| 稽核過程、逐條清單、對照表、量化數據 | **寫進專案文件或報告** —— diff 本身就是紀錄 |
| docs commit 複述文件內容 | 一句主旨 + 檔案路徑即可 |
| 逐檔條列「改了哪幾個檔」 | `--stat` 看得到 |
| emoji 堆疊 / 裝飾線 | — |

---

## 五、範例

### ✅ 小改動(3 行)

```
fix(auth): 登入逾時後不再重試 — 補回逾時事件的處理 [T-012]

逾時事件掛在父類的私有方法,子類拿不到,重試從沒觸發。
改在子類重新註冊;父類若改成 protected 會重複註冊,兩者要同批改。
```

### ✅ 純文件(1 行)

```
docs(shared): 補「子類拿不到父類私有事件」說明 [T-012]
```

### ❌ 反例

- 把整份文件內容重抄進 body,一顆 commit 三十幾行
- 一批 commit 大半都是 25~50 行的流水帳

---

## 六、執行

- **worker**:commit 前自己數行數;超了就刪,不要「先推了再說」
- **管家收報時抽查**:過長且**未 push** ⇒ 請它改寫(reword)後再授權 push;
  **已 push** ⇒ 不改歷史(對共用分支 force-push 的代價太高)
- 若真的要重建分支交給 user 推,**必須講明「用 `--force-with-lease`,被拒後不可 pull」**,否則舊的那串 commit 會被 pull 回來和新的混在一起

---

## 相關
`CLAUDE.md` 決策鐵則 / `core/templates/primer/_inc-commit.md`
