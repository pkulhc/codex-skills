# Illustrator AI Figure Cleanup (`illustrator-ai-figure-cleanup`)

面向科研作图（R / `ggplot2` / Python 导出 PDF/SVG 后在 Adobe Illustrator 中拼版保存的 `.ai` 文件）的自动化无损清洗与排版规范化技能。

## 用来干什么

在不改动原图字号、字形、颜色、图层和物理坐标（`0.00 pt` 对齐）的前提下，一键解决科研 `.ai` 图版的 4 类高频痛点：

1. **合并被打散的文本框**：把被拆碎的竖排轴标题与含上下标/数学符号的标注（如 `-log₁₀ P`、`CD8⁺ CD44⁺ CD62L⁻`、`Σpᵢ²`、`10⁻³`、`Δ = 0.90`）合并为单个可编辑文本框，保留原逐字符字体与上下标基线偏移。
2. **拆分被错误合并的文本框**：把同一基线上被 PDF 导入器用超大字距或多空格粘在一起的刻度/分组标签（如 `02,0004,000`、`ControlAAA`、`CD14 MonoCD16 Mono`）精准拆分为独立文本框。
3. **清理多余矢量与无效蒙版**：安全删除底层无用白色背景矩形、不可见占位框、孤立锚点、完全重合的废线以及未实际裁切内容的冗余嵌套剪切蒙版（严格保护显微照片/WB 裁切蒙版、溢出绘图区裁剪蒙版及带描边白底图形）。
4. **统一出版级字体规范**：统一全稿图版为 `Arial` 及一致字号层级、重置被拉伸变形的文字缩放、规范统计量/基因名斜体，并内置 `SymbolMT → Unicode` 映射表防止切字体导致数学/希腊符号乱码。

**环境特点**：
- 跨平台支持 **Windows / macOS / Linux**，**不依赖 WSL2，也不依赖 MinerU**；
- 内置 Adobe Illustrator 2026（30.1）防闪退规范（规避 `createOutline()`、`characters[].remove()` 等原生崩溃点），修改前自动备份原 `.ai` 文件并记录实时日志。

---

## 怎么安装

### 方式一：直接克隆整个仓库后复制技能目录

**Windows（PowerShell）**：
```powershell
git clone https://github.com/pkulhc/codex-skills.git "$env:TEMP\codex-skills"

# 安装到 Antigravity 全局技能目录
Copy-Item "$env:TEMP\codex-skills\illustrator-ai-figure-cleanup" "$env:USERPROFILE\.gemini\config\skills\" -Recurse -Force

# 如使用 Codex，复制到：
# Copy-Item "$env:TEMP\codex-skills\illustrator-ai-figure-cleanup" "$env:USERPROFILE\.codex\skills\" -Recurse -Force

# 如使用 Claude Code，复制到：
# Copy-Item "$env:TEMP\codex-skills\illustrator-ai-figure-cleanup" "$env:USERPROFILE\.claude\skills\" -Recurse -Force
```

**macOS / Linux**：
```bash
git clone https://github.com/pkulhc/codex-skills.git /tmp/codex-skills

# Antigravity
mkdir -p ~/.gemini/config/skills
cp -r /tmp/codex-skills/illustrator-ai-figure-cleanup ~/.gemini/config/skills/

# Codex：cp -r /tmp/codex-skills/illustrator-ai-figure-cleanup ~/.codex/skills/
# Claude Code：cp -r /tmp/codex-skills/illustrator-ai-figure-cleanup ~/.claude/skills/
```

### 运行环境要求（极简）
- **Adobe Illustrator**（Windows / macOS，推荐 2022–2026）。
- **Python 审计脚本**（`scripts/ai_ate_audit.py`）：
  - **Python 3.14+**：零额外依赖（内置 `compression.zstd`）；
  - **Python 3.8–3.13**：任选其一即可：`pip install zstandard` 或安装系统 `zstd` 命令；
  - **无 Python 环境**：也可直接在 Illustrator 内按 `Ctrl+F12`（macOS `Cmd+F12`）运行自带的只读兜底脚本 `scripts/ai_audit_in_illustrator.jsx`。

---

## 怎么使用

安装后重启或新开对话，直接把 `.ai` 文件夹路径发给 Agent，例如：

> 用 `illustrator-ai-figure-cleanup` 检查并优化 `D:\path\to\Figures\` 下的 `.ai` 图版，合并被打散的竖排/上下标文本，拆分粘连的刻度与分组框，清理多余白色背景和无效蒙版，并统一字体规范。

Agent 会自动完成：
1. 只读扫描全部 `.ai` 文件并列出问题清单；
2. 生成经过 ES3 与防闪退静态校验的 `.jsx` 修复脚本（运行前自动备份原文件）；
3. 提示您在 Adobe Illustrator 中按 **`Ctrl + F12`**（macOS **`Cmd + F12`**）一键运行该 `.jsx`；
4. 运行完成后自动做 ATE 结构与 PDF `Tm` 坐标双层复核。
