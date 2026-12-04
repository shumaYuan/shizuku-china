#!/system/bin/sh
# ============================================================
#  shizuku兼容 · boot-completed
#  开机完成后再补一次，然后拉起常驻守护
# ============================================================

SELF_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
. "$SELF_DIR/bin/lib.sh"

ensure_dirs

# 1. 没装 Shizuku 就先装上模块自带的那份
ensure_shizuku

# 1.1 桌面版控制台（和 WebUI 同一套页面）
install_companion_app

# 2. 先把权限写好，Shizuku 启动时会直接读到"已授权"
apply_all

# 3. 把服务拉起来（不需要用户去开 Shizuku）
boot_shizuku

# 拉起守护（已经在跑会自动退出）
sh "$MODDIR/bin/daemon.sh" >/dev/null 2>&1 &

exit 0
