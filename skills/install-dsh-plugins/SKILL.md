---
name: install-dsh-plugins
description: 为当前正在运行的 DSH profile 安装、重装或更新插件（`web`、`desktop`、`dsh-tui` 等都适用，装到当前 profile，而不是固定某个）：判断每个包该走哪条安装路径（registry / 本地 clone / 离线包 / 固定 URL / dsh bundle），执行安装，然后验证并重启宿主。
metadata:
  version: "4.2"
---

# 安装或更新 DSH 插件

目标 profile `<profile>` 是**当前正在运行的这个 profile**：`web`、`desktop`、`dsh-tui` 或任何
具名 profile 都一样，当前跑的是 `dsh-tui` 就装进 `dsh-tui`。目录
`<DSH_HOME>/profiles/<profile>`（默认 `~/.dsh/profiles/<profile>`，Windows 是
`%USERPROFILE%\.dsh\profiles\<profile>`）。命令里别写死 profile 名；要装给别的 profile 时
才显式传 `--profile`。
完成标准是该宿主里真能用（web / desktop 看浏览器，TUI 看 `--dump-config` 里的条目与工具 /
provider 在会话里可用）：`dsh plugin add` 成功只算装上了。

- **第一节** 不变量与布局、判断装法、清单与脚本、验证、重启、WSL 凭据、通用坑、约束。
- **第二节** 装哪些插件、顺序、各自怎么装。
- **第三节** 逐个插件的 loader 条目 id、特例和验收点。

会变的值（版本号、引擎区间、release 地址、凭据路径）一律现查，不背。

## 一、约定与背景

### 1.1 三条不变量

1. **只经 `dsh plugin ...` 装**（它转发给 profile 里的 pnpm）。不手改 `package.json`、
   `pnpm-lock.yaml` 或 `cordis.patch.yml`。唯一例外是 bundle 型插件（3.13）：它的 patch
   行被 profile 里已有的 `- id: web` 行覆盖时，只改那一行的 `searchProvider` /
   `fetchProvider`，不加 mount / insert 行。
2. **不走 registry 的件放 profile 的 `plugins/`**，规格写成相对 profile 的路径。
3. **装完重启宿主**；web 宿主的客户端插件再硬刷新浏览器。

### 1.2 profile 布局

```
<DSH_HOME>/profiles/<profile>/
├── package.json            # dsh plugin add 写的依赖声明
├── pnpm-lock.yaml          # 与 node_modules 同属一套安装状态
├── pnpm-workspace.yaml     # 只动 minimumReleaseAgeExclude 块
├── cordis.patch.yml        # loader 的 patch 叠加；别手加 mount 行
├── node_modules/
└── plugins/                # 不走 registry 的本地件
    ├── <name>/             # link: 的源码 clone
    └── <pkg>-<version>.tgz # file: 的离线包
```

本地件只能留在这里，别散到 `~/plugins/`、`<DSH_HOME>/plugins/` 或 `vendor/`：它和
`node_modules`、`pnpm-lock.yaml` 是同一套安装状态，放对位置整个 profile 目录才能整体搬走。
多 profile 各存一份，别用跨 profile 的相对路径共享。

命令按 POSIX shell 写；Windows 用 Git Bash，或换成 PowerShell 的 `Get-FileHash` /
`Select-String`。

### 1.3 先判断这个包走哪条路

| 包的状态 | 规格形态 | 额外动作 |
| --- | --- | --- |
| registry 上有，跟随最新兼容版 | `latest` | 无 |
| registry 上有，但版本必须钉（与宿主线耦合、上游停更在旧包） | `pkg@x.y.z` | 查宿主版本 → 查插件约束 → 手装 |
| 发布形态是 **dsh bundle**（`package.json` 带 `dsh.bundle.patch`） | `latest` 或钉版本 | 装完确认 patch 真生效：`--dump-config` 里 provider / 条目变了（3.13） |
| registry 上没有，只有 git 仓库 | `link:<abs path>` | clone 到 `plugins/`，判断要不要构建 |
| 只发 Release 资产（tgz） | `file:<abs path>`，或直接把 tgz 的 https URL 传给 `add` | 下载 + 校验 + 锁版本（3.5） |
| `add X` 报 404 | —— | 不在 npm 上，去 README 找真正的发布渠道 |

单包安装 / 重装：

```bash
dsh plugin --profile <profile> add <pkg>@latest      # 钉版本换成 @x.y.z；本地件换成 link:/file: 规格
```

四条现查命令：

```bash
npm view <pkg> version engines peerDependencies      # E404 = 不在 npm 上
node -p "JSON.stringify(require('<pkg>/package.json').dsh ?? null)"   # bundle / dsh.install 渠道
curl -sL https://api.github.com/repos/<owner>/<repo>/releases/latest \
  | grep -E '"(tag_name|browser_download_url)"'      # 只发 Release 的包从这里取地址
git ls-files lib | wc -l; node -p "Object.keys(require('./package.json').scripts || {})"
                                                    # clone 后：有没有提交 lib/、要不要构建
```

带 `dsh.install`（`preferred` / `tarball` / `git`）的包直接照抄那里给的 URL 和版本，不用
猜仓库结构。

钉版本时先读插件 `engines.dsh`（有就是硬约束）；没有就看它对 `@deepseek-ai/dsh-*` 的
`peerDependencies` 区间——宿主的 peer 检查按这些区间裁决，装错会被直接拒。仍报不满足就往下
试一个 minor（0.x 的 caret 跨不了 minor，一个 minor 就是一条宿主线）。`engines.node` 门槛
普遍在 22.x：node 太旧会被直接拒，先 `node -v`。

### 1.4 清单与脚本

`plugins.json` 是插件集合的唯一真相（脚本用 `--manifest` 消费它），本文第二、三节是它的
说明。spec 支持 `${HOME}` / `${DSH_HOME}` / `${PROFILE}` / `${PROFILE_DIR}`，按目标
profile 展开，所以同一份清单能装到任意 profile；选项全表见 `--help`。

```bash
# dry-run：只打计划，同时逐个列出每个目标 profile 的实际版本（漂移自查就靠它）
node "<skill-dir>/scripts/install-dsh-plugins.mjs"

# 按清单装到当前 profile
node "<skill-dir>/scripts/install-dsh-plugins.mjs" --manifest "<skill-dir>/plugins.json" --apply

# 不带清单：把当前 profile 已装的插件同步到另一个 profile
node "<skill-dir>/scripts/install-dsh-plugins.mjs" --profile <target> --apply
```

脚本行为，决定了它适合什么、不适合什么：registry 包一律装最新兼容版（拼 `@latest` 并传
`--config.minimumReleaseAge=0`，把「刚发布的版本过不了 age 门槛」从变量里拿掉）；`link:` /
`file:` / `npm:` / URL 规格原样转发，绝不写进 `minimumReleaseAgeExclude`；该块里的条目
一律归一成**裸包名**。**要钉死版本就别走脚本**，直接 `dsh plugin add <pkg>@<version>`。

不带 `--profile` 时目标就是当前 profile，推断顺序 `DSH_PROFILE` → `DSH_PROFILE_DIR` 的
目录名 → 父进程链里的 `dsh --profile <name>`；推断不到就显式传。`dsh plugin ls` 只列已装
包、不认清单，别拿它做清单与实装的一致性判据。

### 1.5 装完怎么验证

```bash
dsh plugin --profile <profile> ls                     # 有它；link: 显示为链接
dsh --profile <profile> --dump-config | grep -A6 "id: <loader entry id>"
```

证据强度：

1. **`--dump-config` 里有条目行** —— 最硬。前缀是 loader 条目 id，不一定等于包名，期望
   字段常排在更靠后，别只截两三行。
2. **无鉴权路由**（多是 `/plugins/<entry id>/...`）curl 得到 JSON。
3. **浏览器里卡片 / 面板出现且状态正常** —— web 宿主的客户端插件唯一的终审；TUI 宿主没有
   浏览器页，条目在、工具 / provider 在会话里真出结果就是终审。

`/api/*`、`/sidebar/api/*`、`/session-manager/api/*` 要浏览器 cookie，裸 curl 401/403
不代表没装。各类型的终审：provider 发一条真实请求能出 token，面板能打开能读写，connector
卡片显示已登录。

### 1.6 重启宿主

宿主就是当前 agent 的父进程，在同一进程树里重启会打断工具调用（`Error: tool call
aborted`）。先分清它怎么起来的：

```bash
ps -o pid=,ppid=,cmd= -p <host-pid>   # 父进程是服务管理器 → 守护进程；是 shell/agent → 前台
```

- 守护进程托管的：交给服务管理器 restart，别 kill 进程。
- 前台启动的（`dsh --profile <profile> --host … --port …`）：按原参数重新拉起。

两种都要**把重启甩到独立进程里做**；同端口别再起第二个实例（`EADDRINUSE`）。起来后按该宿主
自己的入口自检（web / desktop 打 `http://127.0.0.1:<port>/`）。

只换了客户端 bundle：web 客户端硬刷新浏览器（Ctrl/Cmd+Shift+R）即可，客户端 bundle 不会自动
重载；TUI 宿主整进程重启。
`link:` 插件改了代码要先重新构建再重启——新增 / 替换的服务端 JS 模块不会热加载。

### 1.7 WSL 下的凭据（凭据型插件共用）

凭据型插件（`dsh-connect-*`、`dsh-codearts`、`dsh-scnet-connect`）不要求单独申请 API key：
它们复用桌面客户端的凭据 / token，把平台上的登录态、积分、订阅额度直接当成 DSH 的模型额度。
凭据失效或找不到，插件就没有可用模型，卡片只显示「未登录」，且**安装阶段不报错**。

桌面客户端与 dsh 同机（原生 Windows、macOS、普通 Linux）时装上即用，插件读的就是本进程的
`$HOME` / `%USERPROFILE%`。只有 **WSL** 是两套文件系统拼在一起——dsh 在 Linux 侧、客户端在
Windows 侧，`$HOME` 指到 Linux 侧——才要额外配置：

```bash
WINHOME="$(wslpath "$(cmd.exe /c echo %USERPROFILE% 2>/dev/null | tr -d '\r')")"
```

- 用插件支持的环境变量把凭据根目录**钉到 `/mnt/c/...` 的实时路径**。变量名以当前装上的那版
  README / `docs/` 为准，`grep -rhoE "env\.[A-Z_]+" <pkg>/lib` 能列出它读的变量。
- export 要放进**真正启动 dsh 的环境**（unit 的 EnvironmentFile、wrapper、登录 shell），放进
  跑安装脚本的 shell 没用。钉完确认它进了服务进程：Linux 读 `/proc/<pid>/environ`，macOS
  用 `ps eww -p <pid>`，Windows 靠 wrapper 启动时打印一行。
- **别把 Windows 文件复制到 Linux home**：会过期，部分加密字段还要 Windows 侧可执行文件
  才能解。让插件直接读实时路径。
- 客户端走**命名管道 / IPC broker** 时 WSL 一律不可达，插件回落到读文件是设计好的降级路径，
  不是故障；回落要求该目录**可写**（自续期要写回），先 `test -w <dir>`。
- 声明 `os: ["win32"]` 的包多半硬编码了 C: 盘：非 win32 时直接返回「未登录」且不报错。装进
  WSL profile 仍可用，前提是把实时目录喂给它的 configRoot 覆盖项。
- **自带 WSL 宿主发现**的包（`dsh-connect-workbuddy`，3.3）不要再钉覆盖项，改成确认标记变量
  进了宿主进程；钉了不报错，但会盖住「自动发现坏了」这件事。
- 只有一侧区域目录（如只有 `cn` 没有 `en`）时，另一侧路由永远未登录，正常。
- 验收：文件可读 → 重启 → 发一条真实请求。文件存在只是必要条件。

### 1.8 通用坑

插件各自的坑写在第三节对应子章节里，这里只放与具体插件无关的。

| 现象 | 判断与处理 |
| --- | --- |
| `ERR_PNPM_MINIMUM_RELEASE_AGE_VIOLATION` | 目标版本发布不够久：走脚本（会写 exclude 并传 `--config.minimumReleaseAge=0`），或等够时长 |
| `ERR_PNPM_IGNORED_BUILDS` | pnpm 拦了依赖的安装脚本：把该包加进 profile `pnpm-workspace.yaml` 的 `allowBuilds`（需用户批准）或 `pnpm approve-builds`，再重跑（codearts 的条目见 3.7） |
| 日志刷 `[plugin] patch: entry "…" not found` | 宿主换了锚点名，插件侧锚点漂移。一般无害，不影响其它插件；插件多自带 diagnose / reanchor |
| `duplicate loader entry id` / `duplicate prefix route` | 同一 entry id 挂两次：profile patch 里遗留的手动 mount 行要删（1.1） |
| 报 `configured web provider "X" is not registered` | `- id: web` 行指向了没人注册的 provider：把那两个值删掉或改指已注册的（装 modsearch 时对齐成 `http` / `modsearch`，3.13） |
| bundle 装上了但 provider 还是旧值 / 报 `declares no dsh.bundle` | 见 3.13 |
| `link:` 装上了但宿主报模块缺失、卡片不出 | clone 没构建，或构建前就 add 了：进 clone `pnpm install && pnpm build`，确认 `lib/` 有产物，重启 |
| `link:` 插件更新后丢失 | 链接目标被移动 / 删了：`add <pkg>@link:<path>` 恢复 |
| 宿主启动即崩，报 `required plugins did not activate` | profile 里混进了 `@deepseek-ai/dsh-*` 副本，静态 import 绑到了混搭版本：按 3.6 的 `check-profile-host-tree` 确认后清副本重装 |
| 整批安装中止在某一个包 | 临时从清单里摘掉它，其余照装，单独处理这个 |

### 1.9 约束

- **默认 dry-run**：只有用户明确要求安装 / 更新时才传 `--apply`；目标列表不明确，先把计划
  给用户看。
- 只改 `pnpm-workspace.yaml` 里 `minimumReleaseAgeExclude` 块，注释和无关条目保留。
- 更新正在被使用的 profile 不影响已加载的进程，**重启后才生效**；依赖上下文压缩的会话里
  更新对应插件，要预期一次重启。
- 以下属于 profile 基础设施，不按插件处理：`@deepseek-ai/dsh-base`、
  `@deepseek-ai/dsh-web-app`、`@deepseek-harness-tui/dsh-tui`、`dsh-working-activity`
  （会被自动插入，单独添加可能重复 bundle 行）。

## 二、插件清单

13 个插件，都装进**当前 profile**：`web`、`desktop`、`dsh-tui` 或任何具名 profile 走同一套装法，
别默认装到 `web`。宿主类型只影响验收：`web` / `desktop` 的终审在浏览器，TUI 宿主看
`--dump-config` 里的条目与工具 / provider；`dsh.client.platform: "web"` 的客户端 UI（侧栏、
Context 页、model-master 面板、modsearch 设置卡）只在 web 客户端渲染，TUI 里不出现属于预期，
不是装错。**顺序即安装顺序**，与 `plugins.json` 一致；聚合 / 面板型包必须排在消费它的插件
之前——插件自带的 patch 行只看得到它前面的条目。行序对应第三节的章节号（第 5 行 = 3.5）。
7 个带 ✓ 的是凭据型：装完按 1.7 配凭据，否则卡片只有「未登录」。

| 插件 | 免费积分 | 装法 |
| --- | --- | --- |
| `@dmh2002/dsh-connect-qoder` | ✓ Qoder | registry `latest` |
| `dsh-connect-trae` | ✓ Trae | registry `latest` |
| `dsh-connect-workbuddy` | ✓ WorkBuddy | registry `latest`（自带 WSL 宿主发现） |
| `dsh-connect-minimaxcode` | ✓ MiniMax Code | registry `latest` |
| `dsh-connect-loomy` | ✓ Loomy | `file:` 离线 tgz（声明 win32，WSL 可用） |
| `dsh-better-sidebar` | — | registry `latest` |
| `dsh-context` | — | registry `latest` |
| `dsh-codearts` | ✓ CodeArts | registry `latest` |
| `@liustack/modlens` | — | registry `latest` |
| `dsh-model-master` | — | registry `latest` |
| `dsh-scnet-connect` | ✓ SCNet | registry `latest` |
| `dsh-session-manager` | — | registry `latest` |
| `@liustack/modsearch` | — | registry `latest`（bundle，须带 `dsh.bundle.patch`） |

## 三、逐个插件

每个子章节只写这个插件独有的东西：loader 条目 id（`--dump-config` 里的前缀，常与包名不同）、
特例、验收点。通用步骤见第一节；装法同第二节的 registry `latest`，除非这里另说。

### 3.1 `@dmh2002/dsh-connect-qoder`

条目 `dsh-connect-qoder`。带同名命令行（`lib/bin.js`）：卡片「未登录」先跑它确认客户端那边
的登录态，再查 1.7。

### 3.2 `dsh-connect-trae`

条目 `dsh-connect-trae`，无 bin。这类 connector 升级频繁、凭据文件名跟着版本变：出问题先读
当前装上的那版 README，别照旧记忆猜路径（1.7）。

### 3.3 `dsh-connect-workbuddy`

条目 `dsh-connect-workbuddy`，带 `lib/bin.js`（`doctor` / `status` / `logout`，前两个支持
`--json`，输出里不含凭据本身）。

- **内置 WSL 宿主发现**：只看进程环境里的 `WSL_DISTRO_NAME` / `WSL_INTEROP`（任一非空即
  WSL），盘符与挂载点从 `/proc/mounts` 的 drvfs 条目解，凭据目录、桌面端 exe、SDK 都从
  Windows 侧找，worker 用桌面端 exe 当 Windows Node 运行时。所以 WSL 下**不需要**
  `WORKBUDDY_AUTH_FILE` / `WORKBUDDY_APP_EXECUTABLE` / `WSLENV`——它们只是逃生口，优先级最高。
- **服务型启动要手动喂标记变量**：systemd 用户服务（`dsh-web.service` 这类）不继承登录
  shell 的环境，`$WSL_DISTRO_NAME` 为空 → 插件退化成 native，回头找 Linux `$HOME`，卡片
  只显示「未登录」。unit 里加一行 `Environment=WSL_DISTRO_NAME=<发行版名>`；名字用
  `wsl.exe -l -q`（输出带 NUL，要 `tr -d '\0\r'`）或注册表
  `HKCU\Software\Microsoft\Windows\CurrentVersion\Lxss` 查，本机实测是
  `Ubuntu-26.04` 而不是 `Ubuntu`。`WSL_INTEROP` 是每个会话的 socket 路径，**不能**硬编码。
- `doctor` 的 `Encrypted-credential support: unavailable` 在服务进程里是常态（没有
  `WSL_INTEROP`，interop 起不来），不是未登录：凭据此时走 `~/.dsh/workbuddy-vault/` 的明文
  副本，账号照样读得到。
- Windows 侧是**版本化布局**：根目录 `WorkBuddy.exe` 只是约 0.5 MB 的引导器，Electron 真身
  在 `versions\<ver>\WorkBuddy-app.exe`。把引导器路径写进 `WORKBUDDY_APP_EXECUTABLE` 会让
  doctor 报 available 但账号读不出来。exe 装在非默认目录时，先看默认布局 / 卸载注册表能否
  发现，再回填覆盖项。
- 验收：`node <profile-dir>/node_modules/dsh-connect-workbuddy/lib/bin.js doctor` 看到
  `Desktop auth file: present` 与 `CN (domestic) accounts: N`；再发一条真实请求。doctor 验
  的是磁盘上的新包，宿主没重启时卡片跑的还是旧代码。

### 3.4 `dsh-connect-minimaxcode`

条目是 **LLM provider** `llm-minimaxcode`，不是面板，与包名不同——拿包名去 `--dump-config`
里 grep 什么都找不到。`engines.dsh` 是硬约束。

### 3.5 `dsh-connect-loomy`

只在 GitHub Release 发 tgz（npm 上没有），声明 `os: ["win32"]`，条目 `dsh-connect-loomy`，
带 `dsh-connect-loomy-probe` / `dsh-connect-loomy-doctor` 两个诊断命令。装法走离线 tgz
（地址用 1.3 的 release 查询取）：

```bash
PROFILE_DIR="${DSH_HOME:-$HOME/.dsh}/profiles/<profile>"
mkdir -p "$PROFILE_DIR/plugins"
curl -fL <tgz-url> -o "$PROFILE_DIR/plugins/dsh-connect-loomy-<version>.tgz"
curl -fL <SHA256SUMS-url> -o "$PROFILE_DIR/plugins/SHA256SUMS"
( cd "$PROFILE_DIR/plugins" && sha256sum -c SHA256SUMS --ignore-missing )   # macOS: shasum -a 256 -c
dsh plugin --profile <profile> add "$PROFILE_DIR/plugins/dsh-connect-loomy-<version>.tgz"
```

- 校验清单里的文件名就是 `<pkg>-<version>.tgz`，所以要在 `plugins/` 里比对；Windows 用
  `Get-FileHash -Algorithm SHA256` 逐字对。
- os 不匹配时它直接返回「未登录」且不报错，`dsh plugin add` 也不会拒——装得上不代表能出状态。
  WSL 里要用，得把实时目录喂给它的 configRoot 覆盖项（变量名按当前版本 README 查，历史值是
  `DSH_LOOMY_CONFIG_ROOT`），值形如 `/mnt/c/Users/Public/Loomy/<sha256(用户名)前 12 位>`。
- 升级 = 换 tgz 文件名重新 add；旧 tgz 不会自动清理。
- 验收：跑一次 `dsh-connect-loomy-doctor`，再发一条请求。

### 3.6 `dsh-better-sidebar`

条目 `better-sidebar`，聚合型 UI：自绘右栏 + 底部工作台，自带 `cordis.patch.yml` 做 insert，
另有 `sidebar_open` 工具。

- `engines.dsh` 是硬约束，且 stable / alpha **各有自己的 `latest`**：宿主在 `0.2.2-rc.x` 线
  装 stable，升到 `0.2.3-alpha.x` 线就得改钉 alpha 的精确版本。换宿主线时按上游 README 的
  版本对照表现查，别让 `latest` 自己跑。
- 装前 / 装后跑一次 `node <pkg>/scripts/check-profile-host-tree.mjs <profile-dir>`，防
  profile 自带 `@deepseek-ai/dsh-*` 副本造成的混搭版本（1.8）。
- 页面出现两份侧边栏 = 双挂载：删掉 profile `cordis.patch.yml` 里遗留的手动 mount 行。
- 设置值存在**它的 mount 行**（默认 entry id `better-sidebar`）上：换 entry id 等于换一套
  配置，老 `settings.yaml` 里的值只在首次启动迁移一次。
- 验收：硬刷新后右栏与底部工作台都在，且只有一份。

### 3.7 `dsh-codearts`

条目 `llm-codearts`（provider，服务端为主，UI 是附属物）。收尾报 `ERR_PNPM_IGNORED_BUILDS`
时按上游 `INSTALL.md` 在 profile 的 `pnpm-workspace.yaml` 加 `allowBuilds`：`@google/genai`、
`protobufjs` 置 `false`，再重跑。

### 3.8 `@liustack/modlens`

条目 `modlens`，带 `modlens` 命令行；包内自带 skill（`skills/modlens`），装好后 skill 目录
出现指向 `node_modules/@liustack/modlens/skills/modlens` 的链接。它是视觉桥（让纯文本模型
读图），需要配引擎：读图失败先 `npx @liustack/modlens doctor` 看每个 provider 的具体失败
原因，别在 DSH 侧找。

### 3.9 `dsh-context`

条目 `dsh-context`，它就是 **Context 页**（`config.defaultOverviewRange`，默认 `today`），
UI 平台 web。`dsh-better-sidebar` 在 Tasks 页的 agent 详情卡、后台任务输出窗口、会话头部
三处给的「跳到该会话 Context」入口，**只在 Context 页真的注册时**出现；没装或页被隐藏时
入口整个不渲染，这不是 bug。反过来，装着却打不开，先查它的 entry 是否被 disable。

### 3.10 `dsh-model-master`

条目 `model-master`，纯面板（`dsh.client.platform: "web"` + 自带 `client.js`）。它改的配置
最终落在 profile 的 model / provider 段：面板里改完别再手改 `cordis.patch.yml`，两处真相会
打架。验收：改一次能存住，重启后仍在。

### 3.11 `dsh-scnet-connect`

条目 `scnet-connect`（provider），与包名 `dsh-scnet-connect` 不同，grep 时两个都试。凭据型
（1.7），WSL 下同样要钉凭据根目录；`engines.dsh` 是多段区间，换宿主线前先确认它覆盖。

### 3.12 `dsh-session-manager`

条目 `dsh-session-manager`，纯面板，只有 `engines.node`（门槛较高，1.3），没有 `engines.dsh`。
它的 `/session-manager/api/*` 要浏览器 cookie，401/403 不是安装失败。验收：面板能列出并
切换会话。

### 3.13 `@liustack/modsearch`

条目 `modsearch`，发布形态是 **dsh bundle**：`dsh.bundle.patch` 指到包内
`cordis.patch.yml`，装进 profile 后由 loader 叠加两层改动——把宿主 web seam 的
`searchProvider` 换成 `modsearch`（`fetchProvider` 保持 `http`），并 insert 一条
`- id: modsearch` 挂载插件本身。运行期它替换内置 `web_search`、新增 `x_search` /
`read_page`，可选把 `web_fetch` 接到自己的读取链；客户端 `dsh.client.platform: web`，在
Plugins 面板里带一张设置卡。

- **必须装带 `dsh.bundle` 的那一版**：pnpm 的 `minimumReleaseAge` 会让 `@latest` 解析到
  更早的、不带 bundle 的旧包。装完
  `node -p "JSON.stringify(require('<pkg>/package.json').dsh?.bundle)"` 期望
  `{ patch: './cordis.patch.yml' }`；报 `declares no dsh.bundle` 就钉精确版本重装（1.4）。
- **profile patch 会盖掉 bundle 的 provider 行**：叠加顺序是 bundle patch → profile 的
  `cordis.patch.yml`，里面已有的 `- id: web` 行整行替换 bundle 的 provider 配置——bundle
  装上了，搜索却还走旧引擎，`--dump-config` 里也看不到 `modsearch`。装完必须
  `dsh --profile <profile> --dump-config | grep -E 'searchProvider|fetchProvider'`，期望
  `modsearch` / `http`；不是就只改那一行的两个值（1.1 例外），别加 mount 行。
  `fetchProvider: http` 是上游默认（本地读取、免费、有真实状态码）；想让 `web_fetch` 也走
  modsearch 的云读取，再改成 `modsearch`。
- **引擎配置不在 profile 里**：插件、CLI、skill 共用 `~/.modsearch/config.json` 与环境变量，
  所有 profile 共享一份。默认零 key 可用——search：Firecrawl keyless（1,000 credits/月）→
  Keenable keyless（1,000 请求/小时/IP）→ You.com keyless（100 次/天/IP）；fetch：
  Firecrawl → Keenable → 内置 `local`。要私有配额用
  `npx -y @liustack/modsearch@<version> config set <engine>.apiKey <key>`。
- **重启才生效**：宿主在安装当下已加载过旧工具，`web_search` 仍指向旧 provider。按 1.6
  重启宿主并开新会话；web 宿主还要硬刷新设置卡。
- pnpm 收尾提示 `Agent skills awaiting approval: @liustack/modsearch`（包内带 agent skill）
  不影响 bundle 加载；需要那个 skill 再在 profile 里 `pnpm approve`。
- 只依赖 web seam（锚点 `- id: web`）：profile 里有这行才改搜索路由——`web` / `desktop` 有，
  纯 TUI profile 没有，patch 会报 `entry "web" not found`，`modsearch` 条目照样挂上但
  `web_search` 不改道；CLI 的 `doctor` 与搜索不依赖 profile，可以单独用。
- **验收**，四个都要过（profile 里没有 web seam 时：第 1 条只看 `- id: modsearch`，第 4 条按
  第 3 条的 CLI 结果算）：
  1. `dsh plugin --profile <profile> ls` 里版本对得上；`--dump-config` 里有 `- id: modsearch`，
     web seam 存在时还有 `searchProvider: modsearch`。
  2. `npx -y @liustack/modsearch@<version> doctor`：`Node status: OK`、`search resolved:` 与
     `fetch resolved:` 都非空（`social resolved: (none available)` 只表示没装 Grok Build，
     不算失败）。
  3. `npx -y @liustack/modsearch@<version> -q "<问题>"` 出 JSON，`results[0].engine` 与
     `items[].url` 都在。
  4. 重启后开新会话，让模型发一条 `web_search`：出带 citation 卡片的结果才算终审。
