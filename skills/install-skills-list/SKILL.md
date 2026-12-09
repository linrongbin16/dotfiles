---
name: install-skills-list
description: 安装或更新外部 skills 清单：按条目链接把 skill 装进各 agent 的 skills 目录。
metadata:
  version: "0.3"
---

# 安装或更新 skills 清单

装进每个 agent 的 skills 目录：`~/.claude/skills`、`~/.codex/skills`、`~/.omp/agent/skills`。
只安装或更新，已有的 skills 保持不动。默认只装条目指向的那一个 skill；标「插件」的装该目录下全部子 skills。

## Documentation

- [find-docs](https://github.com/upstash/context7/blob/master/skills/find-docs/)
- [technical-docs-writing](https://gist.github.com/h4x3rotab/5a08422abad6093359da2c696a97a265#file-skill-md) — 建 `technical-docs-writing/` 目录，放入该 gist 的 SKILL.md
- [writing-for-agents](https://github.com/mattpocock/skills/tree/main/skills/productivity/writing-for-agents)
- [asd-ste100-skill](https://github.com/danyuchn/asd-ste100-skill) — 整仓即一个 skill

## Terminal & TUI

- [tui-master](https://github.com/josiahsiegel/claude-plugin-marketplace/tree/main/plugins/tui-master/) — 插件，装 `skills/` 下全部子 skills

## JavaScript Engine & Runtime

- [nodejs-core](https://github.com/mcollina/skills/tree/main/skills/nodejs-core/)

## Rust

- [rust-async-patterns](https://github.com/wshobson/agents/tree/main/plugins/systems-programming/skills/rust-async-patterns/)
- [BeautifulRust](https://github.com/morganlinton/BeautifulRust) — 插件，装 `skills/` 下全部子 skills

## Programming & Development

- [code-simplification](https://github.com/addyosmani/agent-skills/tree/main/skills/code-simplification/)
- [code-review-and-quality](https://github.com/addyosmani/agent-skills/tree/main/skills/code-review-and-quality/)
- [performance-optimization](https://github.com/addyosmani/agent-skills/tree/main/skills/performance-optimization/)
