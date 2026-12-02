#!/system/bin/sh
# ============================================================
#  shizuku兼容 · 卸载清理
#  只停掉守护进程，不动 Shizuku 里已经授出去的权限
# ============================================================

SELF_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
PKG_ID=shizuku_compat
DATA_DIR=/data/adb/shizuku_compat

if [ -f "$DATA_DIR/daemon.pid" ]; then
    pid=$(cat "$DATA_DIR/daemon.pid" 2>/dev/null | tr -d ' \r\n')
    [ -n "$pid" ] && kill "$pid" 2>/dev/null
fi

# 保险起见，再按脚本名清理一次
for p in $(pgrep -f "modules/$PKG_ID/bin/daemon.sh" 2>/dev/null); do
    kill "$p" 2>/dev/null
done

rm -rf "$DATA_DIR" 2>/dev/null

exit 0
