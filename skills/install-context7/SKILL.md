---
name: install-context7
description: >-
  Installs Context7 (ctx7) for Claude Code, Codex, and omp in CLI + skills
  mode: the `find-docs` skill plus a rule that makes agents call
  `npx ctx7 library` and `npx ctx7 docs`, with no MCP server. Use when asked
  to install or configure Context7 / ctx7, wire up current library docs for a
  coding agent, or remove an existing ctx7 setup.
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
- Target agent installed: `claude`, `codex`, or `omp`.

## Verify the CLI

```bash
npx ctx7@latest --help
npx ctx7@latest library react "How to clean up useEffect"
```

Optional global install removes the `npx` prefix:

```bash
npm install -g ctx7@latest
```

## Install for Claude Code and Codex

One command configures both (drop either agent flag to configure only one):

```bash
npx ctx7@latest setup --cli --claude --codex --yes
```

- `--cli` is mandatory. Never run bare `npx ctx7 setup`: it prompts for MCP vs
  CLI, and a wrong choice registers the MCP server.
- Add `--api-key "$CONTEXT7_API_KEY"` for non-interactive auth. Without it,
  setup uses the OAuth device flow and prints a verification link and code.
  Setup authenticates even in CLI mode; `library` / `docs` queries themselves
  work unauthenticated at lower rate limits.
- Add `--project` to write into the current repository instead of the home directory.

Global scope writes:

| Agent       | Skill                                 | Rule                                                     |
| ----------- | ------------------------------------- | -------------------------------------------------------- |
| Claude Code | `~/.claude/skills/find-docs/SKILL.md` | `~/.claude/rules/context7.md`                             |
| Codex       | `~/.agents/skills/find-docs/SKILL.md` | `~/.codex/AGENTS.md` (append inside `<!-- context7 -->`) |
| omp         | `~/.omp/agent/skills/find-docs/SKILL.md` (copied from Codex) | `~/.omp/agent/AGENTS.md` |

`CLAUDE_CONFIG_DIR` relocates `~/.claude` when set.

With `--project`: the same files go to `.claude/skills/`,
`.claude/rules/context7.md`, `.agents/skills/`, and the repository-root
`AGENTS.md`.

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

The native copy outranks the shared one and survives Codex removal. Identical
copies collapse to the native skill; if the shared copy changes later, refresh
this copy to avoid a namespaced duplicate. If you choose to rely on the shared
copy instead, never run the full Codex removal; use "Remove only the Codex
rule" below.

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

Expect `native:user` and `~/.omp/agent/skills/find-docs/SKILL.md`; for a
project-scoped install, expect `native:project` and `.omp/skills/...`.

If Codex is not configured, install `find-docs` straight into omp's native
directory:

```bash
mkdir -p ~/.omp/agent/skills/find-docs
curl -fsSL https://raw.githubusercontent.com/upstash/context7/master/skills/find-docs/SKILL.md \
  -o ~/.omp/agent/skills/find-docs/SKILL.md
```

`~/.omp/agent` is the active agent directory. Profiles and
`PI_CODING_AGENT_DIR` relocate it.

For a project-scoped omp setup, copy the project-shared skill into omp's
project-native directory:

```bash
mkdir -p .omp/skills
rm -rf .omp/skills/find-docs
cp -R .agents/skills/find-docs .omp/skills/find-docs
```

The repository-root `AGENTS.md` carries the rule, unless the repository has
`.omp/AGENTS.md`, which shadows it at the same depth; put the rule there
instead.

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
   ~/.omp/agent/skills/find-docs/SKILL.md ~/.omp/agent/AGENTS.md
```

Check that no MCP configuration was added:

```bash
rg -n 'context7' ~/.claude.json ~/.mcp.json ~/.codex/config.toml 2>/dev/null
```

No output means no MCP entry.

Then start a fresh agent session and ask a library question; the skill should
trigger without saying "use context7".

## Update

Rerun the setup command with the same flags. It overwrites
`find-docs/SKILL.md` and the Claude rule file, so local edits to those files are
lost. Documentation commands use `npx ctx7@latest`, so they follow the latest
CLI without rerunning setup. After a Codex update, rerun the copy command from
"Configure omp": setup rewrites the shared `~/.agents/skills/find-docs` but not
omp's native copy.

## Remove

### Remove only the Codex rule, keep the shared skill

`npx ctx7 remove --cli --codex` deletes both Codex's rule and the shared
`~/.agents/skills/find-docs`. Upstream checks Context7's supported targets
before keeping a shared skill; a manually added omp rule is invisible to it.
When another manual setup, or omp without its native copy, still uses the
shared copy, strip only Codex's rule section:

```bash
awk '
  /<!-- context7 -->/ { skip = !skip; next }
  !skip { print }
' ~/.codex/AGENTS.md > ~/.codex/AGENTS.md.tmp &&
  mv ~/.codex/AGENTS.md.tmp ~/.codex/AGENTS.md
```

This leaves `~/.agents/skills/find-docs` in place. Do not run
`ctx7 remove --cli --codex` in this case.

### Remove the setup

```bash
npx ctx7@latest remove --cli --claude --yes
npx ctx7@latest remove --cli --codex --yes
```

`--cli` removes only the CLI + skills setup. Codex removal deletes just the
`<!-- context7 -->` section of `~/.codex/AGENTS.md` and deletes the file only
when nothing else remains; it also deletes `~/.agents/skills/find-docs` unless
another supported Context7 target still uses it. omp is not a supported target,
so its native copy is the safeguard: `npx ctx7 remove --codex --cli` leaves
`~/.omp/agent/skills/find-docs` and omp's rule alone.

For omp, delete the `<!-- context7 -->` section from `~/.omp/agent/AGENTS.md`,
then remove its native copy:

```bash
rm -rf ~/.omp/agent/skills/find-docs
rm -rf .omp/skills/find-docs   # project-scoped install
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
