---
name: install-agents-md
description: >-
  Wire the dotfiles checkout's shared ./AGENTS.md into the global instruction
  file of Claude Code, Codex, omp, OpenCode, and dsh. Use when an agent's global
  rules are missing, after installing the agent CLIs, or to re-apply ./AGENTS.md
  after it changed.
metadata:
  version: "0.3"
---

# Wire the shared `AGENTS.md` into every agent

`./AGENTS.md` in this checkout is the single source of the shared agent rules.
Run this skill once per machine.

`AGENTS.md` is wrapped in `<!-- .dotfiles/AGENTS.md -->` — the first marker
opens the managed block, the second closes it. Two mechanisms put it in front
of an agent:

- **Import** — a line `@/absolute/path/AGENTS.md`; the agent reads the checkout
  live, so edits apply without reinstalling.
- **Managed block** — the file itself, delimited by the markers; for agents
  without import syntax.

## Target files

| Agent       | Instruction file                                                              | Mechanism     |
| ----------- | ----------------------------------------------------------------------------- | ------------- |
| Claude Code | `~/.claude/CLAUDE.md`                                                          | import line   |
| Codex       | `~/.codex/AGENTS.md`                                                           | managed block |
| omp         | `${PI_CODING_AGENT_DIR:-$HOME/${PI_CONFIG_DIR:-.omp}/agent}/AGENTS.md`         | import line   |
| OpenCode    | `${OPENCODE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/opencode}/AGENTS.md` | managed block |
| dsh         | `${DSH_HOME:-$HOME/.dsh}/AGENTS.md`                                            | managed block |

Resolve omp, OpenCode, and dsh as the table does; never hardcode `~/.omp/agent`,
`~/.config/opencode`, or `~/.dsh`. `PI_CODING_AGENT_DIR` replaces omp's agent
directory, `PI_CONFIG_DIR` renames the `.omp` root, `OPENCODE_CONFIG_DIR`
replaces the OpenCode config directory, `XDG_CONFIG_HOME` moves `.config`, and
`DSH_HOME` replaces dsh's home directory. dsh also loads `AGENTS.md` from the
shared agents root (`DSH_AGENTS_HOME`, default `~/.agents`); target only its
home file so that root stays untouched. Create a missing parent directory.

## Apply

- **Import agents (Claude Code, omp).** The instruction file holds the import
  line exactly once. Skip when that exact line is already present; never match
  it as a substring of longer text. If the file does not end with a newline,
  add one before appending so the import is not glued onto the user's line.
- **Block agents (Codex, OpenCode, dsh).** The file carries the checkout's whole
  `AGENTS.md`, delimited by the marker lines:
  - file missing or empty: copy `AGENTS.md` verbatim;
  - user text, no marker: append the whole `AGENTS.md`;
  - exactly two markers: replace everything from the first marker through the
    second with the current `AGENTS.md`, keeping the text before the first and
    after the second;
  - any other marker count: report and stop. Never guess which lines are the
    managed block.

Both operations are idempotent: re-running changes no content. The block
carries its own two markers, so a second run replaces it with itself.

## Verify

```bash
# Import-based files: exactly one whole-line import each.
grep -cxF "@$HOME/.dotfiles/AGENTS.md" ~/.claude/CLAUDE.md ~/.omp/agent/AGENTS.md

# Block-based files: exactly two markers, and the enclosed text equals AGENTS.md.
grep -cxF '<!-- .dotfiles/AGENTS.md -->' ~/.codex/AGENTS.md \
  ~/.config/opencode/AGENTS.md "${DSH_HOME:-$HOME/.dsh}/AGENTS.md"
```

Expect `1` for each import file and `2` for each block file. Adjust the omp,
OpenCode, and dsh paths when the variables above are set.

## Effect of later edits

Claude Code and omp read the checkout through the import on every session, so
editing `AGENTS.md` needs no reinstall. Codex, OpenCode, and dsh hold a copy:
re-run this skill to refresh it.

## Remove

Delete the exact import line from the import agents. For the block agents,
delete the first marker line through the second marker line, inclusive, and keep
everything else. A file with any marker count other than two is left untouched.

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| The block agent reports an unexpected marker count | The file has a partial or duplicated block. Edit it to exactly two marker lines (or none), then re-run. |
| Agent ignores the shared rules | Confirm the target file received the import or block: run the checks under **Verify**. |
| omp wrote to the wrong place | `PI_CODING_AGENT_DIR` replaces the agent directory; `PI_CONFIG_DIR` renames the `.omp` root. |
| OpenCode wrote to the wrong place | `OPENCODE_CONFIG_DIR` replaces the config directory; `XDG_CONFIG_HOME` moves `.config`. |
| dsh wrote to the wrong place | `DSH_HOME` replaces the dsh home directory. |
| Codex/OpenCode/dsh rules are stale | They hold a copy; re-run this skill after editing `AGENTS.md`. |
