---
name: install-dsh-plugins
description: 为当前 DSH profile（<profile>）安装、重装或更新插件：判断每个包该走哪条安装路径（registry / 本地 clone / 离线包 / 固定 URL），执行安装，然后验证并重启宿主。
metadata:
  version: "3.0"
---

# 安装或更新 DSH 插件

对象是**目标 profile**（`<profile>`），目录 `<DSH_HOME>/profiles/<profile>`
（默认 `~/.dsh/profiles/<profile>`）。本 skill 干到「浏览器/终端里真能用」为止，
`dsh plugin add` 成功只算装上了。

profile 名**不是固定的**：`web`、`desktop`、`dsh-tui`、`headless` 都可能，本文所有
`<profile>` 一律按目标 profile 展开，任何命令都别写死某一个名字。

- **第一节 提前约定和背景知识** —— 装法怎么判断、脚本怎么跑、装完怎么验、重启怎么不
  打断自己、connector 的凭据从哪来。动手前先读这一节。
- **第二节 插件清单** —— 这台机器要装哪些插件、各自走哪条安装路径、哪些只适合
  `web` / `desktop` profile。
- **第三节 安装细节** —— 一个插件一个子章节，写它的安装流程、验证点和已知坑。

## 一、提前约定和背景知识

### 1.1 三条不变量

1. **只通过 `dsh plugin ...` 装**（它转发给 profile 里的 pnpm）。不要手改
   `package.json`、`pnpm-lock.yaml` 或 profile 的 `cordis.patch.yml`。
2. **不走 registry 的东西放 profile 的 `plugins/` 下**，规格写成相对 profile 的路径。
3. **装完必须重启宿主**；客户端插件还要硬刷新浏览器。装成功 ≠ 能用。

本文只写判断方法和**会变的值的查询方式**——版本号、引擎区间、release 地址、客户端
凭据位置都随上游升级而变，别背值，现查。

### 1.2 profile 布局与本地路径约定

```
<DSH_HOME>/profiles/<profile>/
├── package.json            # dsh plugin add 写的依赖声明
├── pnpm-lock.yaml          # 与 node_modules 同属一套安装状态
├── pnpm-workspace.yaml     # 只改其中的 minimumReleaseAgeExclude 块
├── cordis.patch.yml        # loader 的 patch 叠加；有自己的挂载规则，别手加 mount 行
├── node_modules/
└── plugins/                # 不走 registry 的本地件
    ├── <name>/             # link: 的源码 clone
    └── <pkg>-<version>.tgz # file: 的离线包
```

不要散落到 `~/plugins/`、`<DSH_HOME>/plugins/` 或 profile 的 `vendor/`：本地依赖和
profile 的 `node_modules`、`pnpm-lock.yaml` 属于同一套安装状态，`link:` / `file:`
规格也写成相对 profile 的 `plugins/...`，整个 profile 目录才可整体搬走。

多 profile 各维护自己的 `plugins/`；不要用跨 profile 的相对路径共享。

路径与命令按平台不同。本文命令默认 POSIX shell（bash / zsh），Windows 原生用 PowerShell
对应写法，或者直接开 Git Bash 跑：

| 事情 | Linux | macOS | Windows |
| --- | --- | --- | --- |
| profile 目录 | `~/.dsh/profiles/<profile>` | 同 Linux | `%USERPROFILE%\.dsh\profiles\<profile>` |
| 路径分隔 | `/` | `/` | `\`（写 `link:` / `file:` 规格时脚本会归一化成正斜杠） |
| 校验和清单 | `sha256sum -c F` | `shasum -a 256 -c F` | `Get-FileHash -Algorithm SHA256`（Git Bash 里有 `sha256sum`） |
| 重启宿主 | 守护进程托管 / 前台直接启动（1.8） | 同 Linux | 同 Linux |

### 1.3 清单里的占位符

`plugins.json` 的 spec 支持四个占位符，由脚本按**目标 profile** 展开：

| 占位符 | 展开结果 |
| --- | --- |
| `${HOME}` | 用户主目录 |
| `${DSH_HOME}` | DSH 主目录（默认 `~/.dsh`） |
| `${PROFILE}` | 目标 profile 名 |
| `${PROFILE_DIR}` | 目标 profile 目录 |

所以清单本身不绑定某个 profile：同一份清单可以装到 `web`、`desktop`、`dsh-tui`、`headless`
中的任何一个——只是 `dsh-tui` / `headless` 要先按 2.3 剔除那 5 个面板型插件。

### 1.4 先判断这个包该走哪条安装路径

| 包的状态 | 规格形态 | 要做的额外动作 |
| --- | --- | --- |
| npm registry 上有，跟随最新兼容版 | `latest` | 无 |
| npm 上有，但版本必须钉（与宿主线耦合，或上游停更在旧包） | `pkg@x.y.z` 精确版本 | 查宿主版本 → 查插件版本约束 → 手装 |
| npm 上**没有**，只有 git 仓库 | `link:<abs path>` | clone 到 `plugins/`，判断要不要构建 |
| 上游只发 Release 资产（tgz） | `file:<abs path>`（先下载）或直接传 tgz 的 https URL | 下载 + 校验 + 锁版本号 |
| 名字和 install 命令对不上（`add X` 报 404） | —— | 这个项目不在 npm 上，去它 README 找真正的发布渠道 |

三条现查命令，把「版本」这类会变的信息交给它们：

```bash
# 1) 在不在 npm 上、最新版是什么（E404 = 不在，走 clone 或 Release）
npm view <pkg> version engines peerDependencies

# 2) 上游最新 Release 的 tag 与资产地址（不在 npm 上的包都从这里拿）
curl -sL https://api.github.com/repos/<owner>/<repo>/releases/latest \
  | grep -E '"(tag_name|browser_download_url)"'

# 3) clone 下来先看要不要构建：有没有提交 lib/、有没有 build 脚本
git ls-files lib | wc -l; node -p "Object.keys(require('./package.json').scripts || {})"
```

以上是 POSIX shell 写法。Windows 原生没有 `grep` / `sha256sum`：换 Git Bash，或改用
PowerShell 的 `Select-String`、`Get-FileHash`。

第四条路常被忽略：**插件自己的 `package.json` 可能就带着发布渠道**。带
`dsh.install`（`preferred` / `tarball` / `git`）的包（如 `dsh-purge-community`）
直接照抄那里的 URL 和版本，不用猜仓库结构：

```bash
node -p "JSON.stringify(require('<pkg>/package.json').dsh?.install, null, 1)"
```

版本必须钉时的判断顺序（不要背表，现查）：先看插件 `package.json` 的 `engines.dsh`
（有就是硬约束）；没有的话看它对 `@deepseek-ai/dsh-*` 的 `peerDependencies`
区间——宿主的 peer 检查按这些区间裁决，装错会被直接拒。装上去仍报版本不满足，就往下
试一个 minor（0.x 的 caret 跨不了 minor，一个 minor 就是一条宿主线）。

### 1.5 清单文件与说明文件

`plugins.json` 是脚本消费的机器可读清单（`--manifest`）；本文第一/二/三节是这份清单的
说明。改插件集合时改 `plugins.json`，再同步本文第二、三节，两边插件名单保持一致。自查：

```bash
# 逐个 profile 比对，不假设当前是哪一个（DSH_HOME 不同就改 root）
node -e '
const fs = require("fs"), os = require("os"), path = require("path");
const want = require("<skill-dir>/plugins.json").plugins.map((p) => p.name);
const root = path.join(process.env.DSH_HOME || path.join(os.homedir(), ".dsh"), "profiles");
for (const name of fs.readdirSync(root)) {
  const f = path.join(root, name, "package.json");
  if (!fs.existsSync(f)) continue;
  const have = Object.keys(require(f).dependencies || {});
  console.log("[" + name + "] 清单有、实装没有:", want.filter((n) => !have.includes(n)).join(" ") || "(none)");
  console.log("[" + name + "] 实装有、清单没有:", have.filter((n) => !want.includes(n)).join(" ") || "(none)");
}'
```

对 `dsh-tui` / `headless` 来说，「清单有、实装没有」里出现 2.3 那 5 个面板型插件是正常的。
注意 `dsh plugin --profile <p> ls` 只列已装包，不认清单，别拿它当一致性判据。

### 1.6 运行脚本

```bash
# 只出计划（默认 dry-run）：列出插件、目标 profile、排除块改动、将执行的命令
node "<skill-dir>/scripts/install-dsh-plugins.mjs"

# 按清单装到当前 profile
node "<skill-dir>/scripts/install-dsh-plugins.mjs" --manifest "<skill-dir>/plugins.json" --apply

# 不指定清单：把当前 profile 已装的插件同步到另一个 profile
node "<skill-dir>/scripts/install-dsh-plugins.mjs" --profile <target> --apply
```

| 选项 | 含义 |
| --- | --- |
| `--source <name>` | 读取插件列表的源 profile，默认当前 profile |
| `--manifest <file>` | 从 JSON 清单取插件列表，而不是从 profile |
| `--profile <name>` | 目标 profile，可重复或逗号分隔 |
| `--apply` | 真的执行；不加只打印计划 |
| `--no-age-exclude` | 不改 `minimumReleaseAgeExclude`，本次安装仍传 `--config.minimumReleaseAge=0` |
| `--help` | 用法 |

不带 `--profile` 时目标就是当前 profile，推断顺序：`DSH_PROFILE` →
`DSH_PROFILE_DIR` 的目录名 → 父进程链里的 `dsh --profile <name>`。推断不到就显式传。

脚本行为要点：**registry 包统一按最新兼容版装**（内部用 `@latest` 加
`--config.minimumReleaseAge=0`，让「刚发布的版本装不上」不成为变量），`link:` /
`file:` / `npm:` / URL 规格原样转发、绝不写进 `minimumReleaseAgeExclude`；
`minimumReleaseAgeExclude` 里的条目一律归一化成**裸包名**。所以**要钉死某个版本就别
走脚本**——直接 `dsh plugin add <pkg>@<version>`，或者改清单后自行手装并确认。

### 1.7 装完怎么验证

```bash
dsh plugin --profile <profile> ls                     # 列表里有它，link: 的显示为链接
dsh --profile <profile> --dump-config \
  | grep -A6 "id: <loader entry id>"                  # 真进了 loader，就看到完整配置行
```

判断依据，按可靠性排序：

1. **`--dump-config` 里有条目行** —— 最硬的证据。前缀是 loader 条目 id，不一定等于
   包名；上下文别只给两三行，期望的配置字段常常排得更靠后。
2. **插件自己声明为无鉴权的路由**（多是 `/plugins/<entry id>/...`）能 curl 到 JSON。
3. **浏览器里卡片/面板出现且状态正常** —— 客户端插件的唯一终审。

**401 / 403 不代表没装**：`/api/*`、`/sidebar/api/*`、`/session-manager/api/*` 一类
路由要浏览器登录 cookie，loopback 上裸 curl 拿不到。别拿它当加载失败的判据。

### 1.8 重启宿主（在 agent 会话里要分离执行）

宿主进程就是当前 agent 的父进程，在同一个进程树里重启会把工具调用打断
（`Error: tool call aborted`）。所以先分清它是**怎么起来的**：

- **守护进程托管的**：交给服务管理器自己 restart，别去 kill 进程；
- **前台直接启动的**（`dsh --profile <profile> --host … --port …`）：先结束旧进程，再按原
  参数拉起来。

判断只看父进程链：

```bash
ps -o pid=,ppid=,cmd= -p <host-pid>     # 父进程是服务管理器 → 守护进程；是当前 shell / agent → 前台
```

两种方式都必须**把重启动作甩到独立进程里做**，不要在 agent 自己的进程树里原地重启；同端口
别起第二个实例，会 `EADDRINUSE`。重启后自检 `http://127.0.0.1:<port>/`。

`link:` 插件改代码后要重新构建并重启（新增/替换的 JS 模块不会热加载）；只改客户端
bundle 时，**硬刷新浏览器**（Ctrl/Cmd+Shift+R）即可，客户端 bundle 不会自动重载。

### 1.9 WSL 下读 Windows 客户端的凭据（维度一插件的共用背景）

第二节维度一的插件（`dsh-connect-*`、`dsh-codearts`、`dsh-scnet-connect`）读的是**桌面客户端
建好的凭据文件**。`dsh plugin add` 成功只代表「装上了」；凭据路径不对，卡片只会显示
「未登录」，且**不会**报安装错误。

这一节只针对**一种组合**：Linux 跑在 WSL 里、agent 客户端装在 Windows 上。

- 原生 Windows：插件读的就是本进程的 `%USERPROFILE%`，一般装上就有登录态；
- macOS：走 `~/Library/Application Support/...` 下客户端自己的目录；
- 普通 Linux：走 `~/.config/...` 之类，和客户端同机时也是装上即用。

只有 WSL 是两套文件系统拼在一起、`$HOME` 指到 Linux 侧，才需要下面这些额外配置。

通用判断法：

```bash
WINHOME="$(wslpath "$(cmd.exe /c echo %USERPROFILE% 2>/dev/null | tr -d '\r')")"
```

**凭据位置、文件名和环境变量名会随客户端与插件升级而变**——不要在 skill 里记具体值，
按当前装上的那一版现查：插件的 README / `docs/` 是权威说明，需要时用
`grep -rhoE "env\.[A-Z_]+" <pkg>/lib` 列出它读的环境变量。

- 插件默认按 `$HOME` 找，而 WSL 的 `$HOME` 不是 Windows 用户目录 → 用插件支持的
  环境变量把根目录**显式钉住**；变量名以插件 README 为准。钉完要确认它真的进了服务进程：
  Linux 读 `/proc/<pid>/environ`、macOS 用 `ps eww -p <pid>`、Windows 用
  `(Get-Process -Id <pid>).StartInfo` 不可靠，改用 wrapper 启动时打印一行。
- 这些 export 要放在**真正启动 dsh 的环境**里（unit 的 EnvironmentFile、wrapper 或
  登录 shell），只放在跑安装脚本的 shell 里没用。
- **不要把 Windows 文件复制到 Linux home**：会过期；某些插件的加密字段还需要
  Windows 侧可执行文件才能解。让插件直接读实时 `/mnt/c/...` 路径。
- 客户端若用**命名管道 / IPC broker** 提供凭据，WSL 一律不可达——插件回落到读文件
  是设计好的降级路径，不是故障。回落到文件要求该目录**可写**（自续期要写回），
  动手前 `test -w <dir>` 确认。
- 包若在 `package.json` 里声明 `os: ["win32"]`，它多半也硬编码了 C: 盘路径：非 win32
  时直接返回「未登录」，且不报错。这类包装进 WSL profile 仍可用，前提是把
  `/mnt/c/...` 那个实时目录喂给它的 configRoot 覆盖项；`dsh plugin add` 不会因 os
  不匹配而拒绝。
- 只有一侧区域目录存在（如只有 `cn` 没有 `en`）时，另一侧路由永远未登录，属于正常。
- 更新前后各验证一次：文件可读 → 重启 → 发一条真实请求。文件存在只是必要条件。

### 1.10 通用坑

插件各自特有的坑写在该插件的第三节子章节里；下表只放与具体插件无关的。

| 现象 | 判断与处理 |
| --- | --- |
| `ERR_PNPM_MINIMUM_RELEASE_AGE_VIOLATION` / 报 `minimum release age` | 目标版本发布不足门槛时长。用本 skill 脚本（会写 `minimumReleaseAgeExclude` 并传 `--config.minimumReleaseAge=0`），或等够时长 |
| `ERR_PNPM_IGNORED_BUILDS` | pnpm 拦了依赖的安装脚本：把该包加进 profile `pnpm-workspace.yaml` 的 `allowBuilds`（需用户批准）再重跑，或 `pnpm approve-builds` |
| 装完/改完界面没变 | 客户端 bundle 不自动重载：硬刷新浏览器；新增服务端 JS 模块还要重启宿主 |
| 插件装了、路由也在，但 curl 一直 401/403 | 那些路由要浏览器 cookie（见 1.7）。用 `--dump-config` 和浏览器实际行为判断 |
| 日志刷 `[plugin] patch: entry "…" not found` | 宿主换了锚点名，插件侧锚点漂移。一般无害，多数插件提供 diagnose/reanchor；不影响其它插件 |
| `duplicate loader entry id` / `duplicate prefix route` | 同一 entry id 被挂两次（profile patch 又手加了一条）。插件的 patch 已经 insert 过，别再手加 |
| 报 `configured web provider "X" is not registered` | 提供该 provider 的插件被停用/卸载，但 profile patch 里还留着 `- id: web` 的 provider 行。删掉那两行，或用插件自带的 restore/clean 命令 |
| `link:` 装上了但宿主报模块缺失 / 卡片不出 | clone 没构建，或构建前就 add 了。进 clone `pnpm install && pnpm build`，确认 `lib/` 有产物，重启 |
| `link:` 插件更新后丢失 | 链接目标被移动/删了。用 `add <pkg>@link:<path>` 手动恢复 |
| 安装时整批中止在某一个包 | 临时从清单里摘掉它，其余照装，单独处理这个 |
| 宿主启动即崩，报 `required plugins did not activate` | profile 里混进了 `@deepseek-ai/dsh-*` 副本，静态 import 绑到了混搭版本。先按 3.7 的 `check-profile-host-tree` 脚本确认，再清理副本重装 |

### 1.11 约束

- **默认 dry-run**。只有用户明确要求安装/更新时才传 `--apply`；目标列表不明确时先
  把计划展示给用户。
- 只改 `pnpm-workspace.yaml` 里 `minimumReleaseAgeExclude` 块，保留注释和无关条目。
- 更新正在被使用的 profile 不影响已加载的进程，**重启后才生效**；依赖上下文压缩的
  会话里更新对应插件要预期重启。
- 要钉死版本时别走脚本（脚本会把 registry 包推到最新兼容版），直接
  `dsh plugin add <pkg>@<version>`。
- 第二节的三个维度都要先满足：维度一（免费积分插件）装完必须配凭据（1.9 / 2.2）；
  维度二的 5 个面板型插件**不要装进 `dsh-tui`**（2.3）；维度三的 `dsh-bash-native`
  只在 Windows 装（2.4）。
- 以下属于 profile 基础设施，不按插件处理：`@deepseek-ai/dsh-base`、
  `@deepseek-ai/dsh-web-app`、`@deepseek-harness-tui/dsh-tui`、
  `dsh-working-activity`（TUI patch 会自动插入它，单独添加可能重复 bundle 行）。

## 二、插件清单

清单里 16 个插件按**三个维度**划分。维度之间正交，一个插件可以同时命中多个；每命中一个
维度，就多一条必须先满足的规则。

### 2.1 三个维度

| 维度 | 判据 | 命中者 | 命中后的规则 |
| --- | --- | --- | --- |
| 一、免费积分 | 靠 agent 平台客户端的凭据 / token 直接吃平台积分与模型 | 7 个（2.2） | 必须先配好凭据；WSL 下要额外钉路径（1.9） |
| 二、profile 适配 | 产出只有 web 前端面板 | 5 个（2.3） | 只装 `web` / `desktop`，**不装 `dsh-tui`** |
| 三、OS 适配 | 只能在某个操作系统上跑 | 1 个（2.4） | 其它系统**不装** |

三个维度都没命中的有 3 个：`@liustack/modlens`、`billion-context`、`dsh-free-search`
（普通 registry / `link:` 包，装法见 3.9 / 3.10 / 3.12）。

### 2.2 维度一：免费积分插件（凭据型）

这 7 个插件让 DSH 直接使用对应 agent 平台里的**积分和模型**：它们不要求单独申请 API key，
而是复用桌面客户端的凭据 / token / credentials 去调用平台上的模型——登录态、积分和订阅
额度都算在那份凭据里，凭据失效或找不到，插件就没有可用的模型。

| 插件 | 对接的 agent 平台 | loader 条目 id | 安装细节 |
| --- | --- | --- | --- |
| `@dmh2002/dsh-connect-qoder` | Qoder | `dsh-connect-qoder` | 3.1 |
| `dsh-connect-trae` | Trae | `dsh-connect-trae` | 3.2 |
| `dsh-connect-workbuddy` | WorkBuddy | `dsh-connect-workbuddy` | 3.3 |
| `dsh-connect-minimaxcode` | MiniMax Code | `llm-minimaxcode` | 3.4 |
| `dsh-connect-loomy` | Loomy | `dsh-connect-loomy` | 3.5 |
| `dsh-codearts` | CodeArts | `llm-codearts` | 3.8 |
| `dsh-scnet-connect` | SCNet | `scnet-connect` | 3.14 |

**WSL 是这一维度的主要坑**：dsh 和当前 profile 装在 WSL 的 Linux 里，agent 客户端却装在
Windows 里——两边 `$HOME` 不是一回事，插件默认去 Linux 的 `$HOME` 找凭据，找不到就只
显示「未登录」，且**安装阶段不报错**。所以这类插件装完必须额外配置（通用方法见 1.9，逐
插件见 3.x）：用插件支持的环境变量把凭据根目录**显式钉到** `/mnt/c/...` 的实时目录，并且
把 export 放进**真正启动 dsh 的那个环境**（守护进程的 unit 文件、前台启动的 wrapper 或
登录 shell），不是跑安装脚本的 shell。

两条跨插件前提：
- 凭据只能读实时路径，**不要复制到 Linux `$HOME`**（会过期；部分加密字段还要 Windows 侧
  可执行文件才能解）。
- `dsh-codearts` 与 `billion-context` 共存时还有一条签名链路要配（现象见 3.8，配置见
  3.10），与凭据无关，但同样会让模型 400。

### 2.3 维度二：profile 适配（只装 `web` / `desktop`）

这 5 个是**面板型插件**，主功能就是 web 前端上的视图（侧边栏、页面、设置项）。`dsh-tui`
是终端渲染器，不加载 web client bundle，也没有它们 inject 的那些 UI slot：

`dsh-better-sidebar`、`dsh-context`、`dsh-session-manager`、`dsh-model-master`、
`dsh-purge-community`

| 插件 | 它 inject / 挂载的东西 | 为什么 `dsh-tui` 里没有意义 |
| --- | --- | --- |
| `dsh-better-sidebar` | `dsh-client-ui-*`、`dsh-host-webserver`、`dsh-client-ui-sidebar-right` | 自绘右栏 + 底部工作台，全是 web 组件；`sidebar_open` 工具打开的也是 web 侧边栏 |
| `dsh-context` | `dsh-client-ui-primitives`、`dsh-client-ui-sidebar-right` | Context 页是 web 页面，TUI 没有对应视图 |
| `dsh-session-manager` | `dsh-client-ui-slots` | 会话管理面板走 UI slot |
| `dsh-model-master` | 自带 `client.js`（platform web） | 模型配置面板是 web 前端 |
| `dsh-purge-community` | `dsh-client-runtime`、`dsh-client-ui-settings`、`dsh-client-ui-sidebar-right` | 社区页 / 设置页都在 web 前端；服务端工具能用，但主界面在 TUI 不存在 |

判断方法（不要背表，装之前现查一条就够）：

```bash
cd "${DSH_HOME:-$HOME/.dsh}/profiles/<profile>/node_modules/<pkg>"
node -p "require('./package.json').dsh?.client?.platform"                      # "web" = 只有 web 前端产物
node -p "JSON.stringify(require('./package.json').dsh?.client?.inject ?? [])"  # 挂了哪些 UI slot
```

判据是「**这个包的产出是不是只有面板**」：只有面板的，装进 TUI 只会多一份服务端死重量 +
一条没有承载点的 loader 条目，还可能因为 patch 行依赖 web 侧路由（`/sidebar/api/*` 之类）
多一层无效挂载要排查。单看 `platform` 字段不够：维度一里多数插件也声明
`platform: "web"`（UI 是附属物，价值在服务端——注册 LLM provider、工具、模型路由）。

推论：脚本没有按 profile 名过滤条目的开关，所以**往 `dsh-tui` profile 同步时要显式剔除
这五个**，别直接 `--profile tui --apply` 整份清单照装。`headless` profile 同样不加载
web client bundle，按同一原则处理。

### 2.4 维度三：OS 适配（只装 Windows）

| 插件 | 声明 | 规则 |
| --- | --- | --- |
| `dsh-bash-native` | `os: ["windows"]` | 只在 Windows 装；Linux / macOS **不装** |

- 清单里靠 `os: ["windows"]` 让脚本自动 `skip` 其它平台，这是设计行为，不是失败。
- 非 Windows 上手工装没有意义（它提供的是 Windows native shell 通路），还白占一条 loader
  条目。
- 反例：`dsh-connect-loomy`（3.5）虽然也声明 `os: ["win32"]`，但它属于维度一——WSL 里
  喂好 configRoot 就能用，所以**不按这一维度排除**。

### 2.5 全量一览（带三个维度）

顺序即安装顺序，与 `plugins.json` 一致。**聚合 / 面板型包排在消费它们的插件之前**——插件
自带的 patch 行只能看到它前面的条目。

| 插件 | 维度一 免费积分 | 维度二 profile | 维度三 OS | 装法 |
| --- | --- | --- | --- | --- |
| `@dmh2002/dsh-connect-qoder` | ✓ Qoder | — | — | registry `latest` |
| `dsh-connect-trae` | ✓ Trae | — | — | registry `latest` |
| `dsh-connect-workbuddy` | ✓ WorkBuddy | — | — | registry `latest` |
| `dsh-connect-minimaxcode` | ✓ MiniMax Code | — | — | registry `latest` |
| `dsh-connect-loomy` | ✓ Loomy | — | —（声明 win32，WSL 可用） | `file:` 离线 tgz |
| `dsh-better-sidebar` | — | 仅 web / desktop | — | registry `latest` |
| `dsh-context` | — | 仅 web / desktop | — | registry `latest` |
| `dsh-bash-native` | — | — | 仅 Windows | registry `latest`（其它平台 skip） |
| `dsh-codearts` | ✓ CodeArts | — | — | registry `latest` |
| `@liustack/modlens` | — | — | — | registry `latest` |
| `billion-context` | — | — | — | registry `latest` |
| `dsh-free-search` | — | — | — | `link:` 本地 clone |
| `dsh-model-master` | — | 仅 web / desktop | — | registry `latest` |
| `dsh-scnet-connect` | ✓ SCNet | — | — | registry `latest` |
| `dsh-session-manager` | — | 仅 web / desktop | — | registry `latest` |
| `dsh-purge-community` | — | 仅 web / desktop | — | 固定 URL tgz |

### 2.6 与本机实装的差异

- `dsh-bash-native` 在非 Windows 的机器上不会装：清单里的 `os: ["windows"]` 会让脚本
  `skip` 它（见 2.4）。
- `dsh-purge-community` 的清单规格是**安装当时的快照** `v1.7.24`，本机 `web` profile 里实装
  的是 `1.7.25`。下次 `--apply` 会把它退回 1.7.24；要对齐就改清单里的 tag 与文件名（两处都
  要改）再 `--apply`。清单不跟随上游，升级值按 1.4 的命令现查。
- `dsh-rtk-workbench` 实装在 `web` profile 里，但**不在清单中**：要么按 1.4 定好装法补进
  `plugins.json`（并补第三节子章节），要么把它从 profile 摘掉。别留「清单说不清它从哪
  来」的状态。

## 三、安装细节

每个子章节按「形态 → 安装 → 注意 → 验证」写。通用命令（验证、重启）见第一节，通用坑
见 1.10。按第二节的维度索引：

- **维度一（免费积分）**：3.1–3.5、3.8、3.14——凭据背景见 1.9，WSL 下每个都有额外配置。
- **维度二（只装 web / desktop）**：3.7、3.11、3.13、3.15、3.16。
- **维度三（只装 Windows）**：3.6。
- 三个维度都没命中：3.9、3.10、3.12。

### 3.1 `@dmh2002/dsh-connect-qoder`

- **形态**：registry 包，`engines.node` 要求 `^22.19.0 || >=24.0.0`，注册
  `dsh-connect-qoder` 条目，带 `dsh-connect-qoder` 命令行（`lib/bin.js`）。
- **安装**：`dsh plugin --profile <profile> add @dmh2002/dsh-connect-qoder@latest`
- **注意**：凭据来自 Windows 桌面客户端；卡片「未登录」先查凭据（1.9），不要先怀疑
  安装。命令行可以单独跑，用来确认客户端那边的登录态。
- **验证**：`--dump-config` 里有 `- id: dsh-connect-qoder`；真实发一条请求。

### 3.2 `dsh-connect-trae`

- **形态**：registry 包，`engines.node` 同上，注册 `dsh-connect-trae`，**无 bin**。
- **安装**：`dsh plugin --profile <profile> add dsh-connect-trae@latest`
- **注意**：凭据见 1.9。这类 connector 升级频繁、凭据文件名会随版本变，出问题先读当前
  装上的那一版 README，不要照旧记忆猜路径。
- **验证**：`- id: dsh-connect-trae` 在 `--dump-config` 里；发一条请求。

### 3.3 `dsh-connect-workbuddy`

- **形态**：registry 包，`engines.node` 同上，注册 `dsh-connect-workbuddy`，带 bin。
- **安装**：`dsh plugin --profile <profile> add dsh-connect-workbuddy@latest`
- **注意**：同 3.1 的凭据前提；Windows 侧客户端未登录时安装阶段不报错。
- **验证**：条目存在 + 真发一条请求。

### 3.4 `dsh-connect-minimaxcode`

- **形态**：registry 包，多一条 `engines.dsh`（`>=0.1.6-alpha.2 <0.3.0-0`），注册的是
  **LLM provider** `llm-minimaxcode`，不是面板。
- **安装**：`dsh plugin --profile <profile> add dsh-connect-minimaxcode@latest`
- **注意**：provider 的条目 id 与包名不同（`llm-minimaxcode`），拿包名去
  `--dump-config` 里 grep 可能什么都找不到。
- **验证**：`- id: llm-minimaxcode` 在 `--dump-config` 里；模型列表里能选到并发一条。

### 3.5 `dsh-connect-loomy`

- **形态**：只在 GitHub Release 发 tgz（npm 上没有），`os: ["win32"]`，注册
  `dsh-connect-loomy`；带 `dsh-connect-loomy-probe` / `dsh-connect-loomy-doctor` 两个
  诊断命令。
- **安装**（离线 tgz 路径，地址用 1.4 的命令 2 取）：

```bash
PROFILE_DIR="${DSH_HOME:-$HOME/.dsh}/profiles/<profile>"
mkdir -p "$PROFILE_DIR/plugins"
curl -fL <tgz-url> -o "$PROFILE_DIR/plugins/dsh-connect-loomy-<version>.tgz"
curl -fL <SHA256SUMS-url> -o "$PROFILE_DIR/plugins/SHA256SUMS"
# 校验：清单里的文件名就是 <pkg>-<version>.tgz，所以要在 plugins/ 里比对（按平台选一条）
( cd "$PROFILE_DIR/plugins" && sha256sum -c SHA256SUMS --ignore-missing )      # Linux
( cd "$PROFILE_DIR/plugins" && shasum -a 256 -c SHA256SUMS --ignore-missing )  # macOS
# Windows: Get-FileHash .\dsh-connect-loomy-<version>.tgz -Algorithm SHA256，与清单逐字比对
dsh plugin --profile <profile> add "$PROFILE_DIR/plugins/dsh-connect-loomy-<version>.tgz"
```

- **注意**：
  - `os: ["win32"]` 让它在非 win32 时直接返回「未登录」且不报错。WSL 里要用，必须把
    实时目录喂给它的 configRoot 覆盖项（环境变量名按当前版本 README 现查；历史值是
    `DSH_LOOMY_CONFIG_ROOT`），值形如
    `/mnt/c/Users/Public/Loomy/<sha256(用户名)前 12 位>`。
  - 校验清单里的文件名就是 `<pkg>-<version>.tgz`，所以要在 `plugins/` 目录里比对。
  - 升级 = 换 tgz 文件名重新 add；旧 tgz 不会自动清理。
  - `dsh plugin add` 不会因 os 不匹配而拒绝——装得上不代表能出状态，别把「装成功」
    当验收。
- **验证**：`- id: dsh-connect-loomy`；跑一次 `dsh-connect-loomy-doctor`；再发一条请求。

### 3.6 `dsh-bash-native`

- **形态**：registry 包，清单里带 `os: ["windows"]`，只在 Windows 装。
- **安装**：`dsh plugin --profile <profile> add dsh-bash-native@latest`（仅 Windows）
- **注意**：清单驱动时其它平台会自动 `skip`，这是设计行为，不要为此改清单；非 Windows
  上手工装没有意义（它提供的是 native shell 通路）。
- **验证**：Windows 上 `--dump-config` 有对应条目；除 `tool-bash` 外出现 native shell
  相关工具。

### 3.7 `dsh-better-sidebar`

- **形态**：registry 包，**聚合型 UI 包**：自绘右栏 + 底部工作台，注册 `better-sidebar`
  条目，自带 `cordis.patch.yml` 做 insert；另有 `sidebar_open` 工具。
- **安装**：`dsh plugin --profile <profile> add dsh-better-sidebar@latest`
- **注意**：
  - `engines.dsh` 是硬约束，而且 stable / alpha **各有自己的 `latest`**：宿主在
    `0.2.2-rc.x` 线吃 stable，宿主升到 `0.2.3-alpha.x` 线就得改钉 alpha tag 的精确版本。
    换宿主线时按上游 README 的版本对照表现查，别让 `latest` 自己跑。
  - **聚合包要排在消费它的插件之前**（清单里已如此），否则它自带的 patch 看不到后面的
    条目。
  - 装前/装后跑一次宿主树检查，防「profile 自带 `@deepseek-ai/dsh-*` 副本」导致的混搭
    版本：`node <pkg>/scripts/check-profile-host-tree.mjs <profile-dir>`。
  - 页面出现两份侧边栏 = 双挂载：删掉 profile `cordis.patch.yml` 里遗留的手动 mount 行。
  - 设置值存在**它的 mount 行**（默认 entry id `better-sidebar`）上：换 entry id 等于换
    一套配置，老 `settings.yaml` 里的值只在首次启动迁移一次。
- **验证**：`- id: better-sidebar` 在 `--dump-config` 里；硬刷新后右栏与底部工作台都在，
  且只有一份。

### 3.8 `dsh-codearts`

- **形态**：registry 包，注册 `llm-codearts` provider（服务端为主，UI 是附属物）。
- **安装**：`dsh plugin --profile <profile> add dsh-codearts@latest`
- **注意**：
  - 收尾报 `ERR_PNPM_IGNORED_BUILDS` 时，按上游 `INSTALL.md` 在 profile 的
    `pnpm-workspace.yaml` 加 `allowBuilds`（`@google/genai`、`protobufjs` 置 `false`），
    再重跑。
  - 模型一请求就 400「本地代理 billion-context 拦下了这条签名请求…」——不是 codearts 装
    坏了，是 3.10 的重签/直通没配好。日志特征：`signed model request observed` 紧跟
    `← upstream 400`。
- **验证**：`- id: llm-codearts` 在 `--dump-config` 里；发一条真实模型请求能出 token。

### 3.9 `@liustack/modlens`

- **形态**：registry 包，`engines.node >=22.19`，注册 `modlens` 条目，带 `modlens`
  命令行；包内自带一个 skill（`skills/modlens`），装好后 skill 目录会出现指向
  `node_modules/@liustack/modlens/skills/modlens` 的链接。
- **安装**：`dsh plugin --profile <profile> add @liustack/modlens@latest`
- **注意**：它是视觉桥（让纯文本模型读图），需要配引擎。读图失败先
  `npx @liustack/modlens doctor` 看每个 provider 的具体失败原因，不要在 DSH 侧找。
- **验证**：`- id: modlens` 在 `--dump-config` 里；对一张真实图片跑一次读图。

### 3.10 `billion-context`

- **形态**：registry 包，注册 `bili-native` 与 `bili-compaction-gate` 两个条目；bundle
  补丁文件名是 `./dsh.bundle.patch.yml`（与多数插件的 `cordis.patch.yml` 不同，别按
  文件名猜）。
- **安装**：`dsh plugin --profile <profile> add billion-context@latest`。**装完必须写
  独立配置文件**（不是 profile 的 `cordis.patch.yml`）：

```bash
CFG="${BILI_CONFIG_FILE:-$HOME/.config/billion-context/billion-context.json}"
mkdir -p "$(dirname "$CFG")"
printf '{"providers":{},"resign":{"sdk-hmac-sha256":{"passthrough":true}}}\n' > "$CFG"
```

- **注意**：
  - 与 `dsh-codearts` 共存时，它靠重写请求体做压缩，而 `SDK-HMAC-SHA256` 的签名覆盖
    body；拿不到重签凭据就本地拒绝（模型 400）。上面的 `passthrough` 是「放弃压缩、让
    签名原样过去」；只有内置 scheme `sdk-hmac-sha256` 生效，其它 scheme 的
    `passthrough` 是 INERT。
  - 每次请求重读配置，保存即生效；拿不准就重启宿主。
  - 直通后这条链路**不做上下文压缩**。要压缩就走重签：
    `<DSH_HOME>/bin/codearts-resign-sync.sh --enable` 把
    `<DSH_HOME>/.codearts-accounts.json` 的 `accessKeyId` / `secretAccessKey` /
    `token` 转成 `{access_key_id, secret_access_key, security_token}` 写进
    `<DSH_HOME>/.credentials.yaml` 的 `refs:` 并钉 `credentialRef`（ref 须是环境变量
    名形式、文件权限 600）。`token` 是约 1 小时的短时 STS，必须挂 cron 每 2 分钟同步，
    否则重签带过期 token 撞上游 401；一旦解析到 cred，`passthrough` 不再参与判定，
    两条路按需二选一。
  - 别指望 `<DSH_HOME>/jet-hub/state.json`：那是另一套 codearts 插件的凭据源，
    `dsh-codearts` 不写它。
- **验证**：`curl -s http://127.0.0.1:<bili 端口>/__bili/resign` 要同时看到
  `passthrough: true` 与 `passthroughApplies: true`；再跑一条 codearts 模型请求。

### 3.11 `dsh-context`

- **形态**：registry 包，注册 `dsh-context` 条目（`config.defaultOverviewRange`，默认
  `today`），它就是 **Context 页**；UI 平台为 web。
- **安装**：`dsh plugin --profile <profile> add dsh-context@latest`
- **注意**：2.3 的 web / desktop 专属插件，不进 `dsh-tui`。`dsh-better-sidebar` 在 Tasks 页的 agent
  详情卡、后台任务输出窗口、会话头部三处提供的「跳到该会话 Context」入口，**只在该插件
  真的注册了 Context 页时出现**；没装或该页被隐藏时入口整个不渲染，这不是 bug。反过来，
  装着它但 Context 页没注册，先查它的 entry 是否被 disable。
- **验证**：`- id: dsh-context` 在 `--dump-config` 里；侧边栏能打开某个会话的 Context。

### 3.12 `dsh-free-search`

- **形态**：registry 上的同名包**落后于仓库**，所以走 `link:` 本地 clone；仓库自带
  `lib/`，不需要构建。`engines.dsh` 为 `>=0.2.1-rc.2 <0.4.0-0`，带
  `dsh-free-search-mcp` / `dsh-free-search` 两个命令行。
- **安装**：

```bash
PROFILE_DIR="${DSH_HOME:-$HOME/.dsh}/profiles/<profile>"
git clone <repo-url> "$PROFILE_DIR/plugins/dsh-free-search"
dsh plugin --profile <profile> add "dsh-free-search@link:$PROFILE_DIR/plugins/dsh-free-search"
```

- **注意**：`link:` 不会触发 `prepack` / `prepare`；仓库已提交 `lib/` 就直接装，别多跑
  构建。升级 = `git pull`（必要时 `pnpm install && pnpm build`）+ 重启。链接目标被移走
  会让插件从 profile 里「消失」，用 `add ...@link:<path>` 恢复。
- **验证**：`- id: dsh-free-search`；`dsh plugin ls` 里显示为链接路径。

### 3.13 `dsh-model-master`

- **形态**：registry 包，纯面板（`dsh.client.platform: "web"` + 自带 `client.js`），
  注册 `model-master` 条目。
- **安装**：`dsh plugin --profile <profile> add dsh-model-master@latest`
- **注意**：2.3 的 web / desktop 专属插件，不进 `dsh-tui`。它改的配置最终落在 profile 的
  model / provider 段——别在面板里改完又手改 `cordis.patch.yml`，两处真相会打架。
- **验证**：`- id: model-master`；模型配置面板能读写并存住一次改动（重启后仍在）。

### 3.14 `dsh-scnet-connect`

- **形态**：registry 包，注册 `scnet-connect` provider；`engines.dsh` 是多段区间（含
  `0.2.3` 线），换宿主线前先确认它覆盖。
- **安装**：`dsh plugin --profile <profile> add dsh-scnet-connect@latest`
- **注意**：维度一的凭据型插件（1.9），WSL 下同样要钉凭据根目录。provider 条目 id 与包名不同（`scnet-connect` vs `dsh-scnet-connect`），
  grep 时两个都试。
- **验证**：`- id: scnet-connect`；模型列表能选到并发一条请求。

### 3.15 `dsh-session-manager`

- **形态**：registry 包，纯面板；只有 `engines.node`（`^22.15.0 || >=24.0.0`），没有
  `engines.dsh`。
- **安装**：`dsh plugin --profile <profile> add dsh-session-manager@latest`
- **注意**：`engines.node` 门槛较高，node 过旧会被直接拒，先 `node -v`。2.3 的 web / desktop 专属
  插件，不进 `dsh-tui`；它的 `/session-manager/api/*` 路由要浏览器 cookie，401/403 不是
  安装失败。
- **验证**：`- id: dsh-session-manager`；面板能列出并切换会话。

### 3.16 `dsh-purge-community`

- **形态**：npm 上没有，只发 Release tgz；注册 `dsh-purge` / `dsh-purge-redteam` /
  `dsh-purge-presets` 等多条 entry，带 `dsh-purge` / `purge-community` 命令行。
- **取地址**：它的 `package.json` 里 `dsh.install` 直接给 `preferred: tarball`、
  `tarball: <固定 URL>`、`git: <repo>`——照抄，别猜。
- **安装**（固定 URL 路径）：

```bash
dsh plugin --profile <profile> add \
  "https://github.com/kingcharleslzy-ai/dsh-purge/releases/download/<tag>/dsh-purge-community-<version>.tgz"
```

- **注意**：URL **必须带 tag 和版本号**，不要用 `releases/latest/download/...`（同名资产
  可能被替换，装上什么不可复现）。升级就是换 tag 与文件名。手工复制发布文件时必须整包
  复制（含 `adapter/`、`vendor/`、WASM、`locale` 等），只拷入口脚本会加载失败——用官方
  tgz 不会有这个问题。旧 tgz 不会自动清理。2.3 的 web / desktop 专属插件，不进 `dsh-tui`。
- **验证**：`- id: dsh-purge` 在 `--dump-config` 里；社区页 / 设置页能打开。
