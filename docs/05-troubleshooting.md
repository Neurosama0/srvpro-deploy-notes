# 05 · 排错对照表

> 全部来自实际踩坑，报错为原文。按"现象 → 真正原因 → 处置"查。

## 连接类问题的固定排查顺序

```
① docker ps                          容器在不在
② docker logs --tail 40 srvpro       有没有 ERROR / YGOPRO Debug
③ ss -lntp | grep 7911               端口在不在听
④ Test-NetConnection <IP> -Port 7911 外面通不通（本机执行）
⑤ free -m                            free 列是否过低（内存门槛）
```

## 对照表

| # | 报错 / 现象（原文） | 真正原因 | 处置 |
|---|---|---|---|
| 1 | `apt-get: command not found` | 系统是 RHEL 系 | 用 `dnf` |
| 2 | `ERROR: Unsupported distribution 'opencloudos'` | `get.docker.com` 不认该发行版 | 用 docker-ce 仓库，**别重试** |
| 3 | `Unit file dockerapt-get.service does not exist` | **一次粘了多条命令被拼成一条** | 一行一行粘，粘前 Ctrl+C 清空 |
| 4 | `Failed to enable unit: Unit file docker.service does not exist` | Docker 根本没装上 | 先装成功再 `enable` |
| 5 | `rpm -E %{rhel}` 打印字面量 `%{rhel}` | 该宏未定义 | 用 `/etc/os-release` 的 `VERSION_ID` |
| 6 | `ssh: Could not resolve hostname d:` | **`scp` 在服务器上跑**，bash 吃掉反斜杠把 `D` 当主机名 | `scp` 必须在**你自己的电脑**上跑 |
| 7 | `scp` 一直 `Permission denied` | 在服务器上 `scp root@<本机公网IP>` = 连自己 | 同上；密码用 `passwd` 设的那个 |
| 8 | `wc: invalid option -- '1'` | 打错字 | 是小写 `-l` |
| 9 | `bash: !': event not found` | bash 历史展开 | 用**单引号**包住命令 |
| 10 | `cp: cannot stat 'script/procedure.lua'` | 镜像里 `script/` 残缺 | 用客户端 `script.zip` 补齐 |
| 11 | 客户端提示「请更新游戏版本」 | 两端协议版本不一致 | 把客户端版本加进 `alternative_versions` |
| 12 | `[Server]: 服务器关闭了连接`（服务端日志无报错） | 三种成因同表现：①版本没改写被拒 ②内存 ≥ 门槛建房返回 null ③核心进程退出 | 依次验 版本日志 / `free -m` / `docker ps` |
| 13 | 服务端日志空白但连接被断 | 老版本会 `setTimeout` 后静默 `destroy()` | 看核心 stderr（`grep -a 'YGOPRO\|Debug'`） |
| 14 | `wget: bad address 'mat-cacher.xxx.com'` | 该缓存域名可能不存在 | 别开 `USE_MAT_CACHER=1` |
| 15 | `fatal: early EOF` / `invalid index-pack output` | 从 GitHub 拉大仓库被掐 | 配方已改为不拉 `script` 子模块 |
| 16 | 编译日志无报错但进程消失 | OOM | 加 swap + 确认 `-j1` |
| 17 | 安装卡在 `1/7` 校验步骤 | 基础卡库 md5 与包内基准不一致（**换机后属正常**） | 按脚本提示加 `SP_FORCE=1` 重跑 |
| 18 | 卡表包报「发现 expansions/lflist.conf」 | 它会顶乱所有卡表序号 | 别手动删，先查来源 |
| 19 | 外面连不上 7911，本机没拦 | 云平台安全组未放行 | 控制台加入站规则 `TCP:7911` |
| 20 | 卡牌全部没有效果 | 核心与脚本不同代 | 自建镜像（见 [02](02-build-image.md)） |
| 21 | 机器重启后连不上 | 公网 IP 变了 | 重新查询并更新客户端配置 |

## 卡牌效果失效的取证方法（第 20 条的诊断依据）

现象：能进房、能开局，但每张卡都没效果，日志刷屏：

```
YGOPRO Debug: [string "./script/utility.lua"]:9: attempt to compare nil with number
YGOPRO Debug: [string "./script/xxxxx.lua"]:4: attempt to call a nil value (field 'AddXyzProcedure')
YGOPRO Debug: "CallCardFunction"(xxxxx.initial_effect): attempt to call an error function
```

三条可复现的事实（在容器里直接跑）：

```bash
# ① 核心到底加载哪些 lua
docker exec srvpro sh -c 'grep -a -o -E "(procedure|constant|utility)\.lua|expansions|specials" /ygopro-server/ygopro/ygopro | sort | uniq -c'

# ② 核心有没有提供 self_code / self_table
docker exec srvpro sh -c 'grep -a -o -E "self_code|self_table" /ygopro-server/ygopro/ygopro | sort | uniq -c'

# ③ 现代脚本是否依赖它
docker exec srvpro sh -c 'grep -n "self_code" /ygopro-server/ygopro/script/utility.lua | head -3'
```

判读：

- ①的输出里**没有 `procedure.lua`** → 核心不加载过程库 ⇒ `Auxiliary.AddXyzProcedure` 等函数不存在
- ②**无任何输出** → 核心不提供 `self_code` ⇒ `GetID()` 之类必报错
- ③有命中 → 证实现代脚本依赖 ②

**这三条同时成立时，结论只有一个：换同代核心，改配置没用。**

## 一条容易被误当"垃圾输出"的重要日志

```
ygopro version 0x1362 (from source code)
```

`(from source code)` 表示版本取自产物里的 `gframe/config.h`；
`(from config)` 表示读不到该文件、回落到 `config.json` —— **后者说明镜像构建时漏了那一步**。
