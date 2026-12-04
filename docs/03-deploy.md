# 03 · 部署与对齐

> 镜像构建好之后的部分：起容器 → 对齐版本 → 同步脚本与卡表 → 接客户端。

## 1. 起容器

```bash
docker rename srvpro srvpro-old 2>/dev/null; true
docker run -d --name srvpro --restart always -p 7911:7911 srvpro-new
sleep 10 && docker logs --tail 30 srvpro
```

**期望**：日志出现 `"msg":"server started 7911"`。

> 旧容器**改名留档**而不是删除。容器不是挂载卷，`docker rm -f` 会连卡库和脚本一起毁掉。

## 2. 读取核心版本并与客户端比对

```bash
docker logs --tail 40 srvpro | grep -o 'ygopro version 0x[0-9a-f]* ([^)]*)'
```

**期望**：`ygopro version 0x.... (from source code)`。

原理（`ygopro-server.js` 启动段）：srvpro 从 **`ygopro/gframe/config.h`** 里读 `PRO_VERSION`，
读到就以源码为准，读不到才回落到 `config.json` 里的 `version`（此时日志打 `(from config)`）。
**如果看到 `(from config)`，说明产物里缺 `gframe/config.h`** —— 回 [02](02-build-image.md) 检查配方。

### 版本不一致怎么办

客户端版本可从日志或抓包得到（本案例 **4962 / 0x1362**）。不一致时把客户端版本加进白名单：

```bash
docker cp srvpro:/ygopro-server/config/config.json ./config.json
sed -i 's/"alternative_versions": *\[\]/"alternative_versions": [4962]/' ./config.json
grep -n 'alternative_versions' ./config.json
docker cp ./config.json srvpro:/ygopro-server/config/config.json
docker restart srvpro
```

srvpro 命中白名单后，会把客户端上报的版本**改写成**核心版本再转发，核心因此接受连接。

> ⚠️ 这条只是"能连上"的兜底。如果核心本身与脚本不同代，改写后仍然没有卡效 —— 那是镜像问题，不是配置问题。

## 3. 内存门槛（小内存机器必看）

新版 srvpro 建房时的内存门槛**是配置项**，不用改代码：

| 位置 | 说明 |
|---|---|
| `config.json` → `modules.max_mem_percentage` | 默认 **95** |
| `ygopro-server.js` 建房处 | `memory_usage >= modules.max_mem_percentage` → 返回 null |
| 另有一处硬编码 `< 90` | 只在随机对战建房路径上 |

`os.freemem()` 只算完全空闲内存，**不含 page cache**。2 GiB 机器上实测会出现 `free` 仅 84 MB
（≈95.7% 占用）→ 撞门槛 → 建房返回 null → **客户端只看到"连接关闭"，服务端日志无任何报错**。

处置（首选改配置，不动代码）：

```bash
docker cp srvpro:/ygopro-server/config/config.json ./config.json
grep -n 'max_mem_percentage' ./config.json
sed -i 's/"max_mem_percentage": *[0-9]*/"max_mem_percentage": 99/' ./config.json
docker cp ./config.json srvpro:/ygopro-server/config/config.json
docker restart srvpro
```

应急（立刻见效，但 cache 会涨回来）：

```bash
free -m && sync && echo 3 > /proc/sys/vm/drop_caches && free -m
```

## 4. 同步卡牌脚本与卡库

如果镜像里已经 `COPY` 了脚本（推荐做法），这一步只需**核对**：

```bash
docker exec srvpro sh -c 'ls /ygopro-server/ygopro/script | wc -l'
docker exec srvpro md5sum /ygopro-server/ygopro/cards.cdb
```

若是用官方镜像起步（脚本目录残缺），才需要从外部补：

```bash
docker exec srvpro sh -c 'mv /ygopro-server/ygopro/script /ygopro-server/ygopro/script.image-orig; mkdir -p /ygopro-server/ygopro/script'
docker cp /root/script-new/script/. srvpro:/ygopro-server/ygopro/script/
```

> ⚠️ **数脚本不要在容器里 `ls | wc -l` 就信** —— 曾在容器里数出过明显错误的数字。
> 可靠做法是 `docker cp` 出来再用 `find ... -name '*.lua' | wc -l` 数。

## 5. 同步禁限卡表

**原则：两边必须同源。** 客户端与服务端的 `lflist.conf` 只要不是同一份文件，就可能出现
"房间显示未知卡表"或禁卡名单对不上。

两种口径，必须明确选一种：

| 选择 | 结果 |
|---|---|
| A. 用与客户端**逐字节相同**的那份 | 客户端能正确显示卡表名；服务端若有本地房规，此时不生效 |
| B. 用服务端包内那份（含本地房规） | 房规生效；两边文件不同，客户端可能显示"未知卡表" |

```bash
# 选 A：直接覆盖成客户端对齐版
docker cp ./lflist-client.conf srvpro:/ygopro-server/ygopro/lflist.conf
docker restart srvpro
```

### 差异怎么定位（不要靠猜）

```bash
python3 - <<'PY'
import difflib
a = open('server-lflist.conf', encoding='utf-8').read().splitlines()
b = open('client-lflist.conf', encoding='utf-8').read().splitlines()
print(len(a), len(b))
for tag, i1, i2, j1, j2 in difflib.SequenceMatcher(None, a, b, autojunk=False).get_opcodes():
    if tag != 'equal':
        print(tag, f"a[{i1}:{i2}]", f"b[{j1}:{j2}]")
        print('  -', a[i1:i2][:5]); print('  +', b[j1:j2][:5])
PY
```

本案例两份文件**卡表份数与序号完全一致，只差 2 个块共 6 行**（服务端多了两条本地自定义禁用记录），
一眼就能判断"要不要紧"，而不是凭"体积差不多"下结论。

### 两个易踩的点

1. **`expansions/lflist.conf` 陷阱**：容器里若存在这个文件，它**先于** `ygopro/lflist.conf` 被加载，
   导致所有卡表序号整体后移一位 → 客户端显示的表全部错位。遇到就查来源，**不要手动删**。
2. 序号含义：**序号 0 永远是最新 OCG 表，序号 1 是最新 TCG 表**。所以换季更新卡表通常只需换文件，
   不用改 `config.json`。

## 6. 客户端接入

| 字段 | 填 |
|---|---|
| 主机地址 | 你的服务器公网 IP（示例 `203.0.113.10`） |
| 端口 | `7911` |
| 房间密码 | 房间名，双方填同一串才进同一房 |

先验连通（本机 PowerShell）：

```powershell
Test-NetConnection 203.0.113.10 -Port 7911
```

**期望**：`TcpTestSucceeded : True`。为 False 时按 [05](05-troubleshooting.md) 的排查顺序走。

### 房间参数（srvpro 支持的功能，来自其源码）

房名（= 客户端"房间密码"栏）可以带参数，常用：

| 写法 | 含义 |
|---|---|
| `M#房名` | 三局两胜 |
| `T#房名` | 2v2 双打（血量按配置翻倍） |
| `T,OT,LP16000#房名` | 双打 + 全卡池 + 16000 血 |
| `T,TO#房名` | 纯 TCG 双打 |
| `LFLIST3#房名` | 指定第 3 份卡表 |

> 两个坑：
> ① `T#房名` 后面再接别的参数会被**静默忽略**（`T#` 分支只设模式就结束），要加参数必须写 `T,OT#房名`。
> ② `T,TCG#` **不等于** TCG：`TCG` 等价 `OT`（全卡池），纯 TCG 要写 `TO`。
>
> 若用的是 2021 年的老版 srvpro，这些参数整体不支持，会被当作普通房名。

下一步 → [04-verify.md](04-verify.md)
