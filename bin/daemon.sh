#!/system/bin/sh
# ============================================================
#  shizuku兼容 · 常驻守护
#  开机后一直在后台，周期性把勾选的应用补成"已授权"
#  （应对：新装应用、系统自动回收权限、Shizuku 重装）
# ============================================================

SELF_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
. "$SELF_DIR/lib.sh"

ensure_dirs

# 单实例保护
if [ -f "$DATA_DIR/daemon.pid" ]; then
    old=$(cat "$DATA_DIR/daemon.pid" 2>/dev/null | tr -d ' \r\n')
    if [ -n "$old" ] && [ -d "/proc/$old" ] && [ "$old" != "$$" ]; then
        exit 0
    fi
fi
echo $$ > "$DATA_DIR/daemon.pid"

cleanup() {
    rm -f "$DATA_DIR/daemon.pid" 2>/dev/null
    exit 0
}
trap cleanup EXIT INT TERM HUP

log "守护进程启动 pid=$$"
n=0

while :; do
    ensure_shizuku >/dev/null 2>&1
    apply_all
    keep_shizuku_alive >/dev/null 2>&1
    n=$((n + 1))
    if [ $((n % 20)) -eq 0 ]; then
        trim_log
    fi
    sleep "$(get_num interval 60 10 3600)"
done
