# srvpro-deploy-notes

> 一套「能打得出效果」的 srvpro（YGOPro 服务端）容器化部署与运维笔记。
> 记录了一次真实踩坑：**官方预构建镜像与新版客户端跨代不兼容**，以及最终用自建镜像解决的全过程。
>
> Containerized deployment notes for [srvpro](https://github.com/mycard/srvpro). The upstream
> prebuilt image ships a 2021-era duel core that cannot load modern card scripts; this repo
> documents how to build a same-generation core from source instead.

**本仓库不包含任何游戏数据、卡表、卡牌脚本或客户端文件。** 脚本与卡库需自行从合法途径获得，详见[免责声明](#免责声明)。

---

## 这套东西解决什么问题

上游官方镜像 `mycard/ygopro-server:latest` 是 **2021-07-23** 的构建，核心协议版本 `0x1352`(4946)；
而现在的客户端协议是 `0x1362`(4962)。两者差 16 个版本，直连会被拒绝。

常见做法是把客户端版本加进 `alternative_versions` 白名单让 srvpro **改写版本号**再转发 —— 这能进房，
但**卡牌效果全部失效**，因为老核心：

| 事实 | 后果 |
|---|---|
| 二进制里没有 `procedure.lua` 符号（只加载 `constant.lua` / `utility.lua`） | `Auxiliary.AddXyzProcedure` 等函数永远不存在 |
| 二进制里没有 `self_code` / `self_table` 全局量 | `GetID()` 必报 `attempt to compare nil with number` |

**结论**：这不是配置能修的，是"核心与脚本两代鸿沟"。解法只有一个 —— 用**同代脚本**编译一个**新核心**。

本仓库给出的就是这条路径，以及配套的验证与排障方法。

## 架构

```
┌───────────────────┐   TCP/7911    ┌──────────────────────────────────────┐
│   游戏客户端       │ ────────────► │  Docker 容器  srvpro                 │
│  协议 0x1362(4962)│               │  ├─ node  ygopro-server.js（房间/协议）│
└───────────────────┘               │  └─ C     ygopro（自建核心，同代）      │
                                    │        ├─ cards.cdb   卡库             │
                                    │        ├─ lflist.conf 禁限卡表          │
                                    │        └─ script/*.lua 卡牌脚本         │
                                    └──────────────────────────────────────┘
```

## 快速开始

| 步骤 | 文档 | 干什么 | 耗时 |
|---|---|---|---|
| 0 | [docs/01-prerequisites.md](docs/01-prerequisites.md) | 机器检查、swap、装 Docker | 10 min |
| 1 | [docs/02-build-image.md](docs/02-build-image.md) | **自建镜像**（关键路径） | 40~90 min |
| 2 | [docs/03-deploy.md](docs/03-deploy.md) | 起容器、版本对齐、同步脚本与卡表 | 15 min |
| 3 | [docs/04-verify.md](docs/04-verify.md) | 9 项验收，一键校验 | 2 min |
| — | [docs/05-troubleshooting.md](docs/05-troubleshooting.md) | 20 条报错对照表 | 按需 |
| — | [docs/06-operations.md](docs/06-operations.md) | 日常运维与备份 | 按需 |

## 验收标准（9 项，缺一不算成功）

`scripts/verify.sh` 会自动跑这 9 项并输出 `PASS` / `FAIL`：

| # | 检查项 | 期望 |
|---|---|---|
| 1 | 容器在跑 + 开机自启 | `Up` + restart `always` |
| 2 | 服务端监听 | 日志出现 `server started 7911` |
| 3 | 卡库 `cards.cdb` | 与部署时记录的 md5 一致 |
| 4 | 卡表 `lflist.conf` | 二选一：含房规版 / 客户端对齐版 |
| 5 | 卡表份数与序号 0 | 数量一致、序号 0 为最新 OCG 表 |
| 6 | 卡牌脚本数量 | 与客户端 `script.zip` 条目数一致 |
| 7 | 扩展脚本数量 | 与脚本包声明一致 |
| 8 | **核心含 `procedure.lua` + `self_code`** | grep 有输出 ← **决定能不能打出卡效** |
| 9 | 客户端进房并实测卡效 | 目视 |

第 3~7 项的具体数字取决于你使用的脚本包与卡表版本，请按 [docs/03-deploy.md](docs/03-deploy.md) 装完后
把实测值写进 `scripts/verify.sh` 顶部的期望值区。

## 目录结构

```
.
├── README.md
├── LICENSE
├── .gitignore
├── docker/
│   └── Dockerfile.srvpro-alpine    # 自建镜像配方（上游 Dockerfile.lite 的修改版）
├── docs/
│   ├── 01-prerequisites.md
│   ├── 02-build-image.md
│   ├── 03-deploy.md
│   ├── 04-verify.md
│   ├── 05-troubleshooting.md
│   └── 06-operations.md
└── scripts/
    ├── verify.sh                   # 服务端一键校验（9 项）
    ├── precheck-local.ps1          # 本地备料校验（Windows / PowerShell 5.1）
    └── manifest.example.txt        # 备料清单格式示例
```

## 技术要点

- **镜像构建**：多阶段构建；`-j1` 单线程 + 5 GiB swap，适配 2 vCPU / 2 GiB 小机器；5 个依赖 tarball
  改为构建上下文 `COPY` 本地解压，不在容器里下外网；不拉 `script` 子模块，改用客户端同代脚本
- **版本对齐**：新核心自行编译后版本由源码决定，srvpro 从 `ygopro/gframe/config.h` 读取并打印
  `ygopro version 0x.... (from source code)`；若与客户端仍不一致，才用 `alternative_versions` 兜底
- **内存门槛**：新版是配置项 `modules.max_mem_percentage`（默认 95），不用改代码；
  `os.freemem()` 不含 page cache，小内存机器会误判"内存爆了"导致建房返回 null
- **卡表对齐**：客户端与服务端的 `lflist.conf` 必须同源。差异可用 `difflib` 逐行比对定位；
  另注意容器里若存在 `expansions/lflist.conf`，会把所有卡表序号整体顶后
- **可复现**：所有关键步骤都给出"期望输出"，并用 md5 / 条目数校验，避免"看起来装上了"

## 免责声明

- 本仓库仅记录**部署与运维方法**，不包含、也不提供任何游戏本体、卡牌数据（`cards.cdb`）、
  卡牌脚本（`script/`）、禁限卡表或客户端文件。
- 上游 [srvpro](https://github.com/mycard/srvpro) 与 ygopro 核心为开源项目，请遵守其各自许可证。
- 请在符合当地法律法规与游戏服务条款的前提下使用。作者不对任何滥用行为负责。
- 文中所有 IP、主机名、哈希值均为**示例**（已在脱敏时替换），请按自己的环境填写。

## License

[MIT](LICENSE) —— 仅覆盖本仓库的文字与脚本，不覆盖任何第三方软件或游戏素材。
