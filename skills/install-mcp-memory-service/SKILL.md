---
name: install-mcp-memory-service
description: 用 uv 安装 MCP Memory Service，为 Claude/Codex/DSH/OMP 配置本地 SQLite 和原生 MCP stdio，并验证服务启动。
---

# 安装 MCP Memory Service 并接入 Claude/Codex/DSH/OMP

## 用 uv 安装

```sh
uv tool install 'mcp-memory-service[sqlite]'
uv tool dir --bin
```

`[sqlite]` 提供用于本地语义搜索的 ONNX 嵌入依赖。将 `uv tool dir --bin` 输出目录下的 `memory`（Windows 为 `memory.exe`）绝对路径。 [上游安装文档](https://github.com/doobidoo/mcp-memory-service#readme)

## 设置 shell 环境变量

把以下环境变量加入 `~/.zshrc` 和 `~/.bashrc`，取值与下文 MCP 配置中的 env 保持一致：

```sh
# mcp-memory-service
export MCP_ALLOW_ANONYMOUS_ACCESS=true
export MCP_MEMORY_STORAGE_BACKEND=sqlite_vec
export MCP_MEMORY_SQLITE_PRAGMAS="journal_mode=WAL,busy_timeout=15000,cache_size=20000"
export MCP_EMBEDDING_MODEL=paraphrase-multilingual-MiniLM-L12-v2
export MCP_MEMORY_ONNX_PROVIDERS=CPUExecutionProvider
export MCP_SEMANTIC_DEDUP_MODE=supersede
```

在 shell 中直接运行 `memory`（如 `memory server --http`、`memory status`）以及从 shell 启动的 hooks 和客户端会读取这些变量，访问与 MCP 客户端相同的数据库和嵌入模型。`MCP_ALLOW_ANONYMOUS_ACCESS=true` 只影响 HTTP 模式，允许本机客户端不带 API key 访问。MCP 配置中的 env 仍需写全：从 IDE、桌面应用或 systemd 启动的客户端不会读取 shell 配置文件。修改后执行 `source ~/.zshrc`（或 `source ~/.bashrc`），或重新打开终端。这里不设置数据库路径，服务按平台默认存放：Linux 为 `~/.local/share/mcp-memory/sqlite_vec.db`，macOS 为 `~/Library/Application Support/mcp-memory/sqlite_vec.db`，Windows 为 `%LOCALAPPDATA%\mcp-memory\sqlite_vec.db`，目录在首次启动时自动创建。

`MCP_MEMORY_ONNX_PROVIDERS=CPUExecutionProvider` 固定用 CPU 运行本地 ONNX 嵌入，避免 Apple Silicon 上 CoreML 推理失败后自动回退（CPU 结果无差异，只影响性能）；`MCP_SEMANTIC_DEDUP_MODE=supersede` 让语义去重命中时把更新的事实存入、并把旧记忆标记为被它取代（`superseded_by`），而不是默认的拒绝写入（`reject`）。两者都在存储启动时读取，修改后需重启使用 `memory` 的客户端。

## 配置 Claude Code 的 stdio MCP

上游 README 的 Claude Code 段落给出的是 `claude mcp add memory -- memory server`。这条命令不带 `-s`，默认写入 local scope，只在执行命令时的目录生效；它也不带 env，依赖 PATH 和 shell 环境变量。以下命令改为 user scope，所有项目可用，并写明 SQLite 配置，不依赖 Claude 的启动方式。以下是已验证的 Linux 配置：

```sh
claude mcp add -s user memory \
  -e MCP_MEMORY_STORAGE_BACKEND=sqlite_vec \
  -e MCP_MEMORY_SQLITE_PRAGMAS=journal_mode=WAL,busy_timeout=15000,cache_size=20000 \
  -e MCP_EMBEDDING_MODEL=paraphrase-multilingual-MiniLM-L12-v2 \
  -e MCP_MEMORY_ONNX_PROVIDERS=CPUExecutionProvider \
  -e MCP_SEMANTIC_DEDUP_MODE=supersede \
  -- "$HOME/.local/bin/memory" server
```

shell 会把 `$HOME` 展开成当前用户的主目录，配置中保存的是展开后的绝对路径。数据库用平台默认路径（见上文），与 Codex/DSH/OMP 配置指向同一个库，四个客户端共享记忆。共享同一数据库的所有客户端须使用相同的 `MCP_EMBEDDING_MODEL`：服务默认的 `all-MiniLM-L6-v2` 与 `paraphrase-multilingual-MiniLM-L12-v2` 同为 384 维，混用不会报错，但两者的向量不可比，语义搜索会失准；后者支持中文。`journal_mode=WAL` 允许多个进程同时读、一个进程写，`busy_timeout` 决定写入方等待锁的毫秒数。命令会写入 `~/.claude.json` 顶层的 `mcpServers.memory`。已有同名注册时先移除，否则 `add` 会报错；local scope 的同名注册还会覆盖 user scope：

```sh
claude mcp remove memory -s local   # 在原先执行 add 的目录下运行
claude mcp remove memory -s user
```

### 验证

```sh
claude mcp get memory
```

确认输出显示 `Scope: User config`、`Type: stdio` 和 `Status: ✔ Connected`。重启 Claude Code，用 `/mcp` 确认能发现记忆工具，再调用 `memory_health`，确认结果中 `backend` 为 `sqlite-vec`。

## 配置 Codex 的 stdio MCP

```sh
codex mcp add mcp-memory-service \
  --env MCP_MEMORY_STORAGE_BACKEND=sqlite_vec \
  --env MCP_MEMORY_SQLITE_PRAGMAS=journal_mode=WAL,busy_timeout=15000,cache_size=20000 \
  --env MCP_EMBEDDING_MODEL=paraphrase-multilingual-MiniLM-L12-v2 \
  --env MCP_MEMORY_ONNX_PROVIDERS=CPUExecutionProvider \
  --env MCP_SEMANTIC_DEDUP_MODE=supersede \
  -- "$HOME/.local/bin/memory" server
```

命令写入 `~/.codex/config.toml`（若设置了 `CODEX_HOME`，则写入该目录下的 `config.toml`）中的 `[mcp_servers.mcp-memory-service]` 表，shell 展开 `$HOME` 后保存为绝对路径。已有同名注册（包括 HTTP 注册）时，整张表会被替换，原有的 `url` 等字段一并移除。命令不指定数据库路径，服务使用平台默认位置（见「设置 shell 环境变量」），与 Claude、DSH 共用同一个库。

Codex 会以 `memory server` 启动 stdio 子进程。MCP Memory Service 13.2.2 的 `mcp-memory-server` 入口启动的是 Streamable HTTP。启动超时 `startup_timeout_sec` 默认 30 秒，服务实测约 2.5 秒完成初始化，无需设置。 [Codex MCP 配置文档](https://developers.openai.com/codex/mcp)

### 验证

```sh
codex mcp get mcp-memory-service
```

确认输出显示 `enabled: true` 和 `transport: stdio`。重启 Codex，用 `/mcp` 确认能发现记忆工具，再调用 `memory_health` 检查数据库连接。

## 配置 DSH 的 stdio MCP

DSH（DeepSeek Harness）用内置的 `@deepseek-ai/dsh-mcp-client` 连接 MCP 服务器。上游 `dsh/README.md` 给的是 `streamable-http`（需先常驻 `memory server --http`）；本 Skill 统一改用 `memory server` 的 stdio，与 Claude/Codex 保持一致、无需常驻服务，并复用同一组 env 共享同一个数据库和嵌入模型。服务器写在 profile 的 patch 层 `$DSH_HOME/profiles/<profile>/cordis.patch.yml`（`$DSH_HOME` 默认 `~/.dsh`）：该文件是顶层 YAML 数组，保留已有条目、追加一条 `insert`（`<profile>` 例如 `web`；写到 `$DSH_HOME/cordis.patch.yml` 则对所有 profile 生效）：

```yaml
- insert:
    - id: memory-mcp
      name: '@deepseek-ai/dsh-mcp-client'
      config:
        serverName: memory
        transport: stdio
        command: !!js process.env.HOME + '/.local/bin/memory'
        args: ['server']
        env:
          MCP_MEMORY_STORAGE_BACKEND: sqlite_vec
          MCP_MEMORY_SQLITE_PRAGMAS: "journal_mode=WAL,busy_timeout=15000,cache_size=20000"
          MCP_EMBEDDING_MODEL: paraphrase-multilingual-MiniLM-L12-v2
          MCP_MEMORY_ONNX_PROVIDERS: CPUExecutionProvider
          MCP_SEMANTIC_DEDUP_MODE: supersede
        startupTimeoutMs: 60000
        toolCallTimeoutMs: 120000
```

`command` 必须是 `memory` 的绝对路径（`uv tool dir --bin` 下的 `memory`，Windows 为 `memory.exe`）：DSH 从桌面/GUI 或 systemd 启动时不读 shell 配置文件，`~/.local/bin` 未必在 `PATH` 中；DSH 也不展开 `$HOME` 和 `~`，因此用 `!!js` 在加载时拼出绝对路径，实际输出不同时按 `uv tool dir --bin` 修改。已有同名注册（`id: memory-mcp` 或 `serverName: memory`，包括按上游配置的 HTTP 条目）时原地替换，不要再追加：两条 `serverName` 相同的条目会让后加载的一条报错，同一条目也不要同时写在 profile 级和 home 级两层。env 与 Claude/Codex/OMP 一致，四端默认读写同一个数据库，共享记忆，且须使用相同的 `MCP_EMBEDDING_MODEL`。`startupTimeoutMs` 覆盖启动（含 ONNX 模型加载，DSH 的协商会先后起两次进程），`toolCallTimeoutMs` 覆盖单次工具调用；未设 `failOnStartupError`（默认 `false`）时服务启动失败不影响 DSH 启动，只是不出现 `mcp__memory__*` 工具。stdio 比 HTTP 多暴露 `memory_ingest`、`memory_harvest` 等本地工具（13.2.2 实测共 29 个）。

### 验证

```sh
dsh --profile web --dump-config | grep -A20 'id: memory-mcp'
```

确认合成配置里该条目只出现一次（`!!js` 表达式原样显示，启动时才求值）。重启 DSH 宿主后新建会话，调用 `mcp__memory__memory_health`，确认 `backend` 为 `sqlite-vec`、`embedding_model` 为 `paraphrase-multilingual-MiniLM-L12-v2`。回滚时删除该 `- insert` 条目并重启；改动前建议先备份该文件。

## 配置 OMP 的 stdio MCP

OMP 的原生用户级 MCP 配置是 `~/.omp/agent/mcp.json`（命名 profile 为 `~/.omp/profiles/<name>/agent/mcp.json`，`PI_CODING_AGENT_DIR` 可改写默认目录）。OMP 会翻译项目级的 `.claude/.mcp.json`、`.codex/config.toml`、`opencode.json`，但不读取 Claude/Codex 的用户级配置，所以 Claude/Codex/DSH 的注册不会自动出现在 OMP，必须单独写这个文件。文件不存在时直接创建：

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

- `memory server` 默认就是 stdio；`mcp-memory-server` 和 `memory-server` 入口启动的是 Streamable HTTP，不要写进 stdio 配置。
- OMP 在发现配置时展开 `command`、`args`、`env`、`cwd` 里的 `${VAR}` / `${VAR:-default}`；不想依赖展开就把 `command` 写成 `uv tool dir --bin` 下的绝对路径。OMP 的 daemon 和会话不读 shell 配置文件，所以 env 必须在文件里写全，不能只靠 `~/.zshrc`。
- `cwd` 参与 stdio 进程的共享键（`command`、`args`、`cwd`、`env` 以及含 `TOKEN`/`SECRET`/`CONFIG` 等字样的继承环境变量）。写成 `${HOME}` 让服务不依赖当前项目目录，进程规格在各项目间保持稳定。注意本服务用 Python MCP SDK，属于需要 `initialize` 握手的旧协议服务：OMP 按会话各起一个进程（只有 2026-07-28 及以后版本的服务才跨会话共用一个进程），`cwd` 不会把多个会话合并成一个进程。
- `timeout` 是单个 MCP 请求的毫秒数，`0` 关闭客户端超时；默认工具调用 10 分钟、其他 30 秒。这里取 120 秒，与 DSH 的 `toolCallTimeoutMs` 一致。
- env 与 Claude/Codex/DSH 完全一致，四端读写同一个 SQLite 库。共享库的客户端必须使用相同的 `MCP_EMBEDDING_MODEL`，否则向量不可比、搜索失真。
- stdio 暴露全部 29 个工具（含仅本地可用的 `memory_ingest`、`memory_harvest`），在 OMP 里名为 `mcp__memory__memory_health`、`mcp__memory__memory_store` 等；OMP 自带的 `retain`/`recall` 记忆工具与它们并存，互不覆盖。
- 四个客户端同时运行时，每个客户端各起一个 `memory server` 进程：`journal_mode=WAL` 支持多进程并发读、单进程写，`busy_timeout` 让写入方等待锁而不是立即失败。每个进程都会加载一份 ONNX 嵌入模型（独立内存占用）；如果内存吃紧，才考虑改用常驻 HTTP 服务，否则 stdio 最省事。
- OMP 默认由每用户 daemon 托管 MCP 服务，会话通过 tunnel 附着；`/mcp list` 显示运行状态、pid 和共享会话数，`omp ps` 列出托管的进程。

### 验证

```sh
OMP_MCP_REQUIRE_READY=1 omp -p --only-mcp memory 'Do not call any tools. Reply with exactly: OK'
```

`--only-mcp memory` 只加载该服务；`OMP_MCP_REQUIRE_READY=1` 让 print 模式在服务未就绪时以退出码 1 结束，退出码 0 且输出 `OK` 即证明配置被读取、服务已连接。再实际调用一次工具：

```sh
omp -p --only-mcp memory 'Call mcp__memory__memory_health once and output its raw JSON result.'
```

确认 `backend` 为 `sqlite-vec`、`embedding_model` 为 `paraphrase-multilingual-MiniLM-L12-v2`。交互式会话里用 `/mcp list` 确认 `memory` 来自 `~/.omp/agent/mcp.json`，`/mcp test memory` 单独重连测试；改完文件执行 `/mcp reload`。回滚时删除 `mcpServers.memory` 条目（或在用户级文件里用 `disabledServers: ["memory"]` 隐藏）后 `/mcp reload`。
