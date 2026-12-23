---
name: install-agentmemory
description: >-
  Install agentmemory and wire it into Claude Code, Codex, omp, and OpenCode
  with a local file store and an OpenAI-compatible LLM provider. Use when
  setting up shared persistent memory, migrating its embedding index, or
  registering the Windows logon task and watchdog or Linux systemd user
  service.
metadata:
  version: "0.9"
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
three explicitly when both instances must keep running. Clients that must
reach the Windows instance need `AGENTMEMORY_URL=http://127.0.0.1:3112`;
Wire agents shows where each client keeps it. Commands in this document use
the default ports; on a native Windows host substitute 3112/3114/49135.

State backends are `file` (default) and `redis`. The file store lives at
`<data-dir>/state_store.db`, a directory of scope `.bin` files.

Use an explicit data directory so the daemon, CLI, and service agree. Keep it
on every start:

```bash
CI=1 agentmemory --data-dir "$HOME/.agentmemory/data"
```

## Prerequisites

- Node.js 20+ (the package declares `>=20`), npm/npx, and `curl`, `sh`, `tar`,
  `jq` on POSIX.
- Ports `3111`, `3113`, `49134` free (a native Windows host uses `3112`,
  `3114`, `49135`).
- **magpie** (chat) on `127.0.0.1:3425`, serving `group/agentmemory`.
- **Ollama** (embeddings) on `127.0.0.1:11434` with `bge-m3-q8` pulled or
  created.
- Target agents installed: `claude`, `codex`, `omp`, `opencode`.

The daemon has no LLM of its own: without magpie it cannot summarize or
extract relations, and without Ollama it cannot embed. Neither is installed by
this skill's commands, so both must run before installation.

Verify magpie before continuing; start the daemon only after this probe
succeeds:

```bash
curl -s http://127.0.0.1:3425/v1/models   # lists group/agentmemory
```

If the probe fails or magpie is absent, stop and ask the user to provide it.

Verify Ollama the same way:

```bash
curl -s http://127.0.0.1:11434/v1/models  # lists bge-m3-q8:latest
```

Create `bge-m3-q8` when missing; stop and ask the user when Ollama is absent.

On a Windows host with WSL2, install magpie and Ollama on Windows, not in the
distro. `127.0.0.1` reaches them from the distro only in mirrored networking
mode (`[wsl2]` `networkingMode=mirrored` in `%USERPROFILE%\.wslconfig`); the
`curl` probes above are the check. In the default NAT mode the Windows loopback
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

`init` writes `~/.agentmemory/.env` only when absent. The non-`npx` install
is required for the systemd unit.

On Windows, npm writes the shim into the prefix root, not a `bin` below it, so
the prefix must be the bin directory itself: `--prefix "$env:USERPROFILE\.local\bin"`
produces `%USERPROFILE%\.local\bin\agentmemory.cmd`. The first start downloads
the pinned iii engine ZIP and leaves `iii.exe` in
`%USERPROFILE%\.agentmemory\bin`.

```powershell
npm install -g --prefix "$env:USERPROFILE\.local\bin" @agentmemory/agentmemory@latest
agentmemory init
```

## Daemon `.env`

Edit `~/.agentmemory/.env` (`%USERPROFILE%\.agentmemory\.env` on Windows)
after `agentmemory init` and before the first daemon start; restart the daemon
after every later edit:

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
OPENAI_EMBEDDING_MODEL=bge-m3-q8
OPENAI_EMBEDDING_DIMENSIONS=1024
AGENTMEMORY_AUTO_COMPRESS=true
AGENTMEMORY_INJECT_CONTEXT=true
GRAPH_EXTRACTION_ENABLED=true
```

The embedding keys are fixed: Ollama with `bge-m3-q8` at 1024 dimensions is the
only embedding path; the Ollama section covers installing it.

The chat endpoint is fixed too: magpie at `127.0.0.1:3425` serves
`group/agentmemory`, so `OPENAI_API_KEY=magpie` is a placeholder it never
checks.

- `AGENTMEMORY_LLM_PROVIDER=openai` turns on LLM-backed summaries and relation
  extraction; without it the daemon only captures observations. Compression
  also needs `AGENTMEMORY_AUTO_COMPRESS=true`, set above.
- `GRAPH_EXTRACTION_ENABLED=true` adds LLM relation extraction at session end
  (one call per session, input proportional to its observations). A fresh store
  still reports `graph-index needs-migration`; run
  `agentmemory graph-index migrate --allow-legacy-scan` once, otherwise the
  graph recall stream stays off.
- `AGENTMEMORY_INJECT_CONTEXT=true` in this file opts Claude-style hooks into
  context injection. Hosts that read only their own process environment need
  it there as well: `true` for the Claude Code and Codex hooks (Claude Code
  `settings.json` `env`, or a user environment variable); `1` for the omp
  extension's file enrichment in omp's active agent `.env`
  (`~/.omp/agent/.env`; a named profile uses
  `~/.omp/profiles/<name>/agent/.env`), which omp loads into the extension's
  process environment at startup (a shell-exported value still wins). Pi
  accepts only `1` too. A single global value cannot serve both: `1` disables
  the `true`-only Codex hooks, and `true` leaves omp/Pi enrichment off (their
  recall still runs). OpenCode injects unconditionally; set it in
  `mcp.servers.agentmemory.environment` only to pass it to the MCP process.

On a native Windows host add the data directory and the offset ports:

```env
AGENTMEMORY_DATA_DIR=C:/Users/<you>/.agentmemory/data
AGENTMEMORY_URL=http://127.0.0.1:3112
III_REST_PORT=3112
III_VIEWER_PORT=3114
III_ENGINE_PORT=49135
```

Clients that never read this file keep `AGENTMEMORY_URL` in their own
configuration; Wire agents lists where.

## Ollama and bge-m3-q8 embeddings

Ollama is installed for multilingual embeddings only; chat stays on magpie. The
Windows steps below were verified with Ollama 0.40.22 on a CPU-only Windows 11
host; on macOS/Linux install Ollama from its own package (`brew install ollama`
or the install script), create `bge-m3-q8`, and reuse the `.env` block
unchanged.

`bge-m3-q8` is the quantized build used here: it is the same model (1024
dimensions, 8192 context) and, with several agents embedding at once, uses less
memory and less CPU than the F16 original.

### Windows install and autostart

Install Ollama for Windows and launch it once from the Start menu. The app
(`ollama app.exe`) runs in the tray, starts `ollama.exe serve` as its child on
`127.0.0.1:11434`, and writes its own Startup shortcut, so it returns at every
logon. That is the supported shape; do not wrap it in a Windows service or a
SYSTEM boot task, which adds nothing for a per-user tool and drops the
interactive session.

The CLI may not be on `PATH`. Call the per-user install location
`"$env:LOCALAPPDATA\Programs\Ollama\ollama.exe"`, or use the REST API. Set
`OLLAMA_HOST=127.0.0.1:11434` and `OLLAMA_KEEP_ALIVE=-1` as user variables, then
restart the app once: the server binds loopback only and keeps `bge-m3-q8`
resident. `-1` keeps it loaded indefinitely: a bare number counts seconds (`1`
unloads the model a second later) and `true` is not a duration, so the server
silently falls back to the default five minutes. Check with
`curl -s http://127.0.0.1:11434/api/ps` after an embedding call; a resident
model lists `bge-m3-q8` with `expires_at` years away.

Model pulls go to `registry.ollama.ai`. On a network that requires a proxy, set
`HTTP_PROXY` and `HTTPS_PROXY` as user variables with `NO_PROXY=127.0.0.1`; the
tray app inherits them at logon. `ollama create` pulls nothing, so the
quantized build works offline.

```powershell
New-Item -ItemType Directory -Force "$env:USERPROFILE\.ollama\models"
$ollama = "$env:LOCALAPPDATA\Programs\Ollama\ollama.exe"
& $ollama pull bge-m3
& $ollama create bge-m3-q8 -f "$env:USERPROFILE\.ollama\modelfiles\bge-m3-q8.ollama"
```

The Modelfile is the F16 model with `PARAMETER num_ctx 2048` and
`FROM bge-m3`; `ollama create` quantizes it locally. On a machine with the
Ollama install directory's `llama-quantize.exe`, quantize first and point `FROM`
at the `.gguf`:

```powershell
& "$env:LOCALAPPDATA\Programs\Ollama\lib\ollama\llama-quantize.exe" `
  "$env:USERPROFILE\.ollama\models\blobs\sha256-<bge-m3-model-blob>" `
  "$env:USERPROFILE\.ollama\modelfiles\bge-m3-Q8_0.gguf" Q8_0
& $ollama create bge-m3-q8 -f "$env:USERPROFILE\.ollama\modelfiles\bge-m3-q8.ollama"
```

`ollama create` copies the GGUF into a blob, so delete the temporary `.gguf`
afterwards. `num_ctx 2048` covers observed agentmemory embed inputs (p99 under
300 tokens); Ollama's default 16384 is larger than the model's trained 8192.
Without the models directory the daemon log warns `models path not accessible`.

### Point agentmemory at it

The `.env` block above sets `EMBEDDING_PROVIDER=openai` against
`http://127.0.0.1:11434/v1` with `bge-m3-q8` at 1024 dimensions.

`OPENAI_EMBEDDING_BASE_URL` is explicit on purpose: without it embeddings fall
back to `OPENAI_BASE_URL`, and magpie answers `no embedding model`.
`OPENAI_EMBEDDING_DIMENSIONS` is required because the built-in dimension table
knows only OpenAI models and defaults to 1536.

Probe the endpoint before the first start:

```bash
curl -s http://127.0.0.1:11434/v1/embeddings \
  -H 'Content-Type: application/json' \
  -d '{"model":"bge-m3-q8","input":["hello","你好"]}' | jq '.data[0].embedding | length'
```

Expect `1024`. Start the daemon, then verify:

```bash
curl -fsS http://127.0.0.1:3111/agentmemory/livez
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
0. On Windows, read the secret with
`Get-Content "$env:USERPROFILE\.agentmemory\secret"`.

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
export `AGENTMEMORY_URL` as a user environment variable for the Codex hooks and
the omp extension, which otherwise defaults to
`http://localhost:3111`; `%USERPROFILE%\.omp\agent\.env` carries the extension's
`AGENTMEMORY_INJECT_CONTEXT=1` instead.

OpenCode capture plugin: from a checkout of `rohitg00/agentmemory`, copy
`plugin/opencode/agentmemory-capture.ts` and `plugin/opencode/commands/*.md`
into the OpenCode config's `plugins/` and `commands/` directories. Resolve that
directory with `${OPENCODE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/opencode}`.
Do not also list the file under the `plugins` config key.

Install the 17 agentmemory skills once into the shared `~/.agents/skills`
directory. Codex, OpenCode, and omp all read skills from there; do not copy
them into OpenCode's native `~/.config/opencode/skills` directory. These commands
are POSIX shell; on Windows use the PowerShell equivalents:

```bash
npx -y skills@latest add rohitg00/agentmemory -g -a codex -a opencode -y --copy
```

`-a codex -a opencode` installs to `~/.agents/skills/<name>` for both agents, and
one copy serves Codex, OpenCode, and omp.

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
whole runs. Cross-language hits come from `bge-m3-q8`; BM25 and the graph alone are
language-specific. Ranking favours documents that share the query language
because BM25 and the graph contribute too, so keep bilingual `concepts` on saved
memories.

## Windows logon task and watchdog

No systemd. Register both scheduled tasks once, as part of the installation:
the logon task starts the npm shim, and the watchdog probes `agentmemory
status` every three minutes and restarts the daemon when it is unreachable.
The logon task's action starts the compose daemon and exits, so its
`RestartOnFailure` settings only cover the launch, not the long-running daemon:
without the watchdog, a compose crash waits for the next logon.

Register the logon task that runs the npm shim:

```powershell
$exe = "$env:USERPROFILE\.local\bin\agentmemory.cmd"
$log = "$env:USERPROFILE\.agentmemory\daemon.log"
$sh = if (Test-Path "$env:ProgramFiles\PowerShell\7\pwsh.exe") {
  "$env:ProgramFiles\PowerShell\7\pwsh.exe"
} else { "powershell.exe" }
$a = New-ScheduledTaskAction -Execute $sh `
  -Argument "-NoLogo -NoProfile -WindowStyle Hidden -Command `"& '$exe' *> '$log'`""
$t = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
$t.Delay = "PT3M"
$s = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
  -StartWhenAvailable -ExecutionTimeLimit ([TimeSpan]::Zero) `
  -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
Register-ScheduledTask agentmemory -Action $a -Trigger $t -Settings $s -Force
```

`Start-ScheduledTask agentmemory` in the watchdog registration below proves it
now; after that the daemon returns at every logon, three minutes after it.
`New-ScheduledTaskTrigger -AtLogOn` has no `-Delay` parameter, so the snippet
sets the logon trigger's `Delay` property to `PT3M`: the daemon starts after
the desktop and the companion services have settled, instead of competing with
them at logon. `powershell.exe` is the built-in 5.1; the snippet prefers
`pwsh.exe` when PowerShell 7 is installed. `agentmemory stop` stops the
processes but leaves the tasks in place. The settings block gives a crashed
daemon three restarts one minute apart; drop `-Settings` to register without
one.

To move the delay on a task that already exists:

```powershell
$t = (Get-ScheduledTask agentmemory).Triggers[0]
$t.Delay = "PT3M"
Set-ScheduledTask agentmemory -Trigger $t
```

The new delay applies at the next logon and leaves a running daemon alone;
`(Get-ScheduledTask agentmemory).Triggers[0].Delay` returns `PT3M`.

Write `%USERPROFILE%\.agentmemory\watchdog.ps1`:

```powershell
$ErrorActionPreference = 'SilentlyContinue'
$root = Join-Path $env:USERPROFILE '.agentmemory'
$cli = Join-Path $env:USERPROFILE '.local\bin\agentmemory.cmd'
$log = Join-Path $root 'watchdog.log'
$port = 3112
$namespace = "agentmemory-$port"
$env:AGENTMEMORY_URL = "http://127.0.0.1:$port"

& $cli status *> $null
if ($LASTEXITCODE -eq 0) { exit 0 }

function Write-WatchdogLog([string]$message) {
  Add-Content -LiteralPath $log -Value ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $message)
}

$compose = Get-CimInstance Win32_Process | Where-Object {
  $_.Name -eq 'iii.exe' -and $_.CommandLine -match ' compose ' -and $_.CommandLine -match $namespace
}
if ($compose) {
  Write-WatchdogLog "status unreachable but compose daemon still running (pid $($compose.ProcessId)); skip start"
  exit 0
}

Write-WatchdogLog 'status unreachable; starting agentmemory'
& $cli *> (Join-Path $root 'daemon.log')
Write-WatchdogLog "start command exited with code $LASTEXITCODE"
```

The status probe sets `AGENTMEMORY_URL`; the start command reads
`III_REST_PORT` from `~/.agentmemory/.env`, so keep that file's port equal to
`$port`. The compose-daemon check prevents a second instance when the daemon is
alive but REST is stuck; the watchdog only logs and skips in that case.

Register the watchdog task with a repeating trigger and `MultipleInstances
IgnoreNew` (no admin needed, same `InteractiveToken`/`LeastPrivilege` principal
as the logon task), then start the logon task to prove the daemon now:

```powershell
$script = "$env:USERPROFILE\.agentmemory\watchdog.ps1"
$sh = if (Test-Path "$env:ProgramFiles\PowerShell\7\pwsh.exe") {
  "$env:ProgramFiles\PowerShell\7\pwsh.exe"
} else { "powershell.exe" }
$a = New-ScheduledTaskAction -Execute $sh `
  -Argument "-NoLogo -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$script`"" `
  -WorkingDirectory "$env:USERPROFILE"
$t = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) `
  -RepetitionInterval (New-TimeSpan -Minutes 3)
$s = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew `
  -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
  -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
$p = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" `
  -LogonType Interactive -RunLevel Limited
Register-ScheduledTask agentmemory-watchdog `
  -Description "agentmemory watchdog: probes agentmemory status every 3 minutes and starts the daemon when unreachable" `
  -Action $a -Trigger $t -Settings $s -Principal $p -Force

Start-ScheduledTask agentmemory
```

The watchdog logs only when it starts the daemon or finds a compose daemon
alive without a working REST endpoint; an empty `watchdog.log` means every
probe was healthy. Verify recovery by stopping the daemon and waiting for the
next three-minute tick:

```powershell
Get-ScheduledTaskInfo agentmemory-watchdog |
  Select-Object LastRunTime, LastTaskResult, NextRunTime
agentmemory stop
# wait for the next tick, then:
curl.exe -fsS http://127.0.0.1:3112/agentmemory/livez
```

`agentmemory stop` removes `engine-state.json` and stops the compose tree, so
the watchdog sees the daemon as unreachable and starts a fresh instance.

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
agentmemory.service` and `journalctl --user -u agentmemory.service -f`. While
the service is active, stop it with `systemctl --user stop`: `agentmemory stop`
desynchronizes systemd.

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
| Embedding switch leaves the daemon refusing to start | Persisted vectors have another dimension (e.g. `local`, 384); follow the migration steps under Point agentmemory at it. |
| `ollama pull` stalls or times out                    | Pulls go through `HTTP_PROXY`. Set it as a user variable, restart the tray app, then retry.                                                                                                                                                                                                                                                                                                            |
| `bge-m3-q8` missing from Ollama                      | Create it from `bge-m3` with `ollama create bge-m3-q8 -f <Modelfile>` (see Ollama and bge-m3-q8 embeddings). |

## Backup

Stop the daemon first (the platform section covers how), then copy the data
directory and the secret beside `.env` (`~/.agentmemory/secret`, or
`%USERPROFILE%\.agentmemory\secret` on Windows). The file store flushes
periodically, so a live backup can omit recent writes.
