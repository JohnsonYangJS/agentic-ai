#!/usr/bin/env bash
# serve_dashboard_8510.sh — 看板发布（2026-12-10 改造：8510 服务已下线）
#
# 背景：原实现用 `python3 -m http.server 8510 --bind 0.0.0.0` 直接 serve
# runtime/ 整个目录，导致 34 个中间产物（含未发布的早报全文）在群消息
# 公布之前就公网明文可读（外部扫描器实测已抓取上千次）。
#
# 现改为：页面由投递前 publish 步骤原子复制到 /var/www/newspaper-publish，
# nginx 只暴露 /dashboard.html 一个路径。本脚本保留为兼容入口，
# 实际调用 publish 脚本，不再启动任何监听服务。
#
# 用法：./scripts/serve_dashboard_8510.sh [--dry-run]
set -euo pipefail

exec /usr/local/sbin/morning-newspaper-publish.sh "$@"
