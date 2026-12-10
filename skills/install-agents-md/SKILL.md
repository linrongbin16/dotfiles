---
name: install-agents-md
description: >-
  Wire the dotfiles checkout's shared ./AGENTS.md into the global instruction
  file of Claude Code, Codex, omp, and OpenCode. Use when an agent's global
  rules are missing, after installing the agent CLIs, or to re-apply ./AGENTS.md
  after it changed.
metadata:
  version: "0.1"
---

# Wire the shared `AGENTS.md` into every agent

`./AGENTS.md` in this checkout is the single source of the shared agent rules.
The dotfiles installer (`./install`, `inst/install.sh`) installs the CLIs and
links the skills only: apply this skill afterwards.

`AGENTS.md` is wrapped in `<!-- .dotfiles/AGENTS.md -->` — the first marker
opens the managed block, the second closes it. Two mechanisms put it in front
of an agent:

- **Import** — a line `@/absolute/path/AGENTS.md`; the agent reads the checkout
  live, so edits apply without reinstalling.
- **Managed block** — the file itself, delimited by the markers; for agents
  without import syntax.

## Target files

| Agent       | Instruction file                                                                 | Mechanism     |
| ----------- | -------------------------------------------------------------------------------- | ------------- |
| Claude Code | `~/.claude/CLAUDE.md`                                                             | import line   |
| Codex       | `~/.codex/AGENTS.md`                                                              | managed block |
| omp         | `${PI_CODING_AGENT_DIR:-$HOME/${PI_CONFIG_DIR:-.omp}/agent}/AGENTS.md`            | import line   |
| OpenCode    | `${OPENCODE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/opencode}/AGENTS.md`    | managed block |

omp relocates its agent directory with `PI_CODING_AGENT_DIR` (replaces it) or
`PI_CONFIG_DIR` (renames the `.omp` root). OpenCode relocates with
`OPENCODE_CONFIG_DIR` or `XDG_CONFIG_HOME`. Do not hardcode `~/.omp/agent` or
`~/.config/opencode`; resolve them as the script below does.

## Apply

Run this once. `DOTFILES_HOME` defaults to `~/.dotfiles`.

```bash
#!/usr/bin/env bash
set -Eeuo pipefail

DOTFILES_HOME="${DOTFILES_HOME:-$HOME/.dotfiles}"
AGENTS_MD="$DOTFILES_HOME/AGENTS.md"
MARKER='<!-- .dotfiles/AGENTS.md -->'

# Home of each agent (`~/.codex`, `~/.claude`, `~/.omp/agent`,
# `~/.config/opencode`); the environment overrides match the CLIs' own.
agent_home() {
  case "$1" in
  claude) printf '%s' "$HOME/.claude" ;;
  codex) printf '%s' "$HOME/.codex" ;;
  omp) printf '%s' "${PI_CODING_AGENT_DIR:-$HOME/${PI_CONFIG_DIR:-.omp}/agent}" ;;
  opencode) printf '%s' "${OPENCODE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/opencode}" ;;
  *)
    printf "unknown agent '%s'\n" "$1" >&2
    return 1
    ;;
  esac
}

# Keep exactly one `@` import in an agent instruction file.
ensure_import() {
  local file="$1" import="$2"
  mkdir -p "$(dirname "$file")"
  if grep -qxF "$import" "$file" 2>/dev/null; then
    return 0
  fi
  # Close an unterminated last line, or the import is glued onto it.
  if [ -s "$file" ] && [ -n "$(tail -c 1 "$file")" ]; then
    printf '\n' >>"$file"
  fi
  printf '%s\n' "$import" >>"$file"
}

# codex and opencode have no import syntax: embed the shared block in their
# instruction file. The block is delimited by `<!-- .dotfiles/AGENTS.md -->`; a
# later run replaces only that block and leaves the user's own text alone.
embed_agents() {
  local md="$1" count tmp
  mkdir -p "$(dirname "$md")"
  if [ ! -s "$md" ]; then
    cp "$AGENTS_MD" "$md"
  else
    count="$(grep -cxF "$MARKER" "$md" || true)"
    if [ "$count" -eq 0 ]; then
      # Existing user content with no managed block: keep it and append the block.
      if [ -n "$(tail -c 1 "$md")" ]; then
        printf '\n' >>"$md"
      fi
      cat "$AGENTS_MD" >>"$md"
    elif [ "$count" -eq 2 ]; then
      # Replace the first marker through the second marker with this checkout's
      # current copy, preserving everything before and after it.
      tmp="$(mktemp)"
      awk -v block="$AGENTS_MD" -v marker="$MARKER" '
        $0 == marker {
          if (!seen) {
            while ((getline line < block) > 0) print line
            close(block)
            seen = 1
          } else if (!done) {
            done = 1
          }
          next
        }
        !seen || done { print }
      ' "$md" >"$tmp"
      cat "$tmp" >"$md"
      rm -f "$tmp"
    else
      printf "'%s' has %s '$MARKER' markers, skip...\n" "$md" "$count" >&2
    fi
  fi
}

[ -s "$AGENTS_MD" ] || { printf "missing '%s'\n" "$AGENTS_MD" >&2; exit 1; }

# claude and omp expand `@` imports to another file.
ensure_import "$(agent_home claude)/CLAUDE.md" "@$AGENTS_MD"
ensure_import "$(agent_home omp)/AGENTS.md" "@$AGENTS_MD"

# codex and opencode have no import syntax: embed the shared block.
embed_agents "$(agent_home codex)/AGENTS.md"
embed_agents "$(agent_home opencode)/AGENTS.md"
```

## What the code guarantees

- Import: whole-line match (`grep -qxF`), so the line is never added twice and
  never matched as a substring of a longer line.
- A file whose last line lacks a newline gets one before the import is
  appended; the import is never glued onto the user's text.
- Block, file absent or empty: exact copy of `AGENTS.md`.
- Block, no marker: user text kept, the whole `AGENTS.md` appended.
- Block, exactly two markers: only the delimiter-to-delimiter region is
  replaced; everything before the first and after the second marker is kept.
- Any other marker count (1, 3, …): report and skip. The script never guesses
  which lines are the managed block.
- Re-running is a no-op on content: the managed block carries its own two
  markers, so a second run replaces the block with itself.

## Verify

```bash
# Import-based files: exactly one whole-line import each.
grep -cxF "@$HOME/.dotfiles/AGENTS.md" ~/.claude/CLAUDE.md ~/.omp/agent/AGENTS.md

# Block-based files: exactly two markers each.
grep -cxF '<!-- .dotfiles/AGENTS.md -->' ~/.codex/AGENTS.md ~/.config/opencode/AGENTS.md

# The installed block equals the checkout's AGENTS.md.
diff <(
  awk -v m='<!-- .dotfiles/AGENTS.md -->' \
    '$0 == m { n++; print; if (n == 2) exit; next } n == 1 { print }' "$HOME/.codex/AGENTS.md"
) "$HOME/.dotfiles/AGENTS.md"
```

Expect `1` per file, `2` per file, and an empty diff. Adjust `~/.omp/agent` and
`~/.config/opencode` when the relocation variables from the table are set.

## Effect of later edits

Claude Code and omp read the checkout through the import on every session, so
editing `AGENTS.md` needs no reinstall. Codex and OpenCode hold a copy: re-run
this skill to refresh it.

## Remove

```bash
# Import lines: drop the exact whole line, keep everything else.
for f in "$HOME/.claude/CLAUDE.md" "$HOME/.omp/agent/AGENTS.md"; do
  grep -vxF "@$HOME/.dotfiles/AGENTS.md" "$f" >"$f.tmp" && mv "$f.tmp" "$f"
done

# Managed block (first marker through second), only when exactly two exist.
for f in "$HOME/.codex/AGENTS.md" "$HOME/.config/opencode/AGENTS.md"; do
  n="$(grep -cxF '<!-- .dotfiles/AGENTS.md -->' "$f" || true)"
  if [ "$n" -eq 2 ]; then
    awk -v m='<!-- .dotfiles/AGENTS.md -->' '
      $0 == m { c++; if (c == 2) { drop = 0; next } drop = 1; next }
      !drop { print }
    ' "$f" >"$f.tmp" && mv "$f.tmp" "$f"
  fi
done
```

Adjust the omp and OpenCode paths when the relocation variables from the table
are set. A file holding any other marker count is left untouched by removal.

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| `has N '<!-- .dotfiles/AGENTS.md -->' markers, skip...` | The file has a partial or duplicated block. Edit it to exactly two marker lines (or none), then re-run. |
| Agent ignores the shared rules | Confirm the target file received the import or block: run the checks under **Verify**. |
| omp wrote to the wrong place | `PI_CODING_AGENT_DIR` replaces the agent directory; `PI_CONFIG_DIR` renames the `.omp` root. |
| OpenCode wrote to the wrong place | `OPENCODE_CONFIG_DIR` replaces the config directory; `XDG_CONFIG_HOME` moves `.config`. |
| Import sits on the end of a text line | Already handled on the next run: the script closes the last line first. |
| Codex/OpenCode rules are stale | They hold a copy; re-run this skill after editing `AGENTS.md`. |

## Windows

`inst/install.ps1` wires the same files natively in PowerShell with the same
marker and rules. This skill documents the POSIX implementation; change both
when the marker or the layout changes.
