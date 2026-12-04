# 01 · 前置准备

> 目标：把一台空机器准备到"可以开始构建镜像"的状态。
> 预计 10 分钟。命令**一条一条粘**（一次粘多行会被终端拼成一条，报出莫名其妙的错）。

## 1. 先确认机器事实

```bash
cat /etc/os-release | head -4
nproc
free -h | head -2
df -h /
curl -s --max-time 5 https://ifconfig.me; echo
```

把实际值记下来，后面每一步都依赖它们。本文的示例环境是：

| 项 | 示例值 | 你需要关注的阈值 |
|---|---|---|
| 系统 | OpenCloudOS 9.6（RHEL 9 系，`dnf`） | 不是 Debian 系 → 别用 `apt` |
| CPU | 2 vCPU | 编译要 1 小时量级 |
| 内存 | 1,963 MB | **< 4 GiB 必须先加 swap** |
| 磁盘 | 40 GB | 剩余 **< 10 GB** 构建可能失败 |

> 公网 IP 用 `ifconfig.me` 或云厂商元数据接口取。`ip -4 addr` 只显示内网地址（10.x / 172.x / 192.x），
> 不能用来填客户端连接地址。
>
> 本文中出现的 `203.0.113.10` 是 **RFC 5737 文档专用地址**，仅作示例。

## 2. 加 swap（小内存机器必做）

```bash
dd if=/dev/zero of=/swapfile2 bs=1M count=4096 status=progress
```

```bash
chmod 600 /swapfile2 && mkswap /swapfile2 && swapon /swapfile2
```

```bash
echo '/swapfile2 none swap sw 0 0' >> /etc/fstab && free -h
```

**期望**：`Swap:` 总量增加 4.0 Gi。

> 为什么用 `dd` 而不是 `fallocate`：XFS 上 `fallocate` 生成的文件有时 `swapon` 报
> `Invalid argument`，`dd` 慢但可靠。

## 3. 装 Docker

### 3.1 RHEL 系（OpenCloudOS / Rocky / Alma / CentOS 9）

```bash
dnf install -y git curl ca-certificates unzip
```

```bash
. /etc/os-release; V="${VERSION_ID%%.*}"; case "$V" in 7|8|9) : ;; *) V=8 ;; esac; printf '[docker-ce-stable]\nname=Docker CE Stable\nbaseurl=https://mirrors.cloud.tencent.com/docker-ce/linux/centos/%s/$basearch/stable\nenabled=1\ngpgcheck=0\n' "$V" > /etc/yum.repos.d/docker-ce.repo; cat /etc/yum.repos.d/docker-ce.repo
```

```bash
dnf makecache && dnf install -y docker-ce docker-ce-cli containerd.io && systemctl enable --now docker
```

**期望**：

```
docker --version        → Docker version 2x.x.x
systemctl is-active docker → active
```

> 常见坑，都是实测踩过的：
>
> | 现象 | 原因 | 处理 |
> |---|---|---|
> | `ERROR: Unsupported distribution 'xxx'` | `get.docker.com` 脚本不认这个发行版 | 用上面的 docker-ce 仓库，**别反复重试** |
> | `rpm -E %{rhel}` 原样打印 `%{rhel}` | 该宏在部分发行版未定义 | 用 `/etc/os-release` 的 `VERSION_ID` 取主版本 |
> | `Unit file dockerapt-get.service does not exist` | 一次粘了多条命令被拼成一条 | Ctrl+C 清空后一条一条粘 |
> | 装到了 podman 兼容层 | 发行版自带仓库的同名包 | 别 `dnf install docker`，用 docker-ce |

### 3.2 Debian 系（Ubuntu / Debian）

```bash
apt-get update && apt-get install -y ca-certificates curl git unzip
curl -fsSL https://get.docker.com | sh
systemctl enable --now docker
```

## 4. 放行对战端口

srvpro 默认监听 **7911**。分两层：

```bash
ss -lntp | grep 7911            # 本机有没有人在听（装完镜像后才有）
firewall-cmd --state            # RHEL 系
ufw status verbose              # Debian 系
```

| 结果 | 处理 |
|---|---|
| `firewall-cmd --state` = `not running` / `ufw` = `inactive` | 本机没拦，**不用动** |
| RHEL 系 running | `firewall-cmd --permanent --add-port=7911/tcp && firewall-cmd --reload` |
| Debian 系 active | `ufw allow 7911/tcp && ufw status verbose` |

**云平台那层（安全组 / 防火墙）在 Linux 里改不了**，要去控制台加一条入站规则 `TCP:7911`。
这是整个部署里唯一需要离开终端的地方，做一次即可。

> ⚠️ 安全提醒：srvpro 协议**没有账号认证**，房间"密码"只是房间名匹配。来源写 `0.0.0.0/0`
> 等于"知道 IP + 端口的人都能进"。只给朋友玩的话，把来源限制成固定 IP 更稳。

## 5. 验证清单

- [ ] `free -h` 里 Swap ≥ 4 Gi
- [ ] `docker --version` 有输出
- [ ] `systemctl is-active docker` = `active`
- [ ] 云控制台已放行 `TCP:7911`

下一步 → [02-build-image.md](02-build-image.md)
