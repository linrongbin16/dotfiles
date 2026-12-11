---
name: install-agentmemory
description: >-
  Install agentmemory and wire it into Claude Code, Codex, omp, and OpenCode
  with a local file store and an OpenAI-compatible LLM provider. Use when
  setting up shared persistent memory, including the Linux systemd user service.
metadata:
  version: "0.1"
---

# Install agentmemory

Verified on Linux/WSL2 with agentmemory 0.9.35. macOS uses the same POSIX CLI
but was not tested. Native Windows was not tested; use WSL2, which is the
verified Windows path. No launchd or Task Scheduler unit is included because
those were not verified.

## Architecture and limits

One local daemon at `127.0.0.1:3111` (`:3111` for agent, `:3113` for viewer,
`:49134` for internal worker) serves every agent. All agents must use the
same daemon, data directory, and secret.

State backends are `file` (default) and `redis`. The file store lives at
`<data-dir>/state_store.db`, a directory of scope `.bin` files.

Use an explicit data directory so the daemon, CLI, and service agree. Keep it
on every start:

```bash
CI=1 agentmemory --data-dir "$HOME/.agentmemory/data"
```

## Prerequisites

- Node.js 20+, npm/npx, and `curl`, `sh`, `tar` on POSIX.
- Ports `3111`, `3113`, `49134` free.
- Target agents installed: `claude`, `codex`, `omp`, `opencode`.

## Install

```bash
npm install -g @agentmemory/agentmemory@latest --prefix="$HOME/.local"
agentmemory init
```

`--prefix="$HOME/.local"` makes the install location deterministic instead of
relying on the current npm global prefix. Ensure `$HOME/.local/bin` is on
`PATH`; the systemd helper expects the binary there.

`init` writes `~/.agentmemory/.env` only when absent. The global install is
required for the systemd helper.

## LLM provider

Edit `~/.agentmemory/.env`:

```env
AGENTMEMORY_STATE_BACKEND=file
AGENTMEMORY_LLM_PROVIDER=openai
OPENAI_API_KEY=<key>
OPENAI_BASE_URL=http://127.0.0.1:<port>/v1
OPENAI_MODEL=<model>
MAX_TOKENS=8192
AGENTMEMORY_LLM_TIMEOUT_MS=120000
```

- Any non-empty key works for a local endpoint that ignores auth.
- A provider enables LLM-backed summaries.
- Leave `EMBEDDING_PROVIDER` unset for BM25-only recall. Do not point
  `EMBEDDING_PROVIDER=openai` at an endpoint that lacks `/v1/embeddings`.
- BM25 handles Chinese through the optional `@node-rs/jieba` dependency.
- For a local gateway such as magpie, set `AGENTMEMORY_LLM_PROVIDER=openai`
  and point the three `OPENAI_*` values at it: `OPENAI_BASE_URL`,
  `OPENAI_API_KEY`, `OPENAI_MODEL`. The gateway must expose
  `/v1/chat/completions`; embeddings can stay off.

Verify the provider before wiring agents:

```bash
curl -fsS http://127.0.0.1:3111/agentmemory/livez
agentmemory status
```

Expect `Provider: llm`; `Embeddings: bm25-only` is normal.

## Wire agents

Do not mix a plugin with `agentmemory connect` for the same agent; both add MCP
and duplicate tools/capture.

| Agent       | Command                                                                                                   | Notes                                                                                                |
| ----------- | --------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------- |
| Claude Code | `claude plugin marketplace add rohitg00/agentmemory` then `claude plugin install agentmemory@agentmemory` | Leave plugin URL/secret empty for local. Trust the workspace/plugin; verify `/mcp`.                  |
| Codex       | `codex plugin marketplace add rohitg00/agentmemory` then `codex plugin add agentmemory@agentmemory`       | Trust the 6 hooks in `/hooks`; verify `codex mcp list`.                                              |
| omp         | `agentmemory connect omp --with-mcp`                                                                      | Installs under the active OMP agent dir and edits `config.yml`. Restart, then `/agentmemory-status`. |
| OpenCode    | `opencode mcp add agentmemory --global --env AGENTMEMORY_FORCE_PROXY=1 -- npx -y @agentmemory/mcp`        | V2 writes `mcp.servers`. Run `opencode reload`; verify `opencode mcp list` shows connected.          |

OpenCode capture plugin: from a checkout of `rohitg00/agentmemory`, copy
`plugin/opencode/agentmemory-capture.ts` and `plugin/opencode/commands/*.md`
into the OpenCode config's `plugins/` and `commands/` directories. Resolve that
directory with `${OPENCODE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/opencode}`.
Do not also list the file under the `plugins` config key.

Install the 17 agentmemory skills for OpenCode, then copy them into OpenCode's
native skills directory so OpenCode does not depend on the shared
`~/.agents/skills` compatibility source:

```bash
npx -y skills@latest add rohitg00/agentmemory -g -a opencode -y --copy

OPENCODE_DIR="${OPENCODE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/opencode}"
mkdir -p "$OPENCODE_DIR/skills"
cp -R ~/.agents/skills/agentmemory-* ~/.agents/skills/commit-* \
  ~/.agents/skills/{forget,handoff,lesson,memory-discipline,recall,recap,remember,session-history,write-agentmemory-skill} \
  "$OPENCODE_DIR/skills/"
```

`skills remove` also deleted the native copies in testing; remove the
shared directories manually if you want to avoid a second set for Codex.

Do not use `agentmemory connect opencode`: it writes the older
`mcp.agentmemory` shape. OpenCode 2.x uses `mcp.servers`.

## Verify sharing

Run one real session in each agent. Then:

```bash
agentmemory status                     # sessions/observations increased
opencode mcp list                      # ✓ agentmemory connected
```

A memory saved by one agent must be searchable from another. Test one Chinese
query and one English query. If Chinese recall is poor, check the daemon stderr
for the missing-jieba hint; do not add a local embedding service just for this.

## Linux systemd user service

Linux only. This unit uses `Type=forking` because the CLI daemonizes and exits;
the helper waits for health, then writes the compose PID for systemd.

`~/.config/systemd/user/agentmemory.service`:

```ini
[Unit]
Description=agentmemory persistent memory daemon
Documentation=https://github.com/rohitg00/agentmemory
After=network.target

[Service]
Type=forking
PIDFile=%t/agentmemory.pid
Environment=HOME=%h
Environment=PATH=%h/.local/bin:/usr/local/bin:/usr/bin:/bin
Environment=CI=1
Environment=AGENTMEMORY_DATA_DIR=%h/.agentmemory/data
WorkingDirectory=%h
ExecStart=%h/.local/bin/agentmemory-systemd-start
ExecStop=%h/.local/bin/agentmemory stop --data-dir %h/.agentmemory/data
TimeoutStartSec=300
TimeoutStopSec=180
Restart=on-failure
RestartSec=5
StartLimitIntervalSec=0
SyslogIdentifier=agentmemory

[Install]
WantedBy=default.target
```

`~/.local/bin/agentmemory-systemd-start` (executable):

```sh
#!/bin/sh
set -eu

DATA_DIR="${AGENTMEMORY_DATA_DIR:-$HOME/.agentmemory/data}"
STATE_FILE="$HOME/.agentmemory/engine-state.json"
PID_FILE="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/agentmemory.pid"
BIN="$HOME/.local/bin/agentmemory"
URL="http://127.0.0.1:3111/agentmemory/livez"

healthy() { curl -fsS --max-time 2 "$URL" >/dev/null 2>&1; }

if ! healthy; then
  CI=1 "$BIN" --data-dir "$DATA_DIR"
  i=0
  while [ "$i" -lt 120 ]; do healthy && break; sleep 1; i=$((i + 1)); done
fi
healthy || { echo "agentmemory did not become healthy" >&2; exit 1; }

pid=$(jq -r '.composePid // empty' "$STATE_FILE" 2>/dev/null || true)
if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
  echo "no live compose pid in $STATE_FILE" >&2
  exit 1
fi
umask 077
printf '%s\n' "$pid" > "$PID_FILE"
```

Enable it:

```bash
systemctl --user daemon-reload
systemctl --user enable --now agentmemory.service
loginctl enable-linger "$USER"       # only if Linger=no; needed for boot start
```

Manage with `systemctl --user {status,start,stop,restart} agentmemory.service`
and `journalctl --user -u agentmemory.service -f`. Do **not** use
`agentmemory stop` while the service is active; it desynchronizes systemd.

WSL caveat: this starts when the WSL distro starts. Windows booting does not
launch WSL by itself; a Windows-side Task Scheduler task would be required, and
that was not tested.

## Troubleshooting

| Symptom                                              | Action                                                                                                                                                                                                                                                                                                                                                                           |
| ---------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `REGISTRY_UNREACHABLE` / `api.workers.iii.dev` fails | Download the pinned `state` and `http` workers, verify their SHA-256 from `https://api.workers.iii.dev/w/<name>/versions`, put both in one directory, and set `AGENTMEMORY_WORKER_BIN_DIR` in `.env`. At 0.9.35 the pins were `state@0.22.22` and `http@0.22.8`; read the current pins from `worker-compose.yaml`. Use the matching target archive; tested on Linux x86_64 only. |
| MCP tools missing or reduced                         | The shim may have fallen back to a local store. Ensure the daemon is healthy and the MCP entry uses `AGENTMEMORY_FORCE_PROXY=1` where supported.                                                                                                                                                                                                                                 |
| OpenCode lists no MCP server                         | Keep the V2 `mcp.servers` shape; run `opencode reload`, then `opencode mcp list`.                                                                                                                                                                                                                                                                                                |
| Claude says folder not trusted                       | Trust the workspace/plugin in Claude Code, then recheck `/mcp`.                                                                                                                                                                                                                                                                                                                  |
| Codex captures nothing                               | Trust the agentmemory hooks in `/hooks`.                                                                                                                                                                                                                                                                                                                                         |
| Duplicate tools/capture                              | Remove either the plugin or the `connect`-written MCP entry, not both.                                                                                                                                                                                                                                                                                                           |

## Backup

Stop the service first, then copy the data directory and
`~/.agentmemory/secret`. The file store flushes periodically, so a backup taken
while running can omit recent writes.
