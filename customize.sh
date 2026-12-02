#!/system/bin/sh
# ============================================================
#  shizuku兼容 · 安装脚本
# ============================================================

if ! command -v ui_print >/dev/null 2>&1; then
    ui_print() { echo "$1"; }
fi

MODPATH=${MODPATH:-$(pwd)}

ui_print "*******************************"
ui_print "  shizuku兼容"
ui_print "  作者：爱慕杰"
ui_print "*******************************"

# ---- 脚本权限 ----
chmod 0755 "$MODPATH"/*.sh 2>/dev/null
chmod 0755 "$MODPATH"/bin/*.sh 2>/dev/null
chmod 0644 "$MODPATH/module.prop" 2>/dev/null
chmod 0644 "$MODPATH/bin/probe.jar" 2>/dev/null
chmod 0644 "$MODPATH/shizuku/shizuku.apk" 2>/dev/null

ui_print "- 脚本权限已设置"

# ---- 数据目录 ----
DATA=/data/adb/shizuku_compat
mkdir -p "$DATA/state/apps" "$DATA/icons" 2>/dev/null
[ -f "$DATA/state/enabled" ] || echo 1 > "$DATA/state/enabled"
[ -f "$DATA/state/auto_new" ] || echo 1 > "$DATA/state/auto_new"
[ -f "$DATA/state/restart_app" ] || echo 0 > "$DATA/state/restart_app"
[ -f "$DATA/state/interval" ] || echo 60 > "$DATA/state/interval"
[ -f "$DATA/state/auto_sync" ] || echo 1 > "$DATA/state/auto_sync"
[ -f "$DATA/state/pending_sync" ] || echo 0 > "$DATA/state/pending_sync"
chmod 0755 "$DATA" "$DATA/state" "$DATA/state/apps" "$DATA/icons" 2>/dev/null
chmod 0644 "$DATA"/state/* 2>/dev/null

ui_print "- 数据目录：/data/adb/shizuku_compat"
ui_print "- 内置 Shizuku v13.6.0：开机会自动安装并启动"
ui_print "- 默认：开启自动授权、新应用默认同意"
ui_print "- 安装完成后重启手机生效"
ui_print "- 也可以在模块页打开 WebUI 直接调整"

exit 0
