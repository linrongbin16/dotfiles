---
name: install-mcp-memory-service
description: 用 uv 安装 MCP Memory Service，为 Claude/Codex/OpenCode/OMP 配置本地 SQLite 和原生 MCP stdio，并验证服务启动。
---

# 安装 MCP Memory Service 并接入 Claude/Codex/OpenCode/OMP

四个客户端共用同一个 SQLite 库。`memory server` 是 stdio 入口；`mcp-memory-server`、`memory-server` 启动 Streamable HTTP，别写进 stdio 配置。

## 安装

```sh
uv tool install 'mcp-memory-service[sqlite]'
uv tool dir --bin
```

`[sqlite]` 带本地语义搜索的 ONNX 嵌入依赖。把下文命令里的 `$HOME/.local/bin/memory` 换成 `uv tool dir --bin` 输出的绝对路径（Windows 为 `memory.exe`）。[上游安装文档](https://github.com/doobidoo/mcp-memory-service#readme)

## 环境变量（唯一来源）

四个客户端的 MCP 配置写同一组 env，各字段作用如下：

| 变量 | 值 | 作用 |
| --- | --- | --- |
| `MCP_MEMORY_STORAGE_BACKEND` | `sqlite_vec` | 本地 SQLite 向量后端 |
| `MCP_MEMORY_SQLITE_PRAGMAS` | `journal_mode=WAL,busy_timeout=15000,cache_size=20000` | WAL 允许多进程并发读、单进程写；写入方等锁 15 秒而不是立即失败 |
| `MCP_EMBEDDING_MODEL` | `paraphrase-multilingual-MiniLM-L12-v2` | 支持中文；与默认 `all-MiniLM-L6-v2` 同为 384 维，混用不报错但向量不可比、搜索失真，共用同一库的客户端必须一致 |
| `MCP_MEMORY_ONNX_PROVIDERS` | `CPUExecutionProvider` | 固定 CPU 推理，避开 Apple Silicon 上 CoreML 失败后的自动回退；结果相同，只影响性能 |
| `MCP_SEMANTIC_DEDUP_MODE` | `supersede` | 语义去重命中时存入新事实，旧记忆标记为被取代（`superseded_by`）；默认 `reject` 是拒写 |

后两项在服务启动时读取，改后重启客户端。同一组值再以 `export NAME=VALUE` 写进 `~/.zshrc` 和 `~/.bashrc`，另加 `export MCP_ALLOW_ANONYMOUS_ACCESS=true`（仅 HTTP 模式，本机客户端免 API key）：shell 里的 `memory server --http`、`memory status` 和从 shell 启动的 hooks 靠它用同一个库和模型。MCP 配置里的 env 仍要写全，从 IDE、桌面应用、systemd 或 agent daemon 启动的客户端不读 shell 配置；改完 `source` 对应文件或重开终端。

不设数据库路径，按平台默认（首次启动自动建目录）：Linux `~/.local/share/mcp-memory/sqlite_vec.db`，macOS `~/Library/Application Support/mcp-memory/sqlite_vec.db`，Windows `%LOCALAPPDATA%\mcp-memory\sqlite_vec.db`。命令里的 `$HOME` 由 shell 展开，配置中保存的是绝对路径。

## Claude Code

上游 README 的 `claude mcp add memory -- memory server` 不带 `-s`，默认写入只在当前目录生效的 local scope，也不带 env，依赖 PATH 和 shell 环境变量。改用 user scope 并写明配置，所有项目可用（以下为已验证的 Linux 配置）：

```sh
claude mcp add -s user memory \
  -e MCP_MEMORY_STORAGE_BACKEND=sqlite_vec \
  -e MCP_MEMORY_SQLITE_PRAGMAS=journal_mode=WAL,busy_timeout=15000,cache_size=20000 \
  -e MCP_EMBEDDING_MODEL=paraphrase-multilingual-MiniLM-L12-v2 \
  -e MCP_MEMORY_ONNX_PROVIDERS=CPUExecutionProvider \
  -e MCP_SEMANTIC_DEDUP_MODE=supersede \
  -- "$HOME/.local/bin/memory" server
```

写入 `~/.claude.json` 的 `mcpServers.memory`。已有同名注册时先移除，否则 `add` 报错；local scope 的同名项还会盖过 user scope：

```sh
claude mcp remove memory -s local   # 在原先执行 add 的目录下运行
claude mcp remove memory -s user
```

**验证**：`claude mcp get memory` 显示 `Scope: User config`、`Type: stdio`、`Status: ✔ Connected`；重启 Claude Code 后用 `/mcp` 确认能发现记忆工具，调用 `memory_health` 确认 `backend` 为 `sqlite-vec`。

## Codex

```sh
codex mcp add mcp-memory-service \
  --env MCP_MEMORY_STORAGE_BACKEND=sqlite_vec \
  --env MCP_MEMORY_SQLITE_PRAGMAS=journal_mode=WAL,busy_timeout=15000,cache_size=20000 \
  --env MCP_EMBEDDING_MODEL=paraphrase-multilingual-MiniLM-L12-v2 \
  --env MCP_MEMORY_ONNX_PROVIDERS=CPUExecutionProvider \
  --env MCP_SEMANTIC_DEDUP_MODE=supersede \
  -- "$HOME/.local/bin/memory" server
```

写入 `~/.codex/config.toml`（设置了 `CODEX_HOME` 则用该目录）中的 `[mcp_servers.mcp-memory-service]`；同名注册（含 HTTP 注册）整张表被替换，原有的 `url` 等字段一并清除。`startup_timeout_sec` 默认 30 秒，服务实测约 2.5 秒就绪，无需设置。[Codex MCP 配置文档](https://developers.openai.com/codex/mcp)

**验证**：`codex mcp get mcp-memory-service` 显示 `enabled: true`、`transport: stdio`；重启 Codex 后用 `/mcp` 确认工具，调用 `memory_health` 检查数据库连接。

## OpenCode

```sh
opencode mcp add memory --global \
  --env MCP_MEMORY_STORAGE_BACKEND=sqlite_vec \
  --env MCP_MEMORY_SQLITE_PRAGMAS=journal_mode=WAL,busy_timeout=15000,cache_size=20000 \
  --env MCP_EMBEDDING_MODEL=paraphrase-multilingual-MiniLM-L12-v2 \
  --env MCP_MEMORY_ONNX_PROVIDERS=CPUExecutionProvider \
  --env MCP_SEMANTIC_DEDUP_MODE=supersede \
  -- "$HOME/.local/bin/memory" server
```

写入 `~/.config/opencode/opencode.json`（`OPENCODE_CONFIG_DIR` 可改目录；XDG 风格，Windows 同样是 `~/.config/opencode`）的 `mcp.servers.memory`：`type` 为 `local`，`command` 为数组，env 放在 `environment`。`--global` 不能省，否则只写当前项目的配置；同名项整项替换，重复执行不会报错。OpenCode 2 用 `mcp.servers` 布局，旧版的 `mcp.memory` 已废弃。[OpenCode MCP 配置文档](https://opencode.ai/docs/mcp-servers)

**验证**：`opencode mcp list` 显示 `memory` 已连接；重启 OpenCode 后在 TUI 用 `/mcps` 确认，调用 `memory_health` 检查 `backend` 为 `sqlite-vec`、`embedding_model` 为 `paraphrase-multilingual-MiniLM-L12-v2`。

## OMP

OMP 只翻译项目级的 `.claude/.mcp.json`、`.codex/config.toml`、`opencode.json`，不读 Claude/Codex/OpenCode 的用户级配置，所以上面三节的注册不会出现在 OMP。必须单独写用户级 `~/.omp/agent/mcp.json`（命名 profile 为 `~/.omp/profiles/<name>/agent/mcp.json`，`PI_CODING_AGENT_DIR` 可改默认目录），不存在则新建：

```json
{
  "$schema": "https://raw.githubusercontent.com/can1357/oh-my-pi/main/packages/coding-agent/src/config/mcp-schema.json",
  "mcpServers": {
    "memory": {
      "type": "stdio",
      "command": "${HOME}/.local/bin/memory",
      "args": ["server"],
      "cwd": "${HOME}",
      "timeout": 120000,
      "env": {
        "MCP_MEMORY_STORAGE_BACKEND": "sqlite_vec",
        "MCP_MEMORY_SQLITE_PRAGMAS": "journal_mode=WAL,busy_timeout=15000,cache_size=20000",
        "MCP_EMBEDDING_MODEL": "paraphrase-multilingual-MiniLM-L12-v2",
        "MCP_MEMORY_ONNX_PROVIDERS": "CPUExecutionProvider",
        "MCP_SEMANTIC_DEDUP_MODE": "supersede"
      }
    }
  }
}
```

- `command`、`args`、`env`、`cwd` 中的 `${VAR}` / `${VAR:-default}` 会被展开；也可直接写 `uv tool dir --bin` 下的绝对路径。
- 这四项参与 stdio 进程的共享键，`cwd` 固定 `${HOME}` 让进程规格不随项目变化。本服务用 Python MCP SDK，是需要 `initialize` 握手的旧协议，OMP 按会话各起一个进程（2026-07-28 起的新版服务才跨会话共用一个）。
- `timeout` 是单个 MCP 请求的毫秒数，`0` 关闭客户端超时；默认工具调用 10 分钟、其他 30 秒，这里取 120 秒。
- stdio 暴露全部 29 个工具（含仅本地可用的 `memory_ingest`、`memory_harvest`），在 OMP 里名为 `mcp__memory__memory_health` 等，与 OMP 自带的 `retain`/`recall` 并存。
- 默认由每用户 daemon 托管，`/mcp list` 显示状态、pid 和共享会话数，`omp ps` 列出托管进程。三端同时运行各起一个进程、各加载一份 ONNX 模型；内存吃紧才改用常驻 HTTP。

**验证**：

```sh
OMP_MCP_REQUIRE_READY=1 omp -p --only-mcp memory 'Do not call any tools. Reply with exactly: OK'
```

退出码 0 且输出 `OK`，即证明配置被读取、服务已连接（`--only-mcp memory` 只加载该服务，`OMP_MCP_REQUIRE_READY=1` 让未就绪时以退出码 1 结束）。再实际调用一次工具：

```sh
omp -p --only-mcp memory 'Call mcp__memory__memory_health once and output its raw JSON result.'
```

确认 `backend` 为 `sqlite-vec`、`embedding_model` 为 `paraphrase-multilingual-MiniLM-L12-v2`。交互会话里 `/mcp list` 确认 `memory` 来自 `~/.omp/agent/mcp.json`，`/mcp test memory` 单独重连测试，改完文件执行 `/mcp reload`；回滚时删掉 `mcpServers.memory`（或在用户级文件里用 `disabledServers: ["memory"]` 隐藏）再 reload。
