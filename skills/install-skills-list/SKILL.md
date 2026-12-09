---
name: install-skills-list
description: 安装/更新的 skills 清单
metadata:
  version: "0.2"
---

# 安装或更新 skills 清单

安装位置：各 agent 的 skills 目录（`~/.dsh/skills`、`~/.claude/skills`、`~/.codex/skills`、`~/.omp/agent/skills`）。
默认只安装条目链接所指向的单个 skill；仅在条目明确标注「全部子 skills」时，才安装该目录下的每个子 skill。
注意：不要删除已经存在的 skills，只安装或更新。

## Documentation

- [find-docs](https://github.com/upstash/context7/blob/master/skills/find-docs/): 仅安装 `find-docs` 这一个子 skill，不要整个仓库安装。
- [technical-docs-writing](https://gist.github.com/h4x3rotab/5a08422abad6093359da2c696a97a265#file-skill-md): 创建 `technical-docs-writing` 目录并将该 github gist SKILL.md 放进去。
- [writing-for-agents](https://github.com/mattpocock/skills/tree/main/skills/productivity/writing-for-agents): 仅安装 `writing-for-agents` 这一个子 skill，不要整个仓库安装。
- [asd-ste100-skill](https://github.com/danyuchn/asd-ste100-skill): 安装整个仓库，整个仓库是一个 skill。

## Terminal & TUI

- [tui-master](https://github.com/josiahsiegel/claude-plugin-marketplace/tree/main/plugins/tui-master/)：这是插件，安装其 `skills/` 下的全部子 skills（不要只装其中一个）。

## JavaScript Engine & Runtime

- [nodejs-core](https://github.com/mcollina/skills/tree/main/skills/nodejs-core/)：仅安装 `nodejs-core` 这一个子 skill，不要整仓安装。

## Rust

- [rust-async-patterns](https://github.com/wshobson/agents/tree/main/plugins/systems-programming/skills/rust-async-patterns/)：仅安装 `rust-async-patterns` 这一个子 skill，不要整仓安装。
- [BeautifulRust](https://github.com/morganlinton/BeautifulRust): 这是插件，安装其 `skills` 下的全部子 skills（不要只装其中一个）。

## Programming & Development

- [code-simplification](https://github.com/addyosmani/agent-skills/tree/main/skills/code-simplification/)：仅安装 `code-simplification` 这一个子 skill，不要整仓安装。
- [code-review-and-quality](https://github.com/addyosmani/agent-skills/tree/main/skills/code-review-and-quality/)：仅安装 `code-review-and-quality` 这一个子 skill，不要整仓安装。
- [performance-optimization](https://github.com/addyosmani/agent-skills/tree/main/skills/performance-optimization/)：仅安装 `performance-optimization` 这一个子 skill，不要整仓安装。
