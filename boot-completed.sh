#!/system/bin/sh
# ============================================================
#  shizuku兼容 · boot-completed
#  开机完成后再补一次，然后拉起常驻守护
# ============================================================

SELF_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
. "$SELF_DIR/bin/lib.sh"

ensure_dirs

apply_all

# 拉起守护（已经在跑会自动退出）
sh "$MODDIR/bin/daemon.sh" >/dev/null 2>&1 &

exit 0
