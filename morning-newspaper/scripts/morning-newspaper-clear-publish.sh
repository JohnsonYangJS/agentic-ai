#!/usr/bin/env bash
# morning-newspaper-clear-publish.sh — 清空 publish 目录（08:20 公开口径配套）
#
# 为什么需要（2026-12-10，羊哥定的口径）：
#   早报页面内容体 = 完整早报（10 条标题+摘要），所以"链接何时可点"等价于
#   "早报内容何时外泄"。公开点定为 **08:20 正式摘要投递时刻**，因此 08:20 之前
#   /dashboard.html 必须返回 404。
#   07:58 执行回执阶段跑本脚本，把 publish 目录里「昨天（或更早）」的页面清掉，
#   避免 08:20 前的访问命中昨日内容（不是今天的外泄，但会让口径失真）。
#
# 护栏（关键）：只清「非今天」的文件。
#   - 08:20 摘要 publish 成功后，如果回执被 guard 补投重跑一次，
#     本脚本会看到目标是今天的文件 → 跳过，不会误清今天已发布的页面。
#   - 只有 mtime 日期 != 今天的文件才会被删。
#
# 用法：morning-newspaper-clear-publish.sh [--dry-run]
set -uo pipefail

PUBLISH_DIR=/var/www/newspaper-publish
DRY_RUN=0
[ "${1:-}" = "--dry-run" ] && DRY_RUN=1

log() { echo "[$(date '+%F %T')] $*"; }

if [ ! -d "$PUBLISH_DIR" ]; then
    log "publish 目录不存在（$PUBLISH_DIR）—— 无需清理（视为已清空）"
    exit 0
fi

TODAY=$(TZ=Asia/Shanghai date +%F)
# 目录内所有文件逐个判新鲜度
stale=(); fresh=()
while IFS= read -r -d '' f; do
    d=$(TZ=Asia/Shanghai date -r "$f" +%F 2>/dev/null)
    if [ "$d" = "$TODAY" ]; then fresh+=("$f"); else stale+=("$f"); fi
done < <(find "$PUBLISH_DIR" -maxdepth 1 -type f -print0 2>/dev/null)

if [ "${#stale[@]}" -eq 0 ]; then
    if [ "${#fresh[@]}" -gt 0 ]; then
        log "publish 目录里只有今天的文件（${#fresh[@]} 个）→ 跳过清理（护栏：防 08:20 后误清）"
    else
        log "publish 目录为空 → 无需清理"
    fi
    exit 0
fi

if [ "$DRY_RUN" = "1" ]; then
    log "DRY_RUN: 将清理 ${#stale[@]} 个非今天的文件："
    for f in "${stale[@]}"; do
        log "        $(TZ=Asia/Shanghai date -r "$f" '+%Y-%m-%d %H:%M')  $(basename "$f")  ($(stat -c%s "$f") B)"
    done
    exit 0
fi

rc=0
for f in "${stale[@]}"; do
    if rm -f "$f"; then
        log "removed stale: $(basename "$f") (mtime=$(TZ=Asia/Shanghai date -r "$f" '+%Y-%m-%d %H:%M'))"
    else
        log "ERROR: 删除失败 $(basename "$f")"
        rc=1
    fi
done
# 顺带清掉可能的临时残留（.tmp.*）
find "$PUBLISH_DIR" -maxdepth 1 -name '.dashboard.html.tmp.*' -type f -delete 2>/dev/null

log "publish 目录清理完成：清 ${#stale[@]} 个非今天文件，保留 ${#fresh[@]} 个今天文件"
exit $rc
