---
name: claude-plugin-proxy
description: >-
  Diagnose and work around Claude Code plugin/marketplace update hangs on
  Windows when a local HTTP proxy and git reply-check wrapper deadlock. Also
  covers SSH-over-HTTP-proxy via git connect.exe.
metadata:
  version: "0.2"
---

# Claude Code plugin update timeout & proxy troubleshooting

Scope: any `claude plugin marketplace update <name>` / `claude plugin update <plugin>@<marketplace>` on Windows 11 (native host). The hang affects all Claude plugins; `agentmemory` below is only a concrete example.

## Summary

The timeout is **not** caused by the network or the HTTP proxy. GitHub is reachable in under 1s over both direct and proxied paths. The hang comes from Claude Code's own git reply-check wrapper (`sh.exe -c "...filter_replies..."`) deadlocking the `git fetch` child process. Setting `CLAUDE_CODE_DISABLE_GIT_REPLY_CHECK=1` fixes it: the marketplace update completes in ~24s and the plugin update in <1s.

## Environment assumptions

- HTTP proxy: `http://127.0.0.1:7892`, set in:
  - env: `HTTP_PROXY`, `HTTPS_PROXY`, `ALL_PROXY`, `NO_PROXY=127.0.0.1,localhost,::1`
  - git config: `http.proxy`, `https.proxy`
- Git: `%USERPROFILE%\AppData\Local\Programs\Niubash\winuxcmd\usr\bin\git.exe` (2.56.0.windows.4.niugit)
- Claude Code bash detected as: `%USERPROFILE%\AppData\Local\Programs\Niubash\winuxcmd\usr\bin\bash.exe`
- OpenSSH: `C:\Windows\System32\OpenSSH\ssh.exe` 9.5p2, no `~/.ssh` directory, no keys/agent
- Git bundled `connect.exe`: `%USERPROFILE%\scoop\apps\git\current\ucrt64\bin\connect.exe`

## Evidence

### Network path is healthy

Example with `agentmemory` (`https://github.com/rohitg00/agentmemory.git`):

| Check | Result |
|---|---|
| `curl --noproxy '*' https://github.com/` | 200, 0.76s |
| `curl -x http://127.0.0.1:7892 https://github.com/` | 200, 0.74s |
| `curl -x http://127.0.0.1:7892 https://github.com/rohitg00/agentmemory.git/info/refs?service=git-upload-pack` | 200, 0.64s |
| `git ls-remote https://github.com/rohitg00/agentmemory.git HEAD` | ~1.2s |
| Manual replay of Claude's exact fetch args (`--depth=1 --filter=tree:0 --no-tags --no-write-fetch-head <sha>`) | 1.4–2.0s |
| Manual partial clone (`git clone --bare --filter=tree:0`) | 3.0s |

### Where it actually hangs

Process tree during a hung update (any marketplace/plugin):

```
claude.exe plugin marketplace update <name>
└─ git.exe <many -c flags> fetch --depth=1 --filter=tree:0 ...
   └─ git remote-checked-<uuid> https://github.com/<owner>/<repo>.git ...
      └─ sh.exe -c "h() { git remote-https \"$@\" ... }; ... filter_replies ..."
         └─ git.exe remote-https ...
            └─ git-remote-https.exe https://github.com/<owner>/<repo>.git
```

- `git-remote-https.exe` had **no TCP connections** (`netstat` empty for its PID).
- `GIT_TRACE2_EVENT` stopped at `cmd_name` = `remote-curl`; the fetch never exited.
- Claude debug log looped on:
  - `Marketplace checkout probe: local <sha> ... remote <sha> ... — re-cloning`
  - `Another fetch holds %USERPROFILE%\.claude\plugins\marketplaces\<name>..download; waiting for it`
- Leftover temp dirs `marketplaces/<name>..~*` accumulated each run.

The `sh.exe` wrapper is Claude's git HTTP reply filter (it buffers/filters `git-remote-https` protocol v2 replies). On this Windows setup the wrapper and `git-remote-https` deadlock, so the fetch never completes.

### Root-cause confirmation

`strings claude.exe` showed the switch `CLAUDE_CODE_DISABLE_GIT_REPLY_CHECK`. With it set:

```powershell
$env:CLAUDE_CODE_DISABLE_GIT_REPLY_CHECK = "1"
claude plugin marketplace update <name>          # 23.5s, "✔ Successfully updated marketplace: <name>"
claude plugin update <plugin>@<marketplace>      # 0.7s, "updated from <old> to <new>"
```

## Workaround

For any manual Claude plugin/marketplace update on this host:

```powershell
$env:CLAUDE_CODE_DISABLE_GIT_REPLY_CHECK = "1"
claude plugin marketplace update <name>
claude plugin update <plugin>@<marketplace>
```

If a previous run was killed, remove stale temp dirs first:

```powershell
Remove-Item "$env:USERPROFILE\.claude\plugins\marketplaces\<name>..~*" -Recurse -Force
```

## SSH over HTTP proxy

- Windows OpenSSH 9.5 does **not** honor `HTTP_PROXY` / `HTTPS_PROXY` / `ALL_PROXY`; it needs `ProxyCommand`.
- Git's `connect.exe` can tunnel SSH via the local HTTP proxy (verified: it reaches GitHub and gets `Permission denied (publickey)`, i.e. transport works, auth missing because no SSH key exists on this host).
- Test command:

  ```powershell
  ssh -o BatchMode=yes -o "ProxyCommand=%USERPROFILE%/scoop/apps/git/current/ucrt64/bin/connect.exe -H 127.0.0.1:7892 %h %p" -T git@github.com
  ```

- Optional `~/.ssh/config` entry if SSH via proxy is ever needed:

  ```
  Host github.com
    ProxyCommand %USERPROFILE%/scoop/apps/git/current/ucrt64/bin/connect.exe -H 127.0.0.1:7892 %h %p
  ```

  (A GitHub SSH key would still need to be created.)

- Claude marketplaces that use HTTPS URLs (the common case, e.g. `https://github.com/rohitg00/agentmemory.git`) are not affected by SSH proxy config.

## Example: agentmemory version notes at time of investigation

- npm `@agentmemory/agentmemory` `latest`: 0.9.37 (0.9.38 not published to npm yet; 404)
- GitHub `main` / plugin manifests: 0.9.38 (commit `806ffe77`)
- Claude Code plugin updated to 0.9.38 (from git marketplace)
- Codex plugin cache updated to 0.9.38; `codex plugin add` may fail with `failed to back up plugin cache entry: 拒绝访问` while a live `codex resume` process holds the cache dir — restart that session first
- OpenCode capture plugin/commands and shared `~/.agents/skills` match 0.9.38
- omp extension stays 0.9.37 until npm publishes 0.9.38 (only package.json version differs)
