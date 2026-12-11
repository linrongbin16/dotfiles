---
name: install-agentmemory
description: >-
  Install agentmemory and wire it into Claude Code, Codex, omp, and OpenCode
  with a local file store and an OpenAI-compatible LLM provider. Use when
  setting up shared persistent memory, including the Linux systemd user service.
metadata:
  version: "0.2"
---

# Install agentmemory

Verified on Linux/WSL2 and Windows 11 with agentmemory 0.9.35. macOS uses the
same POSIX CLI but was not tested.

## Architecture and limits

One local daemon at `127.0.0.1:3111` (`:3111` for REST, `:3113` for viewer,
`:49134` for engine) serves every agent. All agents must use the
same daemon, data directory, and secret.

A native Windows host uses one port above that — `3112` REST, `3114` viewer,
`49135` engine — so it can coexist with a WSL2 daemon still on
`3111`/`3113`/`49134`. `III_REST_PORT=3112` derives the other two; set all
three explicitly when both instances must keep running. Every client on the
Windows side needs `AGENTMEMORY_URL=http://127.0.0.1:3112` (user environment
variable) because the CLI, plugins, and hooks all default to 3111.

State backends are `file` (default) and `redis`. The file store lives at
`<data-dir>/state_store.db`, a directory of scope `.bin` files.

Use an explicit data directory so the daemon, CLI, and service agree. Keep it
on every start:

```bash
CI=1 agentmemory --data-dir "$HOME/.agentmemory/data"
```

## Prerequisites

- Node.js 20+, npm/npx, and `curl`, `sh`, `tar` on POSIX.
- Ports `3111`, `3113`, `49134` free. A native Windows host uses
  `3112`, `3114`, `49135` instead, so a WSL2 daemon can keep the defaults.
- Target agents installed: `claude`, `codex`, `omp`, `opencode`.

## Install

```bash
npm install -g @agentmemory/agentmemory@latest --prefix="$HOME/.local"
npm install -g @huggingface/transformers --prefix="$HOME/.local"
agentmemory init
```

`--prefix="$HOME/.local"` makes the install location deterministic instead of
relying on the current npm global prefix. On macOS/Linux npm links the binary
to `$HOME/.local/bin/agentmemory`; ensure that directory is on `PATH` (the
systemd unit expects it there).

`init` writes `~/.agentmemory/.env` only when absent. The global install is
required for the systemd unit.

`@huggingface/transformers` is an optional dependency of the daemon that npm can
leave uninstalled (an empty `node_modules/@huggingface/` under the agentmemory
package). Installing it into the same prefix is what makes
`EMBEDDING_PROVIDER=local` work. npm's allow-scripts warning about skipped
`onnxruntime-node` and `protobufjs` install scripts is harmless: the pipeline
still runs (verified, 384 dimensions, unit norm).

On Windows, npm writes the shim into the prefix root, not a `bin` below it, so
the prefix must be the bin directory itself: `--prefix "$env:USERPROFILE\.local\bin"`
produces `%USERPROFILE%\.local\bin\agentmemory.cmd`. The first start downloads
the pinned iii engine ZIP into `~/.agentmemory/bin`.

```powershell
npm install -g --prefix "$env:USERPROFILE\.local\bin" @agentmemory/agentmemory@latest
npm install -g --prefix "$env:USERPROFILE\.local\bin" @huggingface/transformers
agentmemory init
```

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
EMBEDDING_PROVIDER=local
AGENTMEMORY_AUTO_COMPRESS=true
GRAPH_EXTRACTION_ENABLED=true
```

- Any non-empty key works for a local endpoint that ignores auth.
- A provider enables LLM-backed summaries.
- `GRAPH_EXTRACTION_ENABLED=true` adds LLM relation extraction at session end
  (one call per session, input proportional to its observations). A fresh store
  still reports `graph-index needs-migration`; run
  `agentmemory graph-index migrate --allow-legacy-scan` once, otherwise the
  graph recall stream stays off.
- For a local gateway such as magpie, set `AGENTMEMORY_LLM_PROVIDER=openai`
  and point the three `OPENAI_*` values at it: `OPENAI_BASE_URL`,
  `OPENAI_API_KEY`, `OPENAI_MODEL`. The gateway must expose
  `/v1/chat/completions`.

On a Windows host add the data directory and the offset ports:

```env
AGENTMEMORY_DATA_DIR=C:/Users/<you>/.agentmemory/data
AGENTMEMORY_URL=http://127.0.0.1:3112
III_REST_PORT=3112
III_VIEWER_PORT=3114
III_ENGINE_PORT=49135
```

`AGENTMEMORY_URL` in the user environment overrides the file for clients that
never read `~/.agentmemory/.env` (the omp extension, the OpenCode plugin).

Verify the provider before wiring agents:

```bash
curl -fsS http://127.0.0.1:3111/agentmemory/livez   # 3112 on Windows
agentmemory status
```

Expect `Provider: llm` and `Embeddings: local (384 dims)`.

## Wire agents

Do not mix a plugin with `agentmemory connect` for the same agent; both add MCP
and duplicate tools/capture.

| Agent       | Command                                                                                                   | Notes                                                                                                |
| ----------- | --------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------- |
| Claude Code | `claude plugin marketplace add rohitg00/agentmemory` then `claude plugin install agentmemory@agentmemory` | Leave plugin URL/secret empty for local. Trust the workspace/plugin; verify `/mcp`.                  |
| Codex       | `codex plugin marketplace add rohitg00/agentmemory` then `codex plugin add agentmemory@agentmemory`       | Trust the 6 hooks in `/hooks`; verify `codex mcp list`.                                              |
| omp         | `agentmemory connect omp --with-mcp`                                                                      | Installs under the active OMP agent dir and edits `config.yml`. Restart, then `/agentmemory-status`. |
| OpenCode    | `opencode mcp add agentmemory --global --env AGENTMEMORY_FORCE_PROXY=1 -- npx -y @agentmemory/mcp`        | V2 writes `mcp.servers`. Verify with `opencode api mcp.list`; `opencode mcp list` can print "No MCP servers configured" even while connected. |

On a Windows host every client must be pointed at 3112 explicitly: pipe
`{"agentmemory_url":"http://127.0.0.1:3112"}` to
`claude plugin configure agentmemory@agentmemory --values-stdin`, add
`--env AGENTMEMORY_URL=http://127.0.0.1:3112` to the OpenCode `mcp add`, and
export `AGENTMEMORY_URL` as a user environment variable for the omp extension
and the Codex hooks.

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
opencode api mcp.list                  # agentmemory status connected
```

A memory saved by one agent must be searchable from another. Test one Chinese
query and one English query. If Chinese recall is poor, check the daemon stderr
for the missing-jieba hint; local embeddings are English-centric and will not
fix it.

## Windows logon task

No systemd. Register a logon task that runs the npm shim:

```powershell
$exe = "$env:USERPROFILE\.local\bin\agentmemory.cmd"
$log = "$env:USERPROFILE\.agentmemory\daemon.log"
$a = New-ScheduledTaskAction -Execute pwsh.exe `
  -Argument "-NoLogo -NoProfile -WindowStyle Hidden -Command `"& '$exe' *> '$log'`""
$t = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
Register-ScheduledTask agentmemory -Action $a -Trigger $t -Force
Start-ScheduledTask agentmemory
```

`Start-ScheduledTask` proves it now; after that the daemon returns at every
logon. `agentmemory stop` stops the processes but leaves the task in place. A
crash is not restarted unless the task adds `-RestartCount`/`-RestartInterval`
through `New-ScheduledTaskSettingsSet`.

## Linux systemd user service

Linux only. The CLI daemonizes and exits, so the unit uses `Type=oneshot` with
`RemainAfterExit=yes`. `systemctl status` reports `active (exited)`, and
`ExecStop` calls `agentmemory stop`. A later daemon crash is not monitored by
systemd.

`~/.config/systemd/user/agentmemory.service`:

```ini
[Unit]
Description=agentmemory persistent memory daemon
Documentation=https://github.com/rohitg00/agentmemory
After=network.target

[Service]
Type=oneshot
RemainAfterExit=yes
Environment=HOME=%h
Environment=PATH=%h/.local/bin:/usr/local/bin:/usr/bin:/bin
Environment=CI=1
Environment=AGENTMEMORY_DATA_DIR=%h/.agentmemory/data
Environment=AGENTMEMORY_WORKER_BIN_DIR=%h/.agentmemory/workers
WorkingDirectory=%h
ExecStart=%h/.local/bin/agentmemory
ExecStop=%h/.local/bin/agentmemory stop
TimeoutStartSec=300
TimeoutStopSec=180
SyslogIdentifier=agentmemory

[Install]
WantedBy=default.target
```

`AGENTMEMORY_WORKER_BIN_DIR` is only needed for the pinned local-worker fallback;
drop it when the registry works.

Enable it:

```bash
systemctl --user daemon-reload
systemctl --user enable --now agentmemory.service
loginctl enable-linger "$USER"       # only if Linger=no; needed for boot start
```

Expect `active (exited)`; use `curl -fsS http://127.0.0.1:3111/agentmemory/livez`
for actual health. Manage with `systemctl --user {status,start,stop,restart}
agentmemory.service` and `journalctl --user -u agentmemory.service -f`. Do
**not** use `agentmemory stop` while the service is active; it desynchronizes
systemd.

WSL caveat: this starts when the WSL distro starts. Windows booting does not
launch WSL by itself; a Windows-side Task Scheduler task would be required, and
that was not tested.

## Troubleshooting

| Symptom                                              | Action                                                                                                                                                                                                                                                                                                                                                                           |
| ---------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `REGISTRY_UNREACHABLE` / `api.workers.iii.dev` fails | Download the pinned `state` and `http` workers, verify their SHA-256 from `https://api.workers.iii.dev/w/<name>/versions`, put both in one directory, and set `AGENTMEMORY_WORKER_BIN_DIR` in the systemd unit (or `.env`). At 0.9.35 the pins were `state@0.22.22` and `http@0.22.8`; read the current pins from `worker-compose.yaml`. Use the matching target archive; tested on Linux x86_64 only. |
| MCP tools missing or reduced                         | The shim may have fallen back to a local store. Ensure the daemon is healthy and the MCP entry uses `AGENTMEMORY_FORCE_PROXY=1` where supported.                                                                                                                                                                                                                                 |
| OpenCode lists no MCP server                         | Keep the V2 `mcp.servers` shape; run `opencode service restart`, then check `opencode api mcp.list` (the `opencode mcp list` command can print none while the server reports connected).                                                                                                                                                                                         |
| Windows: engine fails with `os error 10048`          | Something already holds 3111/49134 — usually a WSL2 daemon relayed onto Windows localhost. Stop it in WSL (`systemctl --user disable --now agentmemory.service`) or run the Windows instance on `3112`/`3114`/`49135`.                                                                                                                                                          |
| Claude says folder not trusted                       | Trust the workspace/plugin in Claude Code, then recheck `/mcp`.                                                                                                                                                                                                                                                                                                                  |
| Codex captures nothing                               | Trust the agentmemory hooks in `/hooks`.                                                                                                                                                                                                                                                                                                                                         |
| Duplicate tools/capture                              | Remove either the plugin or the `connect`-written MCP entry, not both.                                                                                                                                                                                                                                                                                                           |

## Backup

Stop the service first, then copy the data directory and
`~/.agentmemory/secret`. The file store flushes periodically, so a backup taken
while running can omit recent writes.
