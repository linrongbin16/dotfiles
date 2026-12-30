---
name: install-skills-list
description: 安装或更新外部 skills 清单：按条目链接把 skill 装进各 agent 的 skills 目录。
metadata:
  version: "0.4"
---

# 安装或更新 skills 清单

装进每个 agent 的 skills 目录：`~/.claude/skills`（claude专用）、`~/.agents/skills`（codex、opencode、omp共享）。
只安装或更新，已有的 skills 保持不动。默认只装条目指向的那一个 skill；或安装指定目录下的全部子 skills；或执行 `npx skills` 命令安装。虽然 `npx skills` 命令不支持 omp，但 omp 可以自动发现 `~/.agents/skills` 下的 skills。

## Documentation

- [writing-for-agents](https://github.com/mattpocock/skills/tree/main/skills/productivity/writing-for-agents): 执行命令 `npx skills add https://github.com/mattpocock/skills/tree/main/skills/productivity/writing-for-agents --agent claude-code codex opencode -g -y --copy`
- [technical-docs-writing](https://gist.github.com/h4x3rotab/5a08422abad6093359da2c696a97a265#file-skill-md): 建 `technical-docs-writing/` 目录，放入该 gist 的 SKILL.md
- [asd-ste100-skill](https://github.com/danyuchn/asd-ste100-skill): 执行命令 `npx skills add https://github.com/danyuchn/asd-ste100-skill --agent claude-code codex opencode -g -y --copy`
- [ascii-diagram](https://github.com/SethGammon/Citadel/tree/main/skills/ascii-diagram)
- [lieflat-less-ai-tone](https://github.com/larashero3-dotcom/lieflat-less-ai-tone): 执行命令 `npx skills add larashero3-dotcom/lieflat-less-ai-tone --agent claude-code codex opencode -g -y --copy`

## Terminal & TUI

- [tui-master](https://github.com/josiahsiegel/claude-plugin-marketplace/tree/main/plugins/tui-master/): 安装 `skills/` 下全部子 skills
- [terminal-concepts](https://github.com/shepherdjerred/monorepo/tree/main/packages/dotfiles/dot_agents/skills/terminal-concepts)
- [terminal-codes](https://github.com/jachin/run-pty-zig/tree/main/.opencode/skills/terminal-codes): 为 SKILL.md 添加一个简单的 YAML formatter
- [terminal-emulation](https://github.com/totallyGreg/claude-mp/tree/main/plugins/terminal-guru/skills/terminal-emulation)
- [tmux-dev](https://github.com/totallyGreg/claude-mp/tree/main/plugins/terminal-guru/skills/tmux-dev)
- [tui-debug](https://github.com/ShortArrow/skills/tree/main/skills/tui-debug)
- [tui-qa](https://github.com/dagger/dagger/tree/main/skills/tui-qa)

## Front Design & UI/UX

- [frontend-design](https://github.com/anthropics/skills/tree/main/skills/frontend-design)
- [web-design-guidelines](https://github.com/vercel-labs/agent-skills/tree/main/skills/web-design-guidelines): 执行命令 `npx skills add vercel-labs/agent-skills --skill web-design-guidelines --agent claude-code codex opencode -g -y --copy`
- [taste-skill](https://github.com/Leonxlnx/taste-skill/tree/main/skills/taste-skill): 执行命令 `npx skills add https://github.com/Leonxlnx/taste-skill --skill design-taste-frontend --agent claude-code codex opencode -g -y --copy`

## JavaScript Engine & Runtime

- [node](https://github.com/mcollina/skills/tree/main/skills/node/)
- [nodejs-core](https://github.com/mcollina/skills/tree/main/skills/nodejs-core/)
- [modern-web-guidance](https://github.com/GoogleChrome/modern-web-guidance-src): 执行命令 `npx modern-web-guidance@latest install --agent claude-code codex opencode -g -y --copy`

## Rust

- [rust-async-patterns](https://github.com/wshobson/agents/tree/main/plugins/systems-programming/skills/rust-async-patterns/): 执行命令 `npx skills add wshobson/agents --skill rust-async-patterns --agent claude-code codex opencode -g -y --copy`
- [BeautifulRust](https://github.com/morganlinton/BeautifulRust): 执行命令 `npx skills add morganlinton/BeautifulRust --agent claude-code codex opencode -g -y --copy`

## Programming & Development

- [code-simplification](https://github.com/addyosmani/agent-skills/tree/main/skills/code-simplification/): 执行命令 `npx skills add addyosmani/agent-skills --skill code-simplification --agent claude-code codex opencode -g -y --copy`
- [code-review-and-quality](https://github.com/addyosmani/agent-skills/tree/main/skills/code-review-and-quality/): 执行命令 `npx skills add addyosmani/agent-skills --skill code-review-and-quality --agent claude-code codex opencode -g -y --copy`
- [performance-optimization](https://github.com/addyosmani/agent-skills/tree/main/skills/performance-optimization/): 执行命令 `npx skills add addyosmani/agent-skills --skill performance-optimization --agent claude-code codex opencode -g -y --copy`
