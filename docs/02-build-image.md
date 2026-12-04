# 02 · 自建镜像（关键路径）

> 这一步是整件事能不能"打出卡牌效果"的分水岭。**预计 40~90 分钟**，其中 1 小时在编译。

## 为什么必须自建

官方预构建镜像里的核心是 2021 年的，与现代卡牌脚本不同代（详见 [README](../README.md#这套东西解决什么问题)）。
自建的目的只有一个：**让核心与脚本同代**。

## 1. 准备源码目录

```bash
git clone https://github.com/mycard/srvpro /root/srvpro-src
cd /root/srvpro-src
git log -1 --format='%h %cd %s'
ls -l Dockerfile.lite package.json package-lock.json
```

> 仓库名若 404，可试镜像/分支 `purerosefallen/srvpro`。三个文件缺一个都不要往下走
> （`package-lock.json` 缺失会让 `npm ci` 失败）。

## 2. 准备依赖包（5 个 tarball）

境外源下载不稳定，**在宿主机下好再放进构建上下文**，不要在 `docker build` 里下载：

```bash
mkdir -p /root/srvpro-src/_tarballs
ls /root/srvpro-src/_tarballs
gzip -t /root/srvpro-src/_tarballs/*.tar.gz && echo ALL_OK
```

必须正好这 5 个（版本可在 Dockerfile 里用 ARG 调整）：

```
lua-5.4.8.tar.gz
sqlite-autoconf-3510300.tar.gz
libevent-2.1.12-stable.tar.gz
zlib-1.3.2.tar.gz
xz-5.8.3.tar.gz
```

## 3. 准备卡牌脚本（**本次成功的关键**）

上游 `ygopro` 超级仓库用子模块引用 `ygopro-scripts`，按钉死的 SHA 拉取在很多镜像站会失败
（`fatal: not our ref`）。**但这个子模块根本不需要拉** —— 客户端 `script.zip` 里的脚本就是同代脚本，
构建时 `COPY` 进去即可，仓库里那份可以完全跳过。

```bash
# 本机（Windows）先复制到纯英文路径，再把 zip 传到服务器
scp ./script.zip root@203.0.113.10:/root/script.zip
```

```bash
# 服务器上解包
cd /root && rm -rf script-new && mkdir -p script-new && unzip -q /root/script.zip -d /root/script-new
cp -a /root/script-new/script /root/srvpro-src/_script
ls /root/srvpro-src/_script | wc -l
```

**期望**：条目数与你的 `script.zip` 内文件数一致（本案例 **13576**）。对不上就别继续。

> 每个客户端版本的脚本数量不同，务必以你自己的 zip 为准，并把实际值写进 `scripts/verify.sh`。

## 4. 让 `.dockerignore` 放行这两个目录

```bash
printf '!_tarballs\n!_tarballs/*\n!_script\n!_script/*\n' >> /root/srvpro-src/.dockerignore
```

## 5. 换上配方

```bash
cp Dockerfile.srvpro-alpine /root/srvpro-src/Dockerfile.lite
```

配方见 [`docker/Dockerfile.srvpro-alpine`](../docker/Dockerfile.srvpro-alpine)，它相对上游 `Dockerfile.lite`
只有 6 处改动，**每一处都对应一个真实故障**：

| 改动 | 解决什么 |
|---|---|
| `-j$(nproc)` → `-j1` | 2 GiB 内存下并行编译会被 OOM `Killed` |
| 巨型 `RUN` 拆成 `STEP0..STEP5` | 失败点可定位；成功的段进缓存复用 |
| 5 个 tarball 由网络下载改为 `COPY _tarballs` 本地解压 | 不在容器里下 GitHub Releases |
| `ocgcore` 按超级仓库钉死的 SHA 单提交取，双源回退 | 避开"镜像站仓库不对"和"`--depth=1` 按 SHA 取不到" |
| **不拉 `script` 子模块，改 `COPY _script`** | **本次能构建成功的关键** |
| `GIT_TERMINAL_PROMPT=0` | 取不到凭证立刻失败，不挂在"请输入用户名" |

> 另外配方会把 `ygopro/gframe/config.h` 打进产物 —— **必须有**，否则 srvpro 读不到核心版本号。

## 6. 构建

```bash
cd /root/srvpro-src
nohup docker build -f Dockerfile.lite --build-arg USE_APK_CHINA_MIRROR=1 -t srvpro-new . > /root/build.log 2>&1 &
```

进度判读：

```bash
grep -a -o 'STEP[0-9]_[A-Z0-9_]*' /root/build.log
uptime
```

**期望轨迹**（顺序出现，缺一步就停在那一步）：

```
STEP0_OCGCORE_ONLY_OK → STEP1_EVENT_CONFIGURE_OK → STEP2_EVENT_CONFIG_H_OK
→ STEP3_PREMAKE_OK → STEP4_MAKE_OK → STEP5_DIST_OK
→ naming to docker.io/library/srvpro-new:latest done
```

`uptime` 负载 1.5~2.0 = 正在编译；负载接近 0 且日志不再增长 = 结束。

## 7. 构建后的门禁（替换容器**之前**必须过）

```bash
docker run --rm srvpro-new sh -c 'grep -a -o -E "(procedure|constant|utility)\.lua|self_code|self_table" /ygopro-server/ygopro/ygopro | sort | uniq -c'
```

**期望**：五项都在

```
      1 constant.lua
      1 procedure.lua      ← 老核心没有
      1 self_code          ← 老核心没有
      1 self_table
      1 utility.lua
```

```bash
docker run --rm srvpro-new sh -c 'ls /ygopro-server/ygopro/script | wc -l'
```

**期望**：等于第 3 步你数出来的条目数。

> ⚠️ 路径坑：最终镜像里是 `/ygopro-server/ygopro/`，`/usr/src/ygopro-dist/` 只存在于**构建中间阶段**，
> 在容器里去 grep 那个路径必然 `No such file or directory`。

## 8. 构建失败对照

| 日志关键字 | 原因 | 处置 |
|---|---|---|
| 卡在 tarball 下载 / `wget: error getting response` | 境外源抖动 | 按第 2 步在宿主机下好放进 `_tarballs` |
| `Killed` / `signal: killed` / 无报错直接退出 | OOM | 确认 swap 与 `-j1` |
| `fatal: not our ref <sha>` | `--depth=1` 按 SHA 取，镜像站不允许 | 配方已内置双源回退 |
| `premake4.lua:5: attempt to call a nil value (global 'configuration')` | 用错了 ocgcore 仓库 | 必须是 `mycard/ygopro-core` |
| `wget: bad address 'mat-cacher.xxx.com'` | 该缓存域名可能不存在 | 别开 `USE_MAT_CACHER=1` |
| `premake5: not found` | premake 构建阶段失败 | 看 `premake-builder` 阶段的日志 |

下一步 → [03-deploy.md](03-deploy.md)
