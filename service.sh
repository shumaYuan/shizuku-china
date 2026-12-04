#!/system/bin/sh
# ============================================================
#  shizuku兼容 · late_start service
#  尽量早地把授权补上：这样 Shizuku 自己开机启动时，
#  会从运行时权限里读到"已授权"，不会弹授权框
# ============================================================

SELF_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
. "$SELF_DIR/bin/lib.sh"

ensure_dirs

(
    # 等 PackageManager 就绪（最多约 4 分钟）
    i=0
    while [ $i -lt 120 ]; do
        pm path android >/dev/null 2>&1 && break
        sleep 2
        i=$((i + 1))
    done
    # 开了"开机自启"才去装内置 Shizuku；没开就尊重用户
    [ "$(get_flag boot_start 1)" = "1" ] && ensure_shizuku
    install_companion_app
    apply_all
) >/dev/null 2>&1 &

exit 0
