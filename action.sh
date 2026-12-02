#!/system/bin/sh
# ============================================================
#  shizuku兼容 · 模块动作按钮
#  在 KernelSU 模块卡片上点"执行"即可按当前勾选重新授权
# ============================================================

SELF_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
. "$SELF_DIR/bin/lib.sh"

ensure_dirs

echo "shizuku兼容 · 立即执行"
echo "--------------------------------"

ensure_shizuku >/dev/null 2>&1
if shizuku_installed; then
    echo "Shizuku：已安装（内置版本）"
else
    echo "Shizuku：安装失败，请检查日志"
fi

if shizuku_running; then
    echo "Shizuku 服务：运行中"
else
    echo "Shizuku 服务：未运行"
fi

if [ "$(get_flag enabled 1)" = "1" ]; then
    echo "自动授权：已开启"
else
    echo "自动授权：已关闭"
fi

echo "--------------------------------"
if ! shizuku_running; then
    echo "正在启动 Shizuku…"
    restart_shizuku >/dev/null 2>&1
fi
apply_all
echo "已按当前勾选补齐授权"
echo "如需调整应用，请在模块页打开 WebUI"
