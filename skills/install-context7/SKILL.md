---
name: install-context7
description: >-
  Install, configure, update, or remove a user-wide Context7 (ctx7) setup for
  Claude Code, Codex, omp, and OpenCode. Uses the `find-docs` skill and the ctx7
  CLI for current library docs, without an MCP server.
metadata:
  version: "0.1"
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
- Target agent installed: `claude`, `codex`, `omp`, or `opencode`.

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
| omp         | `~/.omp/agent/skills/find-docs/SKILL.md` (copied from Codex) | `~/.omp/agent/AGENTS.md` |

`CLAUDE_CONFIG_DIR` relocates `~/.claude` when set; `OPENCODE_CONFIG_DIR` does the
same for `~/.config/opencode`. OpenCode discovers the global `~/.agents/skills`
compatibility source, so the shared Codex copy also serves it; ctx7 writes the
OpenCode rule directly, with no native skill copy to refresh.

Codex's skill copy carries one extra paragraph about its sandbox: if a `ctx7`
command fails with `ENOTFOUND` or `fetch failed`, rerun it outside the Codex
sandbox instead of retrying inside it.

## Configure omp

ctx7 has no `--omp` target (`npx ctx7 setup --omp` is invalid), and omp does not
read `~/.claude` or `~/.codex` home files.

omp discovers `~/.agents/skills` through its `agents` provider, so the Codex
install above also makes `find-docs` available to omp. That shared copy is not
omp-owned: `npx ctx7 remove --codex --cli` deletes it. Keep an omp-owned copy
in omp's native skills directory:

```bash
mkdir -p ~/.omp/agent/skills
rm -rf ~/.omp/agent/skills/find-docs
cp -R ~/.agents/skills/find-docs ~/.omp/agent/skills/find-docs
```

The native copy takes precedence and survives Codex removal. If the shared
copy changes, refresh the native copy to avoid a duplicate.

The rule must also be added to omp's user context file:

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

Expect `native:user` and `~/.omp/agent/skills/find-docs/SKILL.md`.

If Codex is not configured, install `find-docs` straight into omp's native
directory:

```bash
mkdir -p ~/.omp/agent/skills/find-docs
curl -fsSL https://raw.githubusercontent.com/upstash/context7/master/skills/find-docs/SKILL.md \
  -o ~/.omp/agent/skills/find-docs/SKILL.md
```

`~/.omp/agent` is the active agent directory. Profiles and
`PI_CODING_AGENT_DIR` relocate it.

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
   ~/.omp/agent/skills/find-docs/SKILL.md ~/.omp/agent/AGENTS.md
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
they follow the latest CLI without rerunning setup. After a Codex update, rerun
the copy command from "Configure omp": setup rewrites the shared
`~/.agents/skills/find-docs` but not omp's native copy.

## Remove

For Claude Code, Codex, and OpenCode, run the command for each agent you want
to remove:

```bash
npx ctx7@latest remove --cli --claude --yes
npx ctx7@latest remove --cli --codex --yes
npx ctx7@latest remove --cli --opencode --yes
```

For omp, delete the block delimited by `<!-- context7 -->` markers in
`~/.omp/agent/AGENTS.md`, then remove its native skill:

```bash
rm -rf ~/.omp/agent/skills/find-docs
```

Remove a global CLI install separately with `npm uninstall -g ctx7`.

## Troubleshooting

| Symptom                                        | Fix                                                                                             |
| ---------------------------------------------- | ----------------------------------------------------------------------------------------------- |
| `ctx7 docs react "hooks"` fails                | Resolve first: IDs start with `/`; pass the exact ID from `ctx7 library`.                       |
| `quota exceeded` / HTTP 429                    | `npx ctx7@latest login` or set `CONTEXT7_API_KEY`.                                              |
| `unknown option '--omp'`                       | omp has no setup target; follow "Configure omp".                                                |
| Codex: `ENOTFOUND`, host resolution, `fetch failed` | Rerun the command outside the Codex sandbox or allow network access.                       |
| `npx` fails or Node too old                    | Upgrade to Node.js >= 22.13.                                                                    |
| omp lists two `find-docs` skills               | Copies differ; refresh `~/.omp/agent/skills/find-docs` from `~/.agents/skills/find-docs`.        |
| Skill does not trigger                         | Confirm the rule section exists and start a new session.                                        |
| Setup offline                                  | The CLI falls back to its bundled `find-docs` copy; rerun later to fetch the upstream version.   |
