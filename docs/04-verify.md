# 04 · 验收

> 部署完成不代表成功。这一页定义"什么叫成功"，并给出自动校验方式。

## 一、9 项硬指标

| # | 检查项 | 期望 | 判据强度 |
|---|---|---|---|
| 1 | 容器在跑 + 开机自启 | `Up ...` + restart `always` | 必须 |
| 2 | 服务端起监听 | 日志含 `server started 7911` | 必须 |
| 3 | 卡库 `cards.cdb` | 与部署记录一致（md5） | 必须 |
| 4 | 卡表 `lflist.conf` | 与选定口径一致（二选一） | 必须 |
| 5 | 卡表份数 / 序号 0 | 数量一致、序号 0 = 最新 OCG 表 | 必须 |
| 6 | 主脚本目录数量 | = 客户端 `script.zip` 条目数 | 必须 |
| 7 | 扩展脚本数量 | = 脚本包声明值 | 必须 |
| 8 | **核心含 `procedure.lua` + `self_code`** | grep 有输出 | **分水岭** |
| 9 | 客户端进房 + 实测卡效 | 目视 | 最终验收 |

**第 8 项是整件事的核心判据。** 缺它 → 能进房、能开局，但每张卡都没效果。

## 二、一键校验

```bash
# 上传
scp scripts/verify.sh root@203.0.113.10:/root/verify.sh

# 服务器上执行
bash /root/verify.sh
```

输出每项 `PASS` / `FAIL` / `WARN`，末尾汇总；有 `FAIL` 时退出码为 1，可直接接进定时任务。

> ⚠️ 先改 `verify.sh` 顶部「期望值」区的 5 个数字，它们与你的脚本包/卡表版本绑定。
> 不知道填什么？先跑一次，脚本会打印实测值，把实测值填回去即可（但请先确认实测值本身是对的）。

## 三、逐项手工核对（不想用脚本时）

```bash
echo "--- 1. 容器"
docker ps --filter name=srvpro --format '{{.Names}}  {{.Status}}  {{.Ports}}'
docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' srvpro

echo "--- 2. 启动日志"
docker logs --tail 5 srvpro | grep -E 'server started|Reading banlists'

echo "--- 3/4. 卡库与卡表"
docker exec srvpro md5sum /ygopro-server/ygopro/cards.cdb /ygopro-server/ygopro/lflist.conf

echo "--- 5. 卡表份数与序号 0"
docker exec srvpro sh -c "grep -c '^!' /ygopro-server/ygopro/lflist.conf"
docker exec srvpro sh -c "grep '^!' /ygopro-server/ygopro/lflist.conf | head -1"

echo "--- 6. 脚本数量（拷回宿主机再数才可靠）"
rm -rf /tmp/ck && docker cp srvpro:/ygopro-server/ygopro/script /tmp/ck
find /tmp/ck -name '*.lua' -type f | wc -l

echo "--- 7. 扩展脚本数量"
rm -rf /tmp/ex && docker cp srvpro:/ygopro-server/ygopro/expansions/script /tmp/ex
find /tmp/ex -name '*.lua' -type f | wc -l

echo "--- 8. 核心门禁"
docker exec srvpro sh -c 'grep -a -o -E "(procedure|constant|utility)\.lua|self_code|self_table" /ygopro-server/ygopro/ygopro | sort | uniq -c'

echo "--- 端口"
ss -lntp | grep 7911
```

## 四、常见"看起来成功了"的假象

| 假象 | 真相 |
|---|---|
| 容器 `Up`、端口在听、日志正常 | 只说明进程活着，不说明卡能打 |
| 客户端连上、能进房、能开局 | 只说明协议通，不说明脚本被加载 |
| 卡表显示正确的名字 | 只说明序号对齐，不说明核心能加载脚本 |
| 在容器里数脚本得到"合理"的数字 | 容器内计数曾给出错误结果，必须拷出来数 |

**唯一可靠的验收是：开一局，打一张会触发效果的卡，看效果是否真的发动。**
失败时服务端日志会有 `YGOPRO Debug:` 开头的 lua 报错，那是定位起点。

下一步 → [05-troubleshooting.md](05-troubleshooting.md)
