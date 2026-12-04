#!/usr/bin/env bash
# =============================================================================
#  srvpro 部署一键校验
#
#  用法：
#      bash verify.sh
#      CONTAINER=srvpro bash verify.sh
#
#  原理：逐项检查容器状态、监听、卡库/卡表哈希、脚本数量、
#        以及最关键的「核心是否具备 procedure.lua 与 self_code」。
#
#  输出：PASS / FAIL / WARN；有 FAIL 时退出码 1，可直接接进定时任务。
#  只读：唯一写盘是把 expansions/script 临时拷到 /tmp 清点，跑完即删。
#
#  ⚠️ 第一次跑之前，请先填下面的「期望值」区。留空则该项降级为 WARN，
#     不会误报 FAIL（脚本会打印实测值，可据此回填）。
# =============================================================================
set -uo pipefail

# ---------------------------------------------------------------------------
# 期望值区：按你的部署实测值填写（留空 = 不参与判定，仅打印实测值）
# ---------------------------------------------------------------------------
EXP_CDB_MD5="${EXP_CDB_MD5:-}"        # 例：fe81a531d49e4ff9f0e2539fe9b780a1
EXP_LF_MD5_A="${EXP_LF_MD5_A:-}"      # 卡表口径 A：含本地房规那份
EXP_LF_MD5_B="${EXP_LF_MD5_B:-}"      # 卡表口径 B：与客户端逐字节相同那份
EXP_SCRIPT_N="${EXP_SCRIPT_N:-}"      # 主脚本目录文件数，例：13576
EXP_EXP_N="${EXP_EXP_N:-}"            # 扩展脚本数量，例：478
EXP_BANLIST_N="${EXP_BANLIST_N:-}"    # 卡表份数，例：105
EXP_BANLIST_0="${EXP_BANLIST_0:-}"    # 序号 0 的卡表名，例：!2026.10

# ---------------------------------------------------------------------------
C="${CONTAINER:-srvpro}"
ROOT=/ygopro-server/ygopro
PASS=0
FAIL=0
WARN=0

ok()   { PASS=$((PASS+1)); printf '  \033[32mPASS\033[0m  %s\n' "$1"; }
bad()  { FAIL=$((FAIL+1)); printf '  \033[31mFAIL\033[0m  %s\n' "$1"; }
warn() { WARN=$((WARN+1)); printf '  \033[33mWARN\033[0m  %s\n' "$1"; }
sec()  { printf '\n=== %s ===\n' "$1"; }

md5in() { docker exec "$C" md5sum "$1" 2>/dev/null | awk '{print $1}'; }

printf 'srvpro 部署校验 · 容器=%s · %s\n' "$C" "$(date '+%F %T')"

# ---------------------------------------------------------------- 1. 容器
sec "1. 容器状态"
STATUS="$(docker inspect -f '{{.State.Status}}' "$C" 2>/dev/null || echo MISSING)"
if [ "$STATUS" = "running" ]; then
  ok "容器 $C 在运行"
else
  bad "容器 $C 状态=$STATUS（后续各项会连带失败）"
fi

RESTART="$(docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' "$C" 2>/dev/null || echo NONE)"
if [ "$RESTART" = "always" ]; then
  ok "开机自启 = always"
else
  bad "restart 策略 = $RESTART（应为 always：docker update --restart always $C）"
fi

# ---------------------------------------------------------------- 2. 监听
sec "2. 服务端启动"
LOGS="$(docker logs --tail 200 "$C" 2>&1 || true)"
if printf '%s' "$LOGS" | grep -q 'server started 7911'; then
  ok "日志出现 'server started 7911'"
else
  bad "日志里没有 'server started 7911' —— 看 docker logs --tail 80 $C"
fi

VER="$(printf '%s' "$LOGS" | grep -ao 'ygopro version 0x[0-9a-f]* ([^)]*)' | tail -1)"
if [ -n "$VER" ]; then
  ok "核心版本：$VER"
  case "$VER" in
    *"(from source code)"*) : ;;
    *) warn "版本来自 config.json 而非源码 —— 产物可能缺 gframe/config.h（检查镜像配方）" ;;
  esac
else
  warn "日志里没抓到版本行（可能日志被截断）"
fi

if ss -lntp 2>/dev/null | grep -q ':7911'; then
  ok "本机 7911 在监听"
else
  bad "本机 7911 没在监听"
fi

# ---------------------------------------------------------------- 3. 卡库
sec "3. 卡库 cards.cdb"
CDB="$(md5in "$ROOT/cards.cdb")"
if [ -z "$EXP_CDB_MD5" ]; then
  warn "未设置 EXPECT_CDB_MD5，实测 md5 = ${CDB:-<取不到>}（请核对后回填）"
elif [ "$CDB" = "$EXP_CDB_MD5" ]; then
  ok "cards.cdb md5 = $CDB"
else
  bad "cards.cdb md5 = ${CDB:-<取不到>}（期望 $EXP_CDB_MD5）"
fi

# ---------------------------------------------------------------- 4. 卡表
sec "4. 卡表 lflist.conf"
LF="$(md5in "$ROOT/lflist.conf")"
if [ -z "$EXP_LF_MD5_A" ] && [ -z "$EXP_LF_MD5_B" ]; then
  warn "未设置卡表期望值，实测 md5 = ${LF:-<取不到>}"
elif [ -n "$EXP_LF_MD5_A" ] && [ "$LF" = "$EXP_LF_MD5_A" ]; then
  ok "lflist.conf = 口径 A（含本地房规）$LF"
elif [ -n "$EXP_LF_MD5_B" ] && [ "$LF" = "$EXP_LF_MD5_B" ]; then
  ok "lflist.conf = 口径 B（与客户端一致）$LF"
else
  bad "lflist.conf md5 = ${LF:-<取不到>}（与设定的两个口径都不符）"
fi

BN="$(docker exec "$C" sh -c "grep -c '^!' $ROOT/lflist.conf" 2>/dev/null | tr -d '\r')"
if [ -z "$EXP_BANLIST_N" ]; then
  warn "未设置卡表份数期望值，实测 = ${BN:-?}"
elif [ "$BN" = "$EXP_BANLIST_N" ]; then
  ok "卡表份数 = $BN"
else
  bad "卡表份数 = ${BN:-?}（期望 $EXP_BANLIST_N）"
fi

FIRST="$(docker exec "$C" sh -c "grep '^!' $ROOT/lflist.conf | head -1" 2>/dev/null | tr -d '\r')"
if [ -z "$EXP_BANLIST_0" ]; then
  warn "未设置序号 0 期望值，实测 = ${FIRST:-?}"
elif [ "$FIRST" = "$EXP_BANLIST_0" ]; then
  ok "序号 0 = $FIRST"
else
  bad "序号 0 = ${FIRST:-?}（期望 $EXP_BANLIST_0）"
fi

if docker exec "$C" sh -c "test -f $ROOT/expansions/lflist.conf" 2>/dev/null; then
  warn "存在 $ROOT/expansions/lflist.conf —— 它会让卡表序号整体错位，查来源"
else
  ok "没有 expansions/lflist.conf（序号不会错位）"
fi

# ---------------------------------------------------------------- 5. 脚本
sec "5. 脚本数量"
SCN="$(docker exec "$C" sh -c "ls $ROOT/script | wc -l" 2>/dev/null | tr -d '\r')"
if [ -z "$EXP_SCRIPT_N" ]; then
  warn "未设置脚本数量期望值，实测 = ${SCN:-?}"
elif [ "$SCN" = "$EXP_SCRIPT_N" ]; then
  ok "script/ 文件数 = $SCN"
else
  bad "script/ 文件数 = ${SCN:-?}（期望 $EXP_SCRIPT_N）"
fi

# 容器内 ls|wc -l 曾给出错误结果，这里拷出来用 find 复核
rm -rf /tmp/srvpro-verify >/dev/null 2>&1
mkdir -p /tmp/srvpro-verify
if docker cp "$C:$ROOT/expansions/script" /tmp/srvpro-verify/exp >/dev/null 2>&1; then
  EXN="$(find /tmp/srvpro-verify/exp -name '*.lua' -type f | wc -l | tr -d ' ')"
  if [ -z "$EXP_EXP_N" ]; then
    warn "未设置扩展脚本数量期望值，实测 = $EXN"
  elif [ "$EXN" = "$EXP_EXP_N" ]; then
    ok "expansions/script 内 .lua = $EXN（拷回宿主机清点）"
  else
    bad "expansions/script 内 .lua = $EXN（期望 $EXP_EXP_N）"
  fi
else
  warn "无法 docker cp expansions/script（目录不存在？脚本包没装？）"
fi
rm -rf /tmp/srvpro-verify >/dev/null 2>&1

# ---------------------------------------------------------------- 6. 核心门禁
sec "6. 核心门禁（决定能不能打出卡效）"
CORE="$(docker exec "$C" sh -c "grep -a -o -E '(procedure|constant|utility)\.lua|self_code|self_table' $ROOT/ygopro | sort | uniq -c" 2>/dev/null)"
if [ -z "$CORE" ]; then
  bad "取不到核心信息（容器里没有 $ROOT/ygopro？）"
else
  printf '%s\n' "$CORE" | sed 's/^/       /'
  for k in procedure.lua self_code self_table; do
    if printf '%s' "$CORE" | grep -q "$k"; then
      ok "核心含 $k"
    else
      bad "核心缺 $k —— 这就是「能进房但卡牌全无效果」的根因（见 docs/05）"
    fi
  done
fi

# ---------------------------------------------------------------- 汇总
printf '\n================ 汇总 ================\n'
printf '  PASS %d   FAIL %d   WARN %d\n' "$PASS" "$FAIL" "$WARN"
if [ "$FAIL" -eq 0 ]; then
  printf '  \033[32m全部硬指标通过\033[0m  可以连 7911 试打一局（记得第 9 项：实测一张会触发效果的卡）。\n'
  [ "$WARN" -gt 0 ] && printf '  仍有 WARN：多为"未填期望值"，按提示回填即可。\n'
  exit 0
else
  printf '  \033[31m有 %d 项 FAIL\033[0m  按 docs/05-troubleshooting.md 处理，别急着重装。\n' "$FAIL"
  exit 1
fi
