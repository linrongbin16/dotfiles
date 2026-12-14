---
name: install-agentmemory
description: >-
  Install agentmemory and wire it into Claude Code, Codex, omp, and OpenCode
  with a local file store and an OpenAI-compatible LLM provider. Use when
  setting up shared persistent memory, including the Linux systemd user service.
metadata:
  version: "0.4"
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

Two companion services must already be running. **magpie** on
`127.0.0.1:3425` serves the chat model `group/agentmemory`;
**Ollama** on `127.0.0.1:11434` serves the `bge-m3` embeddings. The daemon
has no LLM of its own: without magpie it cannot summarize or extract
relations, and without Ollama it cannot embed. Neither is installed by this
skill's commands.

## Prerequisites

- Node.js 20+ (the package declares `>=20`), npm/npx, and `curl`, `sh`, `tar`,
  `jq` on POSIX.
- Ports `3111`, `3113`, `49134` free. A native Windows host uses
  `3112`, `3114`, `49135` instead, so a WSL2 daemon can keep the defaults.
- **magpie** (required, chat): installed and running (tray app on Windows); it serves
  `http://127.0.0.1:3425/v1` and the `group/agentmemory` chat model.
- **Ollama** (required, embeddings): installed with `bge-m3` pulled, listening
  on `127.0.0.1:11434`; `/v1/models` lists it as `bge-m3:latest`.
- Target agents installed: `claude`, `codex`, `omp`, `opencode`.

magpie must be running before installing agentmemory. `curl -s
http://127.0.0.1:3425/v1/models` must list `group/agentmemory`.
If magpie is not installed or running, ask user to provide it.

Ollama must be running before installing agentmemory. `curl -s
http://127.0.0.1:11434/v1/models` will list all installed models.
If doesn't contain `bge-m3` (`bge-m3:latest`), then pull it.
If Ollama is not installed or running, ask user to provide it.

On a Windows host with WSL2, install magpie and Ollama on Windows, not in the
distro. `127.0.0.1` reaches them from the distro only in mirrored networking
mode (`[wsl2]` `networkingMode=mirrored` in `%USERPROFILE%\.wslconfig`); the
`curl` probes below are the check. In the default NAT mode the Windows loopback
is not visible from the distro: point `OPENAI_BASE_URL` and
`OPENAI_EMBEDDING_BASE_URL` at the host IP, bind Ollama beyond loopback, and
allow both ports through Windows Firewall.

## Install

```bash
npm install -g @agentmemory/agentmemory@latest --prefix="$HOME/.local"
agentmemory init
```

`--prefix="$HOME/.local"` makes the install location deterministic instead of
relying on the current npm global prefix. On macOS/Linux npm links the binary
to `$HOME/.local/bin/agentmemory`; ensure that directory is on `PATH` (the
systemd unit expects it there).

`init` writes `~/.agentmemory/.env` only when absent. The global install is
required for the systemd unit.

On Windows, npm writes the shim into the prefix root, not a `bin` below it, so
the prefix must be the bin directory itself: `--prefix "$env:USERPROFILE\.local\bin"`
produces `%USERPROFILE%\.local\bin\agentmemory.cmd`. The first start downloads
the pinned iii engine ZIP into `%USERPROFILE%\.agentmemory\bin`.

```powershell
npm install -g --prefix "$env:USERPROFILE\.local\bin" @agentmemory/agentmemory@latest
agentmemory init
```

## LLM provider

Edit `~/.agentmemory/.env` (`%USERPROFILE%\.agentmemory\.env` on Windows):

```env
AGENTMEMORY_STATE_BACKEND=file
AGENTMEMORY_LLM_PROVIDER=openai
OPENAI_API_KEY=magpie
OPENAI_BASE_URL=http://127.0.0.1:3425/v1
OPENAI_MODEL=group/agentmemory
MAX_TOKENS=8192
AGENTMEMORY_LLM_TIMEOUT_MS=120000
EMBEDDING_PROVIDER=openai
OPENAI_EMBEDDING_BASE_URL=http://127.0.0.1:11434/v1
OPENAI_EMBEDDING_API_KEY=ollama
OPENAI_EMBEDDING_MODEL=bge-m3
OPENAI_EMBEDDING_DIMENSIONS=1024
AGENTMEMORY_AUTO_COMPRESS=true
AGENTMEMORY_INJECT_CONTEXT=true
GRAPH_EXTRACTION_ENABLED=true
```

The five embedding keys are fixed: Ollama with `bge-m3` at 1024 dimensions is
the only embedding path. The Ollama section below covers installing it.

The three chat keys are fixed too: magpie at `127.0.0.1:3425` serves
`group/agentmemory` and does not check the API key, so `OPENAI_API_KEY=magpie`.

- magpie must be running before the daemon starts. `curl -s
http://127.0.0.1:3425/v1/models` must list `group/agentmemory`.
- A provider enables LLM-backed summaries.
- `GRAPH_EXTRACTION_ENABLED=true` adds LLM relation extraction at session end
  (one call per session, input proportional to its observations). A fresh store
  still reports `graph-index needs-migration`; run
  `agentmemory graph-index migrate --allow-legacy-scan` once, otherwise the
  graph recall stream stays off.
- `AGENTMEMORY_INJECT_CONTEXT` enables context injection through the host
  hooks. Hooks read their own process environment, not this file, so also set
  it where each host starts: `true` for the Claude Code and Codex hooks (Claude
  Code `settings.json` `env`, or a user environment variable), and `1` for the
  omp and Pi extensions, which accept only `1`. One value cannot serve both:
  a global `1` disables the `true`-only Codex hooks, and a global `true` leaves
  omp/Pi file enrichment off (their recall still runs). OpenCode injects
  unconditionally; set it in `mcp.servers.agentmemory.environment` only to pass
  it to the MCP process.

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

## Ollama and bge-m3 embeddings

Ollama is installed for multilingual embeddings only; chat stays on magpie. The
steps below are the Windows install, verified with Ollama 0.40.22 on a CPU-only
Windows 11 host; on macOS/Linux install Ollama from its own package (`brew
install ollama` or the install script), pull `bge-m3`, and reuse the `.env`
block above unchanged.

### Install and autostart

Install Ollama for Windows and launch it once from the Start menu. The app
(`ollama app.exe`) runs in the tray, starts `ollama.exe serve` as its child on
`127.0.0.1:11434`, and writes its own Startup shortcut, so it returns at every
logon. That is the supported shape; do not wrap it in a Windows service or a
SYSTEM boot task, which adds nothing for a per-user tool and drops the
interactive session.

The CLI may not be on `PATH`. Call the per-user install location
`"$env:LOCALAPPDATA\Programs\Ollama\ollama.exe"`, or use the REST API. Set
`OLLAMA_HOST=127.0.0.1:11434` and `OLLAMA_KEEP_ALIVE=-1` as user variables, then
restart the app once: the server binds loopback only and keeps `bge-m3`
resident.

Model pulls go to `registry.ollama.ai`. On a network that requires a proxy, set
`HTTP_PROXY` and `HTTPS_PROXY` as user variables with
`NO_PROXY=127.0.0.1,localhost`; the tray app inherits them at logon.

```powershell
New-Item -ItemType Directory -Force "$env:USERPROFILE\.ollama\models"
& "$env:LOCALAPPDATA\Programs\Ollama\ollama.exe" pull bge-m3
```

`bge-m3` is 1.2 GB, 1024 dimensions, 8192 context, 100+ languages. Without the
models directory the daemon log warns `models path not accessible`.

### Point agentmemory at it

The `.env` block above sets `EMBEDDING_PROVIDER=openai` against
`http://127.0.0.1:11434/v1` with `bge-m3` at 1024 dimensions. Write it after
`agentmemory init` and before the first daemon start.

`OPENAI_EMBEDDING_BASE_URL` is explicit on purpose: without it embeddings fall
back to `OPENAI_BASE_URL`, and magpie answers `no embedding model`.
`OPENAI_EMBEDDING_DIMENSIONS` is required because the built-in dimension table
knows only OpenAI models and defaults to 1536.

Probe the endpoint before the first start:

```bash
curl -s http://127.0.0.1:11434/v1/embeddings \
  -H 'Content-Type: application/json' \
  -d '{"model":"bge-m3","input":["hello","你好"]}' | jq '.data[0].embedding | length'
```

Expect `1024`. Start the daemon, then verify:

```bash
curl -fsS http://127.0.0.1:3112/agentmemory/livez
agentmemory status
```

Expect `Provider: llm` and `Embeddings: openai (1024 dims)`. New observations
get their vector when captured, so a fresh store needs no re-embedding.

An existing store written at another dimension — a `local` 384-dim index is the
common case — cannot be reused: cross-dimension cosine returns 0, and the
daemon refuses to start with
`Refusing to start: persisted vector index has N of N vectors with the wrong dimension`.
Discard those vectors once and re-embed in batches:

1. Add `AGENTMEMORY_DROP_STALE_INDEX=true` and `AGENTMEMORY_VECTOR_BACKFILL=all`
   to `.env`, then start the daemon. The boot log reports
   `discarding the persisted vectors`; the index rebuilds from live
   observations.
2. Backfill runs in the background at `AGENTMEMORY_VECTOR_BACKFILL_MAX`
   documents per boot (default 500). At the limit the state turns `paused` with
   `This start reached its limit of 500 documents`; restart to embed the next
   batch. About 1100 documents took three stop/start cycles.
3. Once the state is `idle` with nothing pending, remove
   `AGENTMEMORY_DROP_STALE_INDEX`. The 1024-dim index is persisted and later
   starts load it. `AGENTMEMORY_VECTOR_BACKFILL=all` can stay; it only
   authorizes a whole-store backfill.

Watch progress from the viewer's health page, or from the status endpoint
(needs the daemon secret):

```bash
curl -s -H "Authorization: Bearer $(cat ~/.agentmemory/secret)" \
  http://127.0.0.1:3111/agentmemory/status |
  jq '.index | {vectorBackfillState, vectorDocuments, bm25Documents, pendingVectorBackfill}'
```

`vectorDocuments` climbs to `bm25Documents` and `pendingVectorBackfill` reaches
0. On the Windows host, use port `3112` and
`Get-Content "$env:USERPROFILE\.agentmemory\secret"` for the secret.

## Wire agents

Do not mix a plugin with `agentmemory connect` for the same agent; both add MCP
and duplicate tools/capture.

| Agent       | Command                                                                                                   | Notes                                                                                                                                         |
| ----------- | --------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| Claude Code | `claude plugin marketplace add rohitg00/agentmemory` then `claude plugin install agentmemory@agentmemory` | Leave plugin URL/secret empty for local. Trust the workspace/plugin; verify `/mcp`.                                                           |
| Codex       | `codex plugin marketplace add rohitg00/agentmemory` then `codex plugin add agentmemory@agentmemory`       | Trust the 6 hooks in `/hooks`; verify `codex mcp list`.                                                                                       |
| omp         | `agentmemory connect omp --with-mcp`                                                                      | Installs under the active OMP agent dir and edits `config.yml`. Restart, then `/agentmemory-status`.                                          |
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

The commands below are POSIX shell; on Windows use the PowerShell equivalents.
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

A memory saved by one agent must be searchable from another. Save one memory in
Chinese and one in English, then query each in the other language. Chinese BM25
works once `@node-rs/jieba` is loaded (it ships inside the agentmemory package);
the missing-jieba hint in the daemon stderr means segmentation fell back to
whole runs. Cross-language hits come from `bge-m3`; BM25 and the graph alone are
language-specific. Ranking favours documents that share the query language
because BM25 and the graph contribute too, so keep bilingual `concepts` on saved
memories.

## Windows logon task

No systemd. Register a logon task that runs the npm shim:

```powershell
$exe = "$env:USERPROFILE\.local\bin\agentmemory.cmd"
$log = "$env:USERPROFILE\.agentmemory\daemon.log"
$a = New-ScheduledTaskAction -Execute powershell.exe `
  -Argument "-NoLogo -NoProfile -WindowStyle Hidden -Command `"& '$exe' *> '$log'`""
$t = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
$t.Delay = "PT3M"
Register-ScheduledTask agentmemory -Action $a -Trigger $t -Force
Start-ScheduledTask agentmemory
```

`Start-ScheduledTask` proves it now; after that the daemon returns at every
logon, three minutes after it. `New-ScheduledTaskTrigger -AtLogOn` has no
`-Delay` parameter, so the snippet sets the logon trigger's `Delay` property to
`PT3M`: the daemon starts after the desktop and the companion services have
settled, instead of competing with them at logon. `powershell.exe` is the
built-in 5.1; use `pwsh.exe` when PowerShell 7 is installed. `agentmemory stop`
stops the processes but leaves the task in place. A crash is not restarted
unless the task adds `-RestartCount`/`-RestartInterval` through
`New-ScheduledTaskSettingsSet`.

To move the delay on a task that already exists:

```powershell
$t = (Get-ScheduledTask agentmemory).Triggers[0]
$t.Delay = "PT3M"
Set-ScheduledTask agentmemory -Trigger $t
```

Editing the trigger leaves a running daemon alone; the new delay applies at the
next logon. Confirm the stored value with
`(Get-ScheduledTask agentmemory).Triggers[0].Delay` (`PT3M`) or
`schtasks /query /tn agentmemory /xml` (`<Delay>PT3M</Delay>`).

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

The `PATH` line lists the usual FHS directories; add your distro's bin paths
when they differ. `AGENTMEMORY_WORKER_BIN_DIR` is only needed for the pinned
local-worker fallback; drop it when the registry works.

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

| Symptom                                              | Action                                                                                                                                                                                                                                                                                                                                                                                                 |
| ---------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `REGISTRY_UNREACHABLE` / `api.workers.iii.dev` fails | Download the pinned `state` and `http` workers, verify their SHA-256 from `https://api.workers.iii.dev/w/<name>/versions`, put both in one directory, and set `AGENTMEMORY_WORKER_BIN_DIR` in the systemd unit (or `.env`). At 0.9.35 the pins were `state@0.22.22` and `http@0.22.8`; read the current pins from `worker-compose.yaml`. Use the matching target archive; tested on Linux x86_64 only. |
| MCP tools missing or reduced                         | The shim may have fallen back to a local store. Ensure the daemon is healthy and the MCP entry uses `AGENTMEMORY_FORCE_PROXY=1` where supported.                                                                                                                                                                                                                                                       |
| OpenCode lists no MCP server                         | Keep the V2 `mcp.servers` shape; run `opencode service restart`, then check `opencode api mcp.list` (the `opencode mcp list` command can print none while the server reports connected).                                                                                                                                                                                                               |
| Windows: engine fails with `os error 10048`          | Something already holds 3111/49134 — usually a WSL2 daemon relayed onto Windows localhost. Stop it in WSL (`systemctl --user disable --now agentmemory.service`) or run the Windows instance on `3112`/`3114`/`49135`.                                                                                                                                                                                 |
| Claude says folder not trusted                       | Trust the workspace/plugin in Claude Code, then recheck `/mcp`.                                                                                                                                                                                                                                                                                                                                        |
| Codex captures nothing                               | Trust the agentmemory hooks in `/hooks`.                                                                                                                                                                                                                                                                                                                                                               |
| Duplicate tools/capture                              | Remove either the plugin or the `connect`-written MCP entry, not both.                                                                                                                                                                                                                                                                                                                                 |
| Embedding calls fail with `no embedding model`       | `OPENAI_EMBEDDING_BASE_URL` is unset, so embeddings went to `OPENAI_BASE_URL`, which serves chat only.                                                                                                                                                                                                                                                                                                 |
| Embedding switch leaves the daemon refusing to start | Persisted vectors were written at another dimension (e.g. `local`, 384). Add `AGENTMEMORY_DROP_STALE_INDEX=true` and `AGENTMEMORY_VECTOR_BACKFILL=all`, start, restart once per 500-document batch until `vectorBackfillState` is `idle`, then remove the drop flag. |
| `ollama pull` stalls or times out                    | Pulls go through `HTTP_PROXY`. Set it as a user variable, restart the tray app, then retry.                                                                                                                                                                                                                                                                                                            |

## Backup

Stop the service first, then copy the data directory and the secret file beside
`.env` (`~/.agentmemory/secret`, or `%USERPROFILE%\.agentmemory\secret` on
Windows). The file store flushes periodically, so a backup taken while running
can omit recent writes.
