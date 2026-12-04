## 🎨 Codex 生圖(addon:codex)
- **需要產圖時,優先派子代理用 Codex 生成**:主窗不自己生、也不改用其他生圖方式;子代理把圖存到 scratchpad,完成後回一次路徑 + 一行摘要。
- 工具:Codex 註冊成 MCP(`codex mcp-server`,user scope)。工具未出現 ⇒ 停下回報管家,不要改用其他外部服務。
- **美術資源類免問**:Logo、背景、角色、UI 圖等可直接生成;**非美術用途仍需 user 在本窗同意**。
- 送出的內容只限:生圖指令 + 美術參考圖。**不得送程式碼、帳號、server 設定、內部文件**。
- 產物一律先落 scratchpad,**交 user 目視確認後才進 repo**;commit message 註明「Codex 生成」。
- 禁止 `--dangerously-bypass-approvals-and-sandbox`;Codex 工作目錄限 scratchpad,不得讓它直接改專案檔。
- 實測:codex MCP 內有 `image_gen__imagegen`;**透明背景可、像素尺寸不保證** ⇒ 生成後自行縮放 / 裁切到目標尺寸並在報告註明原始尺寸。
