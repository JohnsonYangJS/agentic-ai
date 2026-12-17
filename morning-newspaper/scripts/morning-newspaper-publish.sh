#!/usr/bin/env bash
# morning-newspaper-publish.sh — 原子发布早报看板到 nginx 可见的 publish 目录
#
# 为什么需要它（2026-12-10）：
#   原方案是 nginx 只放行 /dashboard.html、其余 JSON 404，但 runtime/dashboard.html
#   本身在 07:56 生成且含全部标题与摘要，08:20 群投递前有 24 分钟的"内容已公开"
#   窗口 —— 只挡 JSON 等于没挡内容。
#   改为：看板文件生成后留在 runtime/（不对外），直到「投递前」才由本脚本
#   原子复制到 publish 目录，公网可见时间与群消息发出时间对齐。
#
# 原子性：先写同目录 .tmp 再 mv（同一文件系统内 rename 是原子操作），
#   读者要么看到旧版完整页面，要么看到新版完整页面，不会拿到半截。
#
# 新鲜度：只发布「今天」的文件。生成失败时 runtime/ 会残留昨天的产物，
#   若照发就会把昨日内容当今日早报公开。
#
# 幂等：重复调用安全（内容相同则 mv 覆盖同一文件）。
#
# 用法：morning-newspaper-publish.sh [--dry-run]
set -uo pipefail

RUNTIME=/root/projects/agentic-ai/morning-newspaper/runtime
SRC="$RUNTIME/dashboard.html"
PUBLISH_DIR=/var/www/newspaper-publish
DST="$PUBLISH_DIR/dashboard.html"
LOCK=/tmp/morning-newspaper-publish.lock
DRY_RUN=0
[ "${1:-}" = "--dry-run" ] && DRY_RUN=1

log() { echo "[$(date '+%F %T')] $*" | tee -a /var/log/morning-newspaper-publish.log >&2; }

# ---- 并发锁：投递脚本与本脚本可能同时触发 ----
exec 9>"$LOCK"
if ! flock -n 9; then
    log "another publish instance is running, skip"
    exit 0
fi

[ -e "$SRC" ] || { log "ERROR: source missing $SRC"; exit 1; }
[ -s "$SRC" ] || { log "ERROR: source empty $SRC"; exit 1; }

# ---- 新鲜度：必须是今天的产物 ----
SRC_DATE=$(TZ=Asia/Shanghai date -r "$SRC" +%F 2>/dev/null)
TODAY=$(TZ=Asia/Shanghai date +%F)
if [ "$SRC_DATE" != "$TODAY" ]; then
    # 非 0 退出：源不是今天的 → 页面不能代表今天的内容。
    # 原来 exit 0 属于静默放行：投递方会以为发布成功，把昨天的页面当今天发出去。
    log "FAIL: source is not today's (src=$SRC_DATE today=$TODAY) — 不发布陈旧看板"
    exit 3
fi

mkdir -p "$PUBLISH_DIR"
chown root:root "$PUBLISH_DIR" 2>/dev/null || true
chmod 755 "$PUBLISH_DIR"

if [ "$DRY_RUN" = "1" ]; then
    log "DRY_RUN: would publish $(stat -c%s "$SRC") bytes from $SRC (mtime=$SRC_DATE) -> $DST"
    exit 0
fi

# ---- 原子发布：写 .tmp 再 mv ----
TMP="$PUBLISH_DIR/.dashboard.html.tmp.$$"
trap 'rm -f "$TMP"' EXIT
install -m 644 -o root -g root "$SRC" "$TMP" || { log "ERROR: write tmp failed"; exit 1; }
mv -f "$TMP" "$DST" || { log "ERROR: atomic mv failed"; exit 1; }
trap - EXIT
chmod 644 "$DST"

log "published OK: $SRC ($(stat -c%s "$DST") bytes, src_date=$SRC_DATE) -> $DST"
