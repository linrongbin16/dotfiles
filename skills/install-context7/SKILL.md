---
name: install-context7
description: >-
  Install, configure, update, or remove a user-wide Context7 (ctx7) setup for
  Claude Code, Codex, omp, OpenCode, and dsh. Uses the `find-docs` skill and the
  ctx7 CLI for current library docs, without an MCP server.
metadata:
  version: "0.2"
---

# Install Context7 (ctx7) in CLI + skills mode

[Context7](https://github.com/upstash/context7) feeds current, version-specific
library documentation to coding agents. It has two modes:

- **MCP** — registers a Context7 MCP server; tools `resolve-library-id` and `query-docs`.
- **CLI + skills** — installs the `find-docs` skill and a rule that tells the
  agent to run `npx ctx7@latest library` / `npx ctx7@latest docs`.

Use **CLI + skills**. Do not add `https://mcp.context7.com/mcp` to any client
config, and do not create `.mcp.json` / `mcp_servers` entries.

## Prerequisites

- Node.js >= 22.13 (`node -v`).
- Network access to npm, GitHub, and `context7.com`.
- Target agent installed: `claude`, `codex`, `omp`, `opencode`, or `dsh`.

## Verify the CLI

```bash
npx ctx7@latest --help
npx ctx7@latest library react "How to clean up useEffect"
```

Optional global install removes the `npx` prefix:

```bash
npm install -g ctx7@latest
```

## Install for Claude Code, Codex, and OpenCode

One command configures all three (drop agent flags to configure fewer):

```bash
npx ctx7@latest setup --cli --claude --codex --opencode --yes
```

- `--cli` is mandatory. Never run bare `npx ctx7 setup`: it prompts for MCP vs
  CLI, and a wrong choice registers the MCP server.
- Add `--api-key "$CONTEXT7_API_KEY"` for non-interactive auth. Without it,
  setup uses the OAuth device flow and prints a verification link and code.
  Setup authenticates even in CLI mode; `library` / `docs` queries themselves
  work unauthenticated at lower rate limits.

User-wide setup writes:

| Agent       | Skill                                 | Rule                                                     |
| ----------- | ------------------------------------- | -------------------------------------------------------- |
| Claude Code | `~/.claude/skills/find-docs/SKILL.md` | `~/.claude/rules/context7.md`                             |
| Codex       | `~/.agents/skills/find-docs/SKILL.md` | `~/.codex/AGENTS.md` (append inside `<!-- context7 -->`) |
| OpenCode    | `~/.agents/skills/find-docs/SKILL.md` | `~/.config/opencode/AGENTS.md`                            |
| omp         | `~/.agents/skills/find-docs/SKILL.md` | `~/.omp/agent/AGENTS.md`                                  |
| dsh         | `~/.agents/skills/find-docs/SKILL.md` | `~/.dsh/AGENTS.md` (append inside `<!-- context7 -->`)   |

`CLAUDE_CONFIG_DIR` relocates `~/.claude` when set; `OPENCODE_CONFIG_DIR` does the
same for `~/.config/opencode`; `DSH_HOME` relocates `~/.dsh`. Codex and OpenCode
both write the shared `~/.agents/skills/find-docs`, and omp and dsh discover that
same directory through their local providers (`DSH_AGENTS_HOME` moves it for
dsh), so one copy serves all four; ctx7 writes the Codex and OpenCode rules
directly, with no native skill copy to refresh.

Codex's skill copy carries one extra paragraph about its sandbox: if a `ctx7`
command fails with `ENOTFOUND` or `fetch failed`, rerun it outside the Codex
sandbox instead of retrying inside it.

## Configure omp

ctx7 has no `--omp` target (`npx ctx7 setup --omp` is invalid), and omp does not
read `~/.claude` or `~/.codex` home files.

omp discovers `~/.agents/skills` through its `agents` provider, so the Codex
install above also makes `find-docs` available to omp. No copy is needed in
`~/.omp/agent/skills`; keep that directory free of a duplicate `find-docs`.

Only the rule must be added to omp's user context file:

```bash
mkdir -p ~/.omp/agent
grep -q '<!-- context7 -->' ~/.omp/agent/AGENTS.md 2>/dev/null || cat >> ~/.omp/agent/AGENTS.md <<'EOF'

<!-- context7 -->
Use the `ctx7` CLI to fetch current documentation whenever the user asks about a library, framework, SDK, API, CLI tool, or cloud service. Resolve with `npx ctx7@latest library <name> "<query>"`, then fetch with `npx ctx7@latest docs <libraryId> "<query>"`. Prefer it over training data and web search for library docs. Do not use it for general programming concepts or refactoring, debugging, or reviewing code that does not depend on a library API.
<!-- context7 -->
EOF
```

Verify omp sees the skill:

```bash
omp skill list --json | jq -r '.skills[] | select(.name == "find-docs") | "\(.source)\t\(.filePath)"'
```

Expect `agents:user` and `~/.agents/skills/find-docs/SKILL.md`.

If Codex is not configured, install `find-docs` into the shared directory:

```bash
mkdir -p ~/.agents/skills/find-docs
curl -fsSL https://raw.githubusercontent.com/upstash/context7/master/skills/find-docs/SKILL.md \
  -o ~/.agents/skills/find-docs/SKILL.md
```

`~/.omp/agent` is the active agent directory. Profiles and
`PI_CODING_AGENT_DIR` relocate it.

## Configure dsh

ctx7 has no `--dsh` target, and dsh does not read `~/.claude` or `~/.codex` home files.

dsh discovers `~/.agents/skills` through its local skill provider, so the Codex
install above also makes `find-docs` available to dsh. No copy is needed in
`~/.dsh/skills`; keep that directory free of a duplicate `find-docs`.

Only the rule must be added to dsh's user instruction file
(`${DSH_HOME:-$HOME/.dsh}/AGENTS.md`):

```bash
mkdir -p "${DSH_HOME:-$HOME/.dsh}"
grep -q '<!-- context7 -->' "${DSH_HOME:-$HOME/.dsh}/AGENTS.md" 2>/dev/null || cat >> "${DSH_HOME:-$HOME/.dsh}/AGENTS.md" <<'EOF'

<!-- context7 -->
Use the `ctx7` CLI to fetch current documentation whenever the user asks about a library, framework, SDK, API, CLI tool, or cloud service. Resolve with `npx ctx7@latest library <name> "<query>"`, then fetch with `npx ctx7@latest docs <libraryId> "<query>"`. Prefer it over training data and web search for library docs. Do not use it for general programming concepts or refactoring, debugging, or reviewing code that does not depend on a library API.
<!-- context7 -->
EOF
```

`DSH_HOME` relocates dsh's home directory (default `~/.dsh`).

## Authenticate and raise limits

```bash
npx ctx7@latest login          # OAuth, opens browser
npx ctx7@latest login --no-browser
npx ctx7@latest whoami
npx ctx7@latest logout
```

Or export `CONTEXT7_API_KEY` (create one at
https://context7.com/dashboard?tab=settings). Credentials live in
`${XDG_CONFIG_HOME:-~/.config}/context7/credentials.json`.

## Verify the installation

End-to-end CLI check:

```bash
npx ctx7@latest library "Next.js" "How to set up a proxy in the app router"
npx ctx7@latest docs /vercel/next.js "How to set up a proxy in the app router" --tag 16.2.9
```

Check the files:

```bash
ls ~/.claude/skills/find-docs/SKILL.md ~/.claude/rules/context7.md \
   ~/.agents/skills/find-docs/SKILL.md ~/.codex/AGENTS.md \
   ~/.config/opencode/AGENTS.md \
   ~/.omp/agent/AGENTS.md "${DSH_HOME:-$HOME/.dsh}/AGENTS.md"
```

Check that no MCP configuration was added:

```bash
rg -n 'context7' ~/.claude.json ~/.mcp.json ~/.codex/config.toml \
   ~/.config/opencode/opencode.json 2>/dev/null
```

No output means no MCP entry.

Then start a fresh agent session and ask a library question; the skill should
trigger without saying "use context7".

## Update

Rerun the setup command with the same flags. It overwrites
`find-docs/SKILL.md`, the Claude rule file, and the OpenCode rule file, so local
edits to those files are lost. Documentation commands use `npx ctx7@latest`, so
they follow the latest CLI without rerunning setup. Setup rewrites the shared
`~/.agents/skills/find-docs`, which Codex, OpenCode, omp, and dsh all read.

## Remove

For Claude Code, Codex, and OpenCode, run the command for each agent you want
to remove:

```bash
npx ctx7@latest remove --cli --claude --yes
npx ctx7@latest remove --cli --codex --yes
npx ctx7@latest remove --cli --opencode --yes
```

For omp and dsh, delete the block delimited by `<!-- context7 -->` markers in
`~/.omp/agent/AGENTS.md` and `${DSH_HOME:-$HOME/.dsh}/AGENTS.md`. The shared
`find-docs` under `~/.agents/skills` is removed with Codex or OpenCode; do not
keep a separate copy in `~/.omp/agent/skills` or `~/.dsh/skills`.

Remove a global CLI install separately with `npm uninstall -g ctx7`.

## Troubleshooting

| Symptom                                        | Fix                                                                                             |
| ---------------------------------------------- | ----------------------------------------------------------------------------------------------- |
| `ctx7 docs react "hooks"` fails                | Resolve first: IDs start with `/`; pass the exact ID from `ctx7 library`.                       |
| `quota exceeded` / HTTP 429                    | `npx ctx7@latest login` or set `CONTEXT7_API_KEY`.                                              |
| `unknown option '--omp'` / `'--dsh'`           | omp and dsh have no setup targets; follow "Configure omp" / "Configure dsh".                    |
| Codex: `ENOTFOUND`, host resolution, `fetch failed` | Rerun the command outside the Codex sandbox or allow network access.                       |
| `npx` fails or Node too old                    | Upgrade to Node.js >= 22.13.                                                                    |
| omp lists two `find-docs` skills               | Remove `~/.omp/agent/skills/find-docs`; omp reads the shared `~/.agents/skills/find-docs`.       |
| dsh lists two `find-docs` skills               | Remove `~/.dsh/skills/find-docs`; dsh reads the shared `~/.agents/skills/find-docs`.             |
| Skill does not trigger                         | Confirm the rule section exists and start a new session.                                        |
| Setup offline                                  | The CLI falls back to its bundled `find-docs` copy; rerun later to fetch the upstream version.   |
