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

## 配置 Codex 的 stdio MCP

在 `~/.codex/config.toml`（若设置了 `CODEX_HOME`，则使用该目录下的 `config.toml`）中添加或更新同名表。已有同名 HTTP 注册时，移除原表的 `url` 和 HTTP 专用字段。以下是已验证的 Linux 配置。迁移时将 `MCP_MEMORY_SQLITE_PATH` 指向原有数据库。首次安装时，Linux 默认路径为 `~/.local/share/mcp-memory/sqlite_vec.db`，其他平台可省略该变量以使用默认路径。

```toml
[mcp_servers.mcp-memory-service]
command = "/home/linro/.local/bin/memory"
args = ["server"]
startup_timeout_sec = 30

[mcp_servers.mcp-memory-service.env]
MCP_MEMORY_STORAGE_BACKEND = "sqlite_vec"
MCP_MEMORY_SQLITE_PATH = "/home/linro/.local/share/mcp-memory/sqlite_vec.db"
MCP_MEMORY_SQLITE_PRAGMAS = "busy_timeout=15000,cache_size=20000"
```

把示例中的绝对路径换成目标机器的路径。Codex 会以 `memory server` 启动 stdio 子进程。MCP Memory Service 13.2.2 的 `mcp-memory-server` 入口启动的是 Streamable HTTP。 [Codex MCP 配置文档](https://developers.openai.com/codex/mcp)

### 验证

```sh
codex mcp get mcp-memory-service
```

确认输出显示 `enabled: true` 和 `transport: stdio`。重启 Codex，用 `/mcp` 确认能发现记忆工具，再调用 `memory_health` 检查数据库连接。
