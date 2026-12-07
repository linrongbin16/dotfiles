---
name: install-mcp-memory-service
description: 用 uv 安装 MCP Memory Service，为 Claude/Codex/DSH 配置本地 SQLite 和原生 MCP stdio，并验证服务启动。
---

# 安装 MCP Memory Service 并接入 Claude/Codex/DSH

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
export MCP_MEMORY_SQLITE_PATH="$HOME/.local/share/mcp-memory/sqlite_vec.db"
export MCP_MEMORY_SQLITE_PRAGMAS="journal_mode=WAL,busy_timeout=15000,cache_size=20000"
export MCP_EMBEDDING_MODEL=paraphrase-multilingual-MiniLM-L12-v2
```

在 shell 中直接运行 `memory`（如 `memory server --http`、`memory status`）以及从 shell 启动的 hooks 和客户端会读取这些变量，访问与 MCP 客户端相同的数据库和嵌入模型。`MCP_ALLOW_ANONYMOUS_ACCESS=true` 只影响 HTTP 模式，允许本机客户端不带 API key 访问。MCP 配置中的 env 仍需写全：从 IDE、桌面应用或 systemd 启动的客户端不会读取 shell 配置文件。修改后执行 `source ~/.zshrc`（或 `source ~/.bashrc`），或重新打开终端。

## 配置 Claude Code 的 stdio MCP

上游 README 的 Claude Code 段落给出的是 `claude mcp add memory -- memory server`。这条命令不带 `-s`，默认写入 local scope，只在执行命令时的目录生效；它也不带 env，依赖 PATH 和 shell 环境变量。以下命令改为 user scope，所有项目可用，并写明 SQLite 配置，不依赖 Claude 的启动方式。以下是已验证的 Linux 配置：

```sh
claude mcp add -s user memory \
  -e MCP_MEMORY_STORAGE_BACKEND=sqlite_vec \
  -e MCP_MEMORY_SQLITE_PATH="$HOME/.local/share/mcp-memory/sqlite_vec.db" \
  -e MCP_MEMORY_SQLITE_PRAGMAS=journal_mode=WAL,busy_timeout=15000,cache_size=20000 \
  -e MCP_EMBEDDING_MODEL=paraphrase-multilingual-MiniLM-L12-v2 \
  -- "$HOME/.local/bin/memory" server
```

shell 会把 `$HOME` 展开成当前用户的主目录，配置中保存的是展开后的绝对路径。`MCP_MEMORY_SQLITE_PATH` 与 Codex 配置指向同一个数据库，Claude 和 Codex 共享记忆。共享同一数据库的所有客户端须使用相同的 `MCP_EMBEDDING_MODEL`：服务默认的 `all-MiniLM-L6-v2` 与 `paraphrase-multilingual-MiniLM-L12-v2` 同为 384 维，混用不会报错，但两者的向量不可比，语义搜索会失准；后者支持中文。`journal_mode=WAL` 允许多个进程同时读、一个进程写，`busy_timeout` 决定写入方等待锁的毫秒数。命令会写入 `~/.claude.json` 顶层的 `mcpServers.memory`。已有同名注册时先移除，否则 `add` 会报错；local scope 的同名注册还会覆盖 user scope：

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
  --env MCP_MEMORY_SQLITE_PATH="$HOME/.local/share/mcp-memory/sqlite_vec.db" \
  --env MCP_MEMORY_SQLITE_PRAGMAS=journal_mode=WAL,busy_timeout=15000,cache_size=20000 \
  --env MCP_EMBEDDING_MODEL=paraphrase-multilingual-MiniLM-L12-v2 \
  -- "$HOME/.local/bin/memory" server
```

命令写入 `~/.codex/config.toml`（若设置了 `CODEX_HOME`，则写入该目录下的 `config.toml`）中的 `[mcp_servers.mcp-memory-service]` 表，shell 展开 `$HOME` 后保存为绝对路径。已有同名注册（包括 HTTP 注册）时，整张表会被替换，原有的 `url` 等字段一并移除。迁移时将 `MCP_MEMORY_SQLITE_PATH` 指向原有数据库。首次安装时，Linux 默认路径为 `~/.local/share/mcp-memory/sqlite_vec.db`，其他平台可省略该变量以使用默认路径。

Codex 会以 `memory server` 启动 stdio 子进程。MCP Memory Service 13.2.2 的 `mcp-memory-server` 入口启动的是 Streamable HTTP。启动超时 `startup_timeout_sec` 默认 30 秒，服务实测约 2.5 秒完成初始化，无需设置。 [Codex MCP 配置文档](https://developers.openai.com/codex/mcp)

### 验证

```sh
codex mcp get mcp-memory-service
```

确认输出显示 `enabled: true` 和 `transport: stdio`。重启 Codex，用 `/mcp` 确认能发现记忆工具，再调用 `memory_health` 检查数据库连接。

## 配置 DSH 的 stdio MCP

DSH（DeepSeek Harness）用内置的 `@deepseek-ai/dsh-mcp-client` 连接 MCP 服务器。服务器写在 profile 的 patch 层 `$DSH_HOME/profiles/<profile>/cordis.patch.yml` 中（`$DSH_HOME` 默认为 `~/.dsh`）：该文件是一个顶层 YAML 数组，保留已有条目，向其中追加一条 `insert` 条目。与上文 Claude/Codex 一样用 `memory server` 的 stdio 形态，并复用同一组 env，从而共享同一个数据库和嵌入模型。

> 上游仓库 `dsh/README.md` 给的是 `streamable-http`（需先常驻 `memory server --http`）；本 Skill 统一改用 stdio，与 Claude/Codex 保持一致、无需常驻服务。stdio 还会多暴露 `memory_ingest`、`memory_harvest` 等仅本地工具（13.2.2 实测共 29 个工具）。

先检查是否已有同名注册（包括按上游配置的 HTTP 条目，其 `id` 同样是 `memory-mcp`）：

```sh
grep -sn 'memory-mcp\|serverName: memory' "${DSH_HOME:-$HOME/.dsh}"/cordis.patch.yml "${DSH_HOME:-$HOME/.dsh}"/profiles/*/cordis.patch.yml
```

已有条目时原地替换，不要再追加：两条 `serverName` 相同的条目会让后加载的一条在加载时报错。同一条目也不要同时写在 profile 级和 home 级两层。

将以下条目追加到 `$DSH_HOME/profiles/<profile>/cordis.patch.yml`（`<profile>` 例如 `web`；仅对该 profile 生效，写到 `$DSH_HOME/cordis.patch.yml` 则对所有 profile 生效）：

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
          MCP_MEMORY_SQLITE_PATH: !!js process.env.HOME + '/.local/share/mcp-memory/sqlite_vec.db'
          MCP_MEMORY_SQLITE_PRAGMAS: "journal_mode=WAL,busy_timeout=15000,cache_size=20000"
          MCP_EMBEDDING_MODEL: paraphrase-multilingual-MiniLM-L12-v2
        startupTimeoutMs: 60000
        toolCallTimeoutMs: 120000
```

要点：

- `command` 必须是 `memory` 的绝对路径（`uv tool dir --bin` 下的 `memory`，Windows 为 `memory.exe`）：DSH 从桌面/GUI 或 systemd 启动时不读 shell 配置文件，`~/.local/bin` 未必在 `PATH` 中。DSH 不展开 `$HOME` 和 `~`，因此用 `!!js` 表达式在加载时拼出绝对路径；也可以直接写成展开后的绝对路径。`uv tool dir --bin` 不是 `~/.local/bin` 时，按实际输出修改。
- env 与 Claude/Codex 完全一致，`MCP_MEMORY_SQLITE_PATH` 指向同一个 `sqlite_vec.db`，三端共享记忆；共享库的所有客户端须用相同的 `MCP_EMBEDDING_MODEL`。DSH 的 stdio 桥接在启动子进程前会剥离名称匹配 `KEY|PASSWORD|SECRET|TOKEN`（不区分大小写）的变量和所有 `DSH_*` 变量，其余继承；本组变量都不含这些关键字。若上游功能还需要密钥，放进这条 `config.env`（可用 `!!js process.env.<NAME>` 引用），不要写死。
- `startupTimeoutMs` 默认不设上限；设为 60 秒可防止启动挂起，同时给加载 ONNX 模型留出余量。DSH 的 stdio 协商会先启动一个临时探测进程，再启动正式进程，因此每次启动会加载两次模型。`toolCallTimeoutMs` 默认 60 秒，覆盖单次工具调用。
- 未设置 `failOnStartupError`（默认 `false`，上游示例为 `true`）：memory 服务启动失败时 DSH 仍正常启动，只是不出现 `mcp__memory__*` 工具，并记录一条错误。
- 可选静音：服务启动时会把 `WARNING ... Transformers not available`（可选 quality 重排器缺 `transformers`/`torch`）打到 stderr，DSH 会透传到启动日志，不影响核心检索（走 onnxruntime）；在 `env` 加 `LOG_LEVEL: ERROR` 可静音（会同时隐藏该服务的其它 WARNING）。

### 验证

1. 合成配置确认条目已加载且只有一条（不启动服务；`!!js` 表达式在此原样显示，启动时才求值）：

   ```sh
   dsh --profile web --dump-config | grep -A20 'id: memory-mcp'
   ```

2. 重启 DSH 宿主后新建会话，工具以 `mcp__memory__<tool>` 出现，例如 `mcp__memory__memory_health`；调用它确认返回 `backend` 为 `sqlite-vec`、`embedding_model` 为 `paraphrase-multilingual-MiniLM-L12-v2`。

3. 回滚：从 `cordis.patch.yml` 删除该 `- insert` 条目并重启即可；改动前建议先备份该文件。
