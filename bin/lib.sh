#!/system/bin/sh
# ============================================================
#  shizuku兼容 · 公共函数库
#  作者：爱慕杰
# ============================================================

# 模块根目录：优先用调用方传入的 MODDIR，其次按脚本位置推断
if [ -z "$MODDIR" ]; then
    if [ -z "$SELF_DIR" ]; then
        SELF_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
    fi
    case "$SELF_DIR" in
        */bin) MODDIR=$(dirname "$SELF_DIR") ;;
        *)     MODDIR=$SELF_DIR ;;
    esac
fi

DATA_DIR=/data/adb/shizuku_compat
STATE_DIR=$DATA_DIR/state
APPS_DIR=$STATE_DIR/apps
ICON_DIR=$DATA_DIR/icons
LOG_FILE=$DATA_DIR/module.log

PERM=moe.shizuku.manager.permission.API_V23
SHIZUKU_PKG=moe.shizuku.privileged.api
JAR=$MODDIR/bin/probe.jar

# ------------------------------------------------------------ 基础工具

ensure_dirs() {
    mkdir -p "$STATE_DIR" "$APPS_DIR" "$ICON_DIR" 2>/dev/null
    [ -f "$STATE_DIR/enabled" ] || echo 1 > "$STATE_DIR/enabled"
    [ -f "$STATE_DIR/auto_new" ] || echo 1 > "$STATE_DIR/auto_new"
    [ -f "$STATE_DIR/restart_app" ] || echo 0 > "$STATE_DIR/restart_app"
    [ -f "$STATE_DIR/interval" ] || echo 60 > "$STATE_DIR/interval"
    [ -f "$STATE_DIR/auto_sync" ] || echo 1 > "$STATE_DIR/auto_sync"
    [ -f "$STATE_DIR/pending_sync" ] || echo 0 > "$STATE_DIR/pending_sync"
    [ -f "$STATE_DIR/donate_never" ] || echo 0 > "$STATE_DIR/donate_never"
    chmod 0755 "$DATA_DIR" "$STATE_DIR" "$APPS_DIR" "$ICON_DIR" 2>/dev/null
}

log() {
    [ -d "$DATA_DIR" ] || mkdir -p "$DATA_DIR" 2>/dev/null
    echo "[$(date '+%m-%d %H:%M:%S')] $*" >> "$LOG_FILE" 2>/dev/null
}

trim_log() {
    [ -f "$LOG_FILE" ] || return 0
    lines=$(wc -l < "$LOG_FILE" 2>/dev/null)
    [ -n "$lines" ] || return 0
    if [ "$lines" -gt 400 ]; then
        tail -n 200 "$LOG_FILE" > "$LOG_FILE.tmp" 2>/dev/null && mv -f "$LOG_FILE.tmp" "$LOG_FILE" 2>/dev/null
    fi
}

# 读取 0/1 开关，缺省用第二个参数
get_flag() {
    v=$(cat "$STATE_DIR/$1" 2>/dev/null | tr -d ' \r\n\t')
    case "$v" in
        0|1) echo "$v" ;;
        *)   echo "$2" ;;
    esac
}

set_flag() {
    mkdir -p "$STATE_DIR" 2>/dev/null
    case "$2" in
        0|1) echo "$2" > "$STATE_DIR/$1" ;;
    esac
}

app_state() {
    cat "$APPS_DIR/$1" 2>/dev/null | tr -d ' \r\n\t'
}

set_app_state() {
    mkdir -p "$APPS_DIR" 2>/dev/null
    case "$2" in
        0|1) echo "$2" > "$APPS_DIR/$1" ;;
    esac
}

# 读取数字型配置（如 interval），非法或越界时用第二个参数
get_num() {
    v=$(cat "$STATE_DIR/$1" 2>/dev/null | tr -d ' \r\n\t')
    case "$v" in
        ''|*[!0-9]*) echo "$2" ;;
        *)
            if [ "$v" -ge "$3" ] 2>/dev/null && [ "$v" -le "$4" ] 2>/dev/null; then
                echo "$v"
            else
                echo "$2"
            fi
            ;;
    esac
}

is_valid_pkg() {
    case "$1" in
        ""|*[!A-Za-z0-9._]*) return 1 ;;
    esac
    return 0
}

# ------------------------------------------------------------ 探测

dex_ready() {
    [ -f "$JAR" ] || return 1
    [ -x /system/bin/app_process ] && return 0
    [ -x /system/bin/app_process64 ] && return 0
    command -v app_process >/dev/null 2>&1
}

probe() {
    AP=/system/bin/app_process
    [ -x "$AP" ] || AP=app_process
    if command -v timeout >/dev/null 2>&1; then
        CLASSPATH="$JAR" timeout 30 "$AP" /system/bin shizukucompat.Probe "$@" 2>/dev/null
    else
        CLASSPATH="$JAR" "$AP" /system/bin shizukucompat.Probe "$@" 2>/dev/null
    fi
}

shizuku_installed() {
    [ -n "$(pm path "$SHIZUKU_PKG" 2>/dev/null)" ]
}

# 找出所有声明了 Shizuku 权限的应用包名
list_pkgs() {
    if dex_ready; then
        out=$(probe pkgs)
        if [ -n "$out" ]; then
            printf '%s\n' "$out"
            return 0
        fi
        log "probe 不可用，改用 dumpsys"
    fi

    dumpsys package 2>/dev/null | awk -v perm="$PERM" '
        /^[^ \t]/ { if ($0 != "Packages:") stop = 1 }
        stop { next }
        /^  Package \[/ {
            if (pkg != "" && hit) print pkg
            pkg = $0
            sub(/^  Package \[/, "", pkg)
            sub(/\].*/, "", pkg)
            hit = 0
            next
        }
        index($0, perm) > 0 { hit = 1 }
        END { if (pkg != "" && hit) print pkg }
    '
}

# ------------------------------------------------------------ 授权

grant_pkg() {
    # $1 = 包名
    if out=$(pm grant --user 0 "$1" "$PERM" 2>&1); then
        return 0
    fi
    log "grant 失败 $1: $out"
    return 1
}

revoke_pkg() {
    if out=$(pm revoke --user 0 "$1" "$PERM" 2>&1); then
        return 0
    fi
    log "revoke 失败 $1: $out"
    return 1
}

# 把所有勾选的应用补齐授权（幂等，可反复执行）
apply_all() {
    [ "$(get_flag enabled 1)" = "1" ] || return 0
    shizuku_installed || { log "未安装 Shizuku，跳过授权"; return 0; }

    auto=$(get_flag auto_new 1)
    count=0

    list_pkgs | while IFS= read -r pkg; do
        is_valid_pkg "$pkg" || continue
        sel=$(app_state "$pkg")
        if [ -z "$sel" ]; then
            if [ "$auto" = "1" ]; then
                sel=1
                set_app_state "$pkg" 1
            else
                continue
            fi
        fi
        [ "$sel" = "1" ] || continue
        grant_pkg "$pkg"
    done
}

# 重启目标应用，让它重新连接 Shizuku 并立刻拿到新权限
restart_pkg() {
    am force-stop "$1" >/dev/null 2>&1
}

# ------------------------------------------------------------ Shizuku 服务

shizuku_running() {
    pids=$(pidof shizuku_server 2>/dev/null)
    [ -n "$pids" ] && return 0
    ps -A 2>/dev/null | grep -q "shizuku_server" && return 0
    return 1
}

# 重启 Shizuku 服务：让它在启动时重新读取运行时权限，授权立刻同步到 Shizuku 列表
restart_shizuku() {
    apk=$(pm path "$SHIZUKU_PKG" 2>/dev/null | head -n 1 | sed 's/^package://')
    if [ -z "$apk" ] || [ ! -f "$apk" ]; then
        echo "未安装 Shizuku"
        return 1
    fi

    libdir=$(dumpsys package "$SHIZUKU_PKG" 2>/dev/null | grep -m1 "legacyNativeLibraryDir=" | sed 's/.*legacyNativeLibraryDir=//' | tr -d ' \r')
    if [ -z "$libdir" ] || [ ! -d "$libdir" ]; then
        libdir="$(dirname "$apk")/lib/$(getprop ro.product.cpu.abi)"
    fi

    starter="$libdir/libshizuku.so"
    if [ ! -f "$starter" ]; then
        echo "找不到 Shizuku 启动器"
        return 1
    fi

    pids=$(pidof shizuku_server 2>/dev/null)

    # 如果 Shizuku 是用 adb / 无线调试启动的（服务以 shell 身份跑），
    # 用 root 重启会把它切换成 root 模式，这里不擅自替用户改，只做提示
    if [ -n "$pids" ]; then
        first_pid=$(echo "$pids" | awk '{print $1}')
        suid=$(awk '/^Uid:/{print $2}' "/proc/$first_pid/status" 2>/dev/null)
        if [ -n "$suid" ] && [ "$suid" != "0" ]; then
            echo "Shizuku 是 adb 方式启动的，请在 Shizuku 里重新启动以同步权限"
            log "restart shizuku skipped: adb mode (uid=$suid)"
            return 1
        fi
        kill $pids 2>/dev/null
        sleep 1
    fi

    if [ -x "$starter" ]; then
        ( "$starter" --apk="$apk" >/dev/null 2>&1 & )
    else
        ( /system/bin/linker64 "$starter" --apk="$apk" >/dev/null 2>&1 & )
    fi

    sleep 2
    if shizuku_running; then
        set_flag pending_sync 0
        echo "Shizuku 已重启"
        log "restart shizuku ok"
        return 0
    fi
    echo "已发送启动指令，若仍显示未运行请手动打开 Shizuku"
    log "restart shizuku 未确认"
    return 1
}

# 供 WebUI 调用的 JSON 状态输出（dex 不可用时降级）
build_state() {
    ensure_dirs

    if dex_ready; then
        # 不能把整包 JSON 塞进变量再 printf：Android 单个参数上限 128KB，
        # 应用一多就会报 "printf: Argument list too long"。这里落盘再 cat。
        tmp="$DATA_DIR/.state.$$"
        probe state "$DATA_DIR" > "$tmp" 2>/dev/null
        # 末尾必须是 }，否则说明 dex 中途挂了，输出不完整，走降级
        if [ -s "$tmp" ] && [ "$(tail -c 1 "$tmp" 2>/dev/null)" = "}" ]; then
            cat "$tmp"
            rm -f "$tmp"
            return 0
        fi
        rm -f "$tmp"
        log "state 探测失败，使用降级输出"
    fi

    installed=0
    shizuku_installed && installed=1
    running=0
    shizuku_running && running=1

    printf '{"ok":0,"mode":"shell","enabled":%s,"autoNew":%s,"restartApp":%s,"autoSync":%s,"pendingSync":%s,"shizuku":{"installed":%s,"running":%s,"version":""},"apps":[' \
        "$(get_flag enabled 1)" "$(get_flag auto_new 1)" "$(get_flag restart_app 0)" \
        "$(get_flag auto_sync 1)" "$(get_flag pending_sync 0)" "$installed" "$running"

    first=1
    list_pkgs | while IFS= read -r pkg; do
        is_valid_pkg "$pkg" || continue
        sel=$(app_state "$pkg")
        case "$sel" in 0|1) ;; *) sel=-1 ;; esac
        [ "$first" = "1" ] || printf ','
        first=0
        printf '{"pkg":"%s","label":"%s","uid":0,"sys":0,"granted":-1,"selected":%s,"icon":""}' "$pkg" "$pkg" "$sel"
    done

    printf ']}'
}
