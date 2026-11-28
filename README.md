# Reusable Agent Skills (`pkulhc/codex-skills`)

个人科研写作与科研作图可复用 Agent 技能合集，兼容 **Codex**、**Antigravity** 与 **Claude Code**。

## 包含技能

| 技能目录 | 用途简介 | 说明文档 |
|---|---|---|
| [`illustrator-ai-figure-cleanup`](./illustrator-ai-figure-cleanup/) | 科研 `.ai` 图版无损清洗与规范化：合并打散的竖排/上下标文本框、拆分错误粘连的刻度/分组框、安全删除冗余白底/废线/无效剪切蒙版、统一出版级 Arial 字体规范（跨平台，无需 WSL2 或 MinerU） | [查看详情](./illustrator-ai-figure-cleanup/README.md) |
| [`endnote-cwyw-docx`](./endnote-cwyw-docx/) | 将 Word（`.docx`）论文中的静态引文转换为真正绑定 `.enl` 文献库的 EndNote CWYW 动态域并校验 | [查看详情](./endnote-cwyw-docx/SKILL.md) |

## 快速安装

克隆本仓库后，将需要的技能文件夹复制到对应工具的全局技能目录即可生效：

### Windows（PowerShell）
```powershell
git clone https://github.com/pkulhc/codex-skills.git "$env:TEMP\codex-skills"

# Antigravity
New-Item -ItemType Directory -Force "$env:USERPROFILE\.gemini\config\skills" | Out-Null
Copy-Item "$env:TEMP\codex-skills\illustrator-ai-figure-cleanup" "$env:USERPROFILE\.gemini\config\skills\" -Recurse -Force

# Codex
# New-Item -ItemType Directory -Force "$env:USERPROFILE\.codex\skills" | Out-Null
# Copy-Item "$env:TEMP\codex-skills\illustrator-ai-figure-cleanup" "$env:USERPROFILE\.codex\skills\" -Recurse -Force

# Claude Code
# New-Item -ItemType Directory -Force "$env:USERPROFILE\.claude\skills" | Out-Null
# Copy-Item "$env:TEMP\codex-skills\illustrator-ai-figure-cleanup" "$env:USERPROFILE\.claude\skills\" -Recurse -Force
```

### macOS / Linux
```bash
git clone https://github.com/pkulhc/codex-skills.git /tmp/codex-skills

# Antigravity
mkdir -p ~/.gemini/config/skills
cp -r /tmp/codex-skills/illustrator-ai-figure-cleanup ~/.gemini/config/skills/

# Codex:       cp -r /tmp/codex-skills/illustrator-ai-figure-cleanup ~/.codex/skills/
# Claude Code: cp -r /tmp/codex-skills/illustrator-ai-figure-cleanup ~/.claude/skills/
```
