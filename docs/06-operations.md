# 06 · 日常运维与备份

## 1. 常用命令

| 想干嘛 | 命令 |
|---|---|
| 启动 / 停止 / 重启 | `docker start srvpro` / `docker stop srvpro` / `docker restart srvpro` |
| 看状态 | `docker ps` |
| 看日志 | `docker logs --tail 40 srvpro` |
| 实时日志（Ctrl+C 退出**不停服**） | `docker logs -f srvpro` |
| 看核心报错 | `docker logs --tail 40 srvpro \| grep -a 'YGOPRO\|Debug'` |
| 资源占用 | `df -h /` / `free -m` / `docker stats --no-stream` |
| 确认开机自启 | `docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' srvpro` → `always` |

> `docker inspect -f` 的花括号在某些终端会被吞掉，报 `template parsing error` 时退回
> `docker inspect srvpro | grep -i -A1 restart`。

## 2. 绝对不要做

| 别做 | 为什么 |
|---|---|
| `docker rm -f srvpro` 当"关服" | 容器不是挂载卷，**卡库 + 全部脚本一起没**，只能重装 |
| 在容器里 `ls \| wc -l` 数脚本 | 容器内计数曾给出错误结果，必须 `docker cp` 出来数 |
| 把 `PRO_VERSION` 手工改成客户端版本 | 那只是 srvpro 用来比较的值，改错会让核心收到错误版本号而被拒 |
| 手动删 `expansions/lflist.conf` | 未知卡表的根源之一，先查来源 |
| 拿云服务器给朋友传客户端安装包 | 流量按量计费，客户端好几个 G，应该走网盘 |

## 3. 备份（**最容易被忽略，但决定成果能否保住**）

容器不是挂载卷，镜像和数据都在本机。建议两条都做：

### 3.1 备份镜像（重装时省掉一小时编译）

```bash
docker save srvpro-new | gzip -1 > /root/srvpro-new-$(date +%Y%m%d).tar.gz
ls -lh /root/srvpro-new-*.tar.gz
```

恢复：

```bash
gunzip -c /root/srvpro-new-YYYYMMDD.tar.gz | docker load
```

### 3.2 备份容器内数据（卡库 / 脚本 / 卡表）

```bash
docker exec srvpro tar -czf /tmp/data.tgz -C /ygopro-server/ygopro cards.cdb lflist.conf script expansions
docker cp srvpro:/tmp/data.tgz /root/ygopro-data-$(date +%Y%m%d).tgz
docker exec srvpro rm -f /tmp/data.tgz
ls -lh /root/ygopro-data-*.tgz
```

### 3.3 拉回本地

```powershell
scp root@203.0.113.10:/root/ygopro-data-*.tgz .
```

### 3.4 备份配置

```bash
docker cp srvpro:/ygopro-server/config /root/config-backup-$(date +%Y%m%d)
```

## 4. 升级卡表的标准流程

1. 备份当前卡表：`docker cp srvpro:/ygopro-server/ygopro/lflist.conf ./lflist.bak`
2. 用 `difflib` 比对新旧文件，确认差异范围可接受（见 [03](03-deploy.md#差异怎么定位不要靠猜)）
3. `docker cp` 新卡表进容器
4. `docker restart srvpro`
5. 按 [04](04-verify.md) 核对份数与序号 0

> 序号 0 永远是最新 OCG 表、序号 1 是最新 TCG 表，因此**换季升级通常无需改 `config.json`**。

## 5. 回滚

如果用了带安装脚本的脚本包，一般会自带 `rollback.sh` 并把原文件备份到容器内
`/ygopro-server/ygopro/_bak-*/`。回滚前先确认备份存在：

```bash
docker exec srvpro ls -l /ygopro-server/ygopro/_bak-*
```

## 6. 例行检查清单（每月一次）

- [ ] `docker ps` 容器在跑、`always` 生效
- [ ] `df -h /` 磁盘余量 > 20%
- [ ] `free -m` 与内存门槛留有余量
- [ ] `scripts/verify.sh` 仍全 PASS
- [ ] 镜像与数据的备份文件存在且日期是新的

返回 [README](../README.md)
