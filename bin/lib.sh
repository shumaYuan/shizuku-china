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

# 模块自带的官方 Shizuku 安装包（原样未修改）
SHIZUKU_APK_FILE=$MODDIR/shizuku/shizuku.apk
SHIZUKU_BUNDLED_VER=13.6.0
APP_PKG=com.aimujie.shizukucompat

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
    [ -f "$STATE_DIR/boot_start" ] || echo 1 > "$STATE_DIR/boot_start"
    [ -f "$STATE_DIR/keep_alive" ] || echo 1 > "$STATE_DIR/keep_alive"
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

# 探针：声明了 Shizuku 权限的应用（受包可见性影响，可能少）
list_pkgs_dex() {
    dex_ready || return 1
    out=$(probe pkgs)
    [ -n "$out" ] && printf '%s\n' "$out"
}

# 兜底：直接从 dumpsys package 全量扫，不受包可见性限制
list_pkgs_shell() {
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

# 第三来源：系统里的 packages.xml，权限声明在这里是全量的，
# 也不受 dumpsys 输出格式变化影响
list_pkgs_xml() {
    src=/data/system/packages.xml
    [ -r "$src" ] || return 1
    cache="$DATA_DIR/pkgs.cache"
    # packages.xml 有几 MB，awk 一遍要几百毫秒；文件没变就直接用上次结果
    if [ -s "$cache" ] && [ "$cache" -nt "$src" ] 2>/dev/null; then
        cat "$cache"
        return 0
    fi
    awk -v perm="$PERM" -v self="$SHIZUKU_PKG" '
        /<package name="/ {
            pkg = $0
            sub(/.*<package name="/, "", pkg)
            sub(/".*/, "", pkg)
        }
        index($0, perm) > 0 && pkg != "" && pkg != self { print pkg }
    ' "$src" | sort -u > "$cache.tmp" 2>/dev/null && mv -f "$cache.tmp" "$cache" && cat "$cache"
}

# 系统里真正被授予该权限的包（runtime-permissions.xml 是权威记录）
list_granted_xml() {
    for f in /data/system/users/*/runtime-permissions.xml; do
        [ -r "$f" ] || continue
        awk -v perm="$PERM" '
            /<pkg name="/ {
                pkg = $0
                sub(/.*<pkg name="/, "", pkg)
                sub(/".*/, "", pkg)
            }
            index($0, perm) > 0 && index($0, "granted=\"true\"") > 0 && pkg != "" { print pkg }
        ' "$f"
    done
    if [ -r /data/system/packages.xml ]; then
        awk -v perm="$PERM" '
            /<package name="/ {
                pkg = $0
                sub(/.*<package name="/, "", pkg)
                sub(/".*/, "", pkg)
            }
            index($0, perm) > 0 && index($0, "granted=\"true\"") > 0 && pkg != "" { print pkg }
        ' /data/system/packages.xml
    fi | sort -u
}

# 探针拿不到正确的 running/granted（root 跑 app_process 时 userId 是 USER_NULL，
# checkPermission 会一直返回 DENIED），这里用 shell 侧的真实数据把 JSON 修回来
patch_state() {
    f=$1
    [ -s "$f" ] || return 0

    if shizuku_running; then
        sed -i 's/"running":0/"running":1/' "$f" 2>/dev/null
    fi

    granted=$(list_granted_xml 2>/dev/null | sed '/^[[:space:]]*$/d' | sort -u)
    [ -n "$granted" ] || return 0

    set --
    for p in $granted; do
        is_valid_pkg "$p" || continue
        set -- "$@" -e "s/\({\"pkg\":\"$p\",[^{}]*\"granted\":\)0/\11/"
    done
    [ $# -gt 0 ] && sed -i "$@" "$f" 2>/dev/null
    return 0
}

# 多来源取并集：任何一个来源漏掉的应用都会被补回来
list_pkgs() {
    {
        list_pkgs_dex 2>/dev/null
        list_pkgs_shell 2>/dev/null
        list_pkgs_xml 2>/dev/null
    } | sed '/^[[:space:]]*$/d' | sort -u
}

# 系统里所有用户（含分身/工作资料）
user_ids() {
    ids=$(pm list users 2>/dev/null | sed -n 's/.*UserInfo{\([0-9][0-9]*\):.*/\1/p' | tr '\n' ' ')
    if [ -n "$ids" ]; then
        echo "$ids"
    else
        echo 0
    fi
}

# ------------------------------------------------------------ 授权

grant_pkg() {
    # $1 = 包名；对每个用户都授一次（分身 / 工作资料里的同名应用也能覆盖）
    ok=1
    last=""
    for u in $(user_ids); do
        if last=$(pm grant --user "$u" "$1" "$PERM" 2>&1); then
            ok=0
        fi
    done
    [ "$ok" = "0" ] && return 0
    log "grant 失败 $1: $last"
    return 1
}

revoke_pkg() {
    ok=1
    last=""
    for u in $(user_ids); do
        if last=$(pm revoke --user "$u" "$1" "$PERM" 2>&1); then
            ok=0
        fi
    done
    [ "$ok" = "0" ] && return 0
    log "revoke 失败 $1: $last"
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
    ps -A 2>/dev/null | grep -E "shizuku_server|moe\.shizuku\.server" | grep -v grep >/dev/null 2>&1 && return 0
    # 服务端会往 servicemanager 注册 binder，ps 被限制时用这个兜底
    service list 2>/dev/null | grep -q "shizuku" && return 0
    return 1
}

# 内置 APK 的字节数
apk_bytes() {
    wc -c < "$1" 2>/dev/null | tr -d ' \r\n'
}

# Shizuku 的 base.apk 路径
shizuku_apk_path() {
    pm path "$SHIZUKU_PKG" 2>/dev/null | head -n 1 | sed 's/^package://' | tr -d ' \r\n'
}

# 启动器候选路径：系统登记的 native 库目录 → APK 同级 lib/<abi> → 模块自带的起步器
# 有的系统装完 APK 不解压 native 库，legacyNativeLibraryDir 根本不存在，
# 只认那一条就会报「找不到 Shizuku 启动器」，所以这里给多个候选，
# 并且模块里直接内置了 libshizuku.so，任何情况下都能启动服务
starter_candidates() {
    apk=$1
    [ -n "$apk" ] || return 1
    libdir=$(dumpsys package "$SHIZUKU_PKG" 2>/dev/null | grep -m1 "legacyNativeLibraryDir=" | sed 's/.*legacyNativeLibraryDir=//' | tr -d ' \r\n')
    for d in "$libdir" "$(dirname "$apk")/lib/arm64" "$(dirname "$apk")/lib/arm64-v8a" "$(dirname "$apk")/lib"; do
        [ -n "$d" ] || continue
        [ -f "$d/libshizuku.so" ] && echo "$d/libshizuku.so"
    done

    case "$(getprop ro.product.cpu.abi)" in
        arm64*)  e=arm64 ;;
        armeabi*|arm*) e=arm ;;
        x86_64*) e=x86_64 ;;
        x86*)    e=x86 ;;
        *) e= ;;
    esac
    src="$MODDIR/bin/starter/$e/libshizuku.so"
    if [ -n "$e" ] && [ -f "$src" ]; then
        # /data/local/tmp 在 shell 域，su 一定能执行；不行再直接跑模块里的
        dst="/data/local/tmp/shizuku_starter"
        if cp -f "$src" "$dst" 2>/dev/null; then
            chmod 755 "$dst" 2>/dev/null
            restorecon "$dst" 2>/dev/null
            echo "$dst"
        fi
        echo "$src"
    fi
}

# 诊断用：第一个候选
shizuku_libdir() {
    starter_candidates "$1" 2>/dev/null | head -n 1 | xargs -r dirname 2>/dev/null
}

# 三种安装方式，依次尝试；都失败才返回 1
_pm_install_stdin() {
    apk=$1
    size=$(apk_bytes "$apk")
    [ -n "$size" ] && [ "$size" -gt 0 ] 2>/dev/null || return 1
    log "pm install（stdin，$size 字节）"
    out=$(pm install -r -g -t --user 0 -S "$size" < "$apk" 2>&1)
    echo "$out" >> "$LOG_FILE"
    case "$out" in
        *Success*|*success*) return 0 ;;
    esac
    log "stdin 安装返回：$(echo "$out" | tr '\n' ' ' | cut -c1-200)"
    return 1
}

_pm_install_file() {
    apk=$1
    tmp=/data/local/tmp/shizuku_compat_$$.apk
    cp -f "$apk" "$tmp" 2>/dev/null || return 1
    chmod 0644 "$tmp" 2>/dev/null
    restorecon "$tmp" >/dev/null 2>&1
    log "pm install（临时文件）"
    out=$(pm install -r -g -t --user 0 "$tmp" 2>&1)
    echo "$out" >> "$LOG_FILE"
    rm -f "$tmp" 2>/dev/null
    case "$out" in
        *Success*|*success*) return 0 ;;
    esac
    log "临时文件安装返回：$(echo "$out" | tr '\n' ' ' | cut -c1-200)"
    return 1
}

_pm_install_skipverify() {
    apk=$1
    size=$(apk_bytes "$apk")
    [ -n "$size" ] && [ "$size" -gt 0 ] 2>/dev/null || return 1
    log "pm install（跳过校验）"
    out=$(pm install -r -g -t --user 0 --skip-verification -S "$size" < "$apk" 2>&1)
    echo "$out" >> "$LOG_FILE"
    case "$out" in
        *Success*|*success*) return 0 ;;
    esac
    log "跳过校验安装返回：$(echo "$out" | tr '\n' ' ' | cut -c1-200)"
    return 1
}

# 只关掉桌面的启动入口，包本身和它的 ContentProvider 必须留着：
# 客户端应用是靠 Shizuku 包里的 provider 拿到服务 binder 的，包删了谁都连不上
hide_shizuku_icon() {
    [ "$(get_flag hide_icon 1)" = "1" ] || return 0

    # 把包里所有 Activity / Alias 都关掉：只关 resolve-activity 返回的那一个，
    # 有多个入口或启动器缓存图标时会残留桌面图标
    comps=$(dumpsys package "$SHIZUKU_PKG" 2>/dev/null | grep -o "$SHIZUKU_PKG/[A-Za-z0-9_.]*" | sort -u)
    [ -n "$comps" ] || comps=$(cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER "$SHIZUKU_PKG" 2>/dev/null | tail -n 1)

    echo "$comps" > "$STATE_DIR/hidden_activity" 2>/dev/null
    while IFS= read -r c; do
        case "$c" in
            *Activity|*Alias) pm disable --user 0 "$c" >/dev/null 2>&1 ;;
        esac
    done <<EOF
$comps
EOF
    restart_launcher
    log "已隐藏 Shizuku 桌面入口：$(echo "$comps" | tr '\n' ' ')"
    return 0
}

# 关掉启动器让它立刻重绘，不然图标要等下次重启桌面才消失
restart_launcher() {
    for p in $(pm list packages 2>/dev/null | sed 's/^package://' | grep -i "launcher"); do
        am force-stop "$p" >/dev/null 2>&1
    done
    return 0
}

sync_shizuku_icon() {
    if [ "$(get_flag hide_icon 1)" = "1" ]; then
        hide_shizuku_icon
    else
        show_shizuku_icon
    fi
}

# 把慢活丢到后台，WebUI 立即返回，按钮不再等十几秒
background() {
    ( "$@" >/dev/null 2>&1 </dev/null & )
    return 0
}

# 需要图标回来时把启动入口重新打开
show_shizuku_icon() {
    [ "$(get_flag hide_icon 1)" = "1" ] && return 0
    # 之前隐藏过就按记录恢复
    if [ -s "$STATE_DIR/hidden_activity" ]; then
        while IFS= read -r act; do
            [ -n "$act" ] || continue
            pm enable --user 0 "$act" >/dev/null 2>&1
        done < "$STATE_DIR/hidden_activity"
        rm -f "$STATE_DIR/hidden_activity" 2>/dev/null
        restart_launcher
        log "已恢复 Shizuku 桌面入口"
        return 0
    fi
    # 没有记录：把所有 Activity 组件都 enable 一遍（不会影响 provider 和权限）
    dumpsys package "$SHIZUKU_PKG" 2>/dev/null | grep -o "$SHIZUKU_PKG/[A-Za-z0-9_.]*" | sort -u \
        | while IFS= read -r c; do
            case "$c" in *Activity*) pm enable --user 0 "$c" >/dev/null 2>&1 ;; esac
        done
    return 0
}

# 状态缓存立刻失效（改过授权/开关之后调用）
invalidate_state() {
    rm -f "$DATA_DIR/state.json" 2>/dev/null
    return 0
}

# 桌面版控制台：和 WebUI 同一套页面、同一个数据目录，走 root 直接跑命令
app_installed() {
    [ -n "$(pm path "$APP_PKG" 2>/dev/null)" ]
}

install_companion_app() {
    app_installed && return 0
    apk="$MODDIR/app/shizuku-compat-app.apk"
    [ -f "$apk" ] || apk=/data/adb/modules/shizuku_compat/app/shizuku-compat-app.apk
    [ -f "$apk" ] || apk=/data/adb/modules_update/shizuku_compat/app/shizuku-compat-app.apk
    [ -f "$apk" ] || { log "桌面版 APK 缺失"; return 1; }

    size=$(apk_bytes "$apk")
    log "安装桌面版：$apk（$size 字节）"
    if [ -n "$size" ] && [ "$size" -gt 0 ] 2>/dev/null; then
        out=$(pm install -r -g -t --user 0 -S "$size" < "$apk" 2>&1)
        echo "$out" >> "$LOG_FILE"
        case "$out" in
            *Success*|*success*) log "桌面版已安装（stdin）"; return 0 ;;
        esac
    fi

    tmp=/data/local/tmp/shizuku_compat_app.apk
    if cp -f "$apk" "$tmp" 2>/dev/null; then
        chmod 0644 "$tmp" 2>/dev/null
        restorecon "$tmp" >/dev/null 2>&1
        out=$(pm install -r -g -t --user 0 "$tmp" 2>&1)
        echo "$out" >> "$LOG_FILE"
        rm -f "$tmp" 2>/dev/null
        case "$out" in
            *Success*|*success*) log "桌面版已安装（临时文件）"; return 0 ;;
        esac
    fi

    # 换过签名（比如重新打包）时覆盖安装会失败，先卸掉旧版再装
    if tail -n 30 "$LOG_FILE" 2>/dev/null | grep -qE "UPDATE_INCOMPATIBLE|signatures do not match|INCONSISTENT_CERTIFICATES"; then
        log "桌面版签名不一致，卸载旧版后重装"
        pm uninstall --user 0 "$APP_PKG" >/dev/null 2>&1
        sleep 1
        out=$(pm install -r -g -t --user 0 "$apk" 2>&1)
        echo "$out" >> "$LOG_FILE"
        case "$out" in
            *Success*|*success*) log "桌面版已重装"; return 0 ;;
        esac
    fi

    log "桌面版安装失败"
    return 1
}

# 安装模块自带的官方 Shizuku；$1=1 表示已装也强制覆盖安装
install_shizuku_apk() {
    force=${1:-0}
    apk=$SHIZUKU_APK_FILE
    # 兼容模块还没合并到 modules 的情况
    [ -f "$apk" ] || apk=/data/adb/modules/shizuku_compat/shizuku/shizuku.apk
    [ -f "$apk" ] || apk=/data/adb/modules_update/shizuku_compat/shizuku/shizuku.apk
    [ -f "$apk" ] || { log "内置 APK 缺失：$SHIZUKU_APK_FILE"; return 1; }

    if [ "$force" != "1" ] && shizuku_installed; then
        return 0
    fi

    log "安装内置 Shizuku：$apk（$(apk_bytes "$apk") 字节，force=$force）"

    _pm_install_stdin "$apk" && { log "安装成功（stdin）"; return 0; }
    _pm_install_file "$apk" && { log "安装成功（临时文件）"; return 0; }
    _pm_install_skipverify "$apk" && { log "安装成功（跳过校验）"; return 0; }

    # Play 版和 GitHub 版签名可能不同，覆盖安装会一直报 UPDATE_INCOMPATIBLE，
    # 这种情况卸掉旧的再装模块自带的这份
    if tail -n 40 "$LOG_FILE" 2>/dev/null | grep -qE "UPDATE_INCOMPATIBLE|signatures do not match|INCONSISTENT_CERTIFICATES"; then
        log "签名不一致，卸载旧包后重装"
        pm uninstall --user 0 "$SHIZUKU_PKG" >/dev/null 2>&1
        sleep 1
        _pm_install_stdin "$apk" && { log "卸载后安装成功"; return 0; }
    fi

    log "内置 Shizuku 安装失败（三种方式都没成功）"
    return 1
}

# 没装 Shizuku 就用模块内置的官方 APK 装上
ensure_shizuku() {
    if shizuku_installed; then
        sync_shizuku_icon
        return 0
    fi

    # 并发保护：service.sh / boot-completed.sh / 守护进程可能同时想装
    if mkdir "$DATA_DIR/install.lock" 2>/dev/null; then
        install_shizuku_apk 0
        sync_shizuku_icon
        rmdir "$DATA_DIR/install.lock" 2>/dev/null
        i=0
        while [ $i -lt 10 ]; do
            shizuku_installed && return 0
            sleep 1
            i=$((i + 1))
        done
        return 1
    fi

    i=0
    while [ $i -lt 30 ]; do
        shizuku_installed && return 0
        sleep 1
        i=$((i + 1))
    done
    return 1
}

# 已经在跑就什么都不做，没跑就拉起来
start_shizuku() {
    shizuku_running && return 0
    restart_shizuku
}

# 常驻保活：Shizuku 被关掉、被系统杀掉，下一轮自动拉回来
keep_shizuku_alive() {
    if shizuku_running; then
        echo 1 > "$STATE_DIR/service_seen" 2>/dev/null
        return 0
    fi

    [ "$(get_flag keep_alive 1)" = "1" ] || return 0

    # 没开"开机自启"、这一次开机也从没跑起来过，就不主动拉
    seen=$(cat "$STATE_DIR/service_seen" 2>/dev/null | tr -d ' \r\n')
    if [ "$(get_flag boot_start 1)" != "1" ] && [ "$seen" != "1" ]; then
        return 0
    fi

    ensure_shizuku || return 1

    log "检测到 Shizuku 未运行，自动拉起"
    restart_shizuku >/dev/null 2>&1
    if shizuku_running; then
        echo 1 > "$STATE_DIR/service_seen" 2>/dev/null
        set_flag pending_sync 0
        log "自动拉起成功"
        return 0
    fi
    log "自动拉起失败"
    return 1
}

# 开机自动启动（受 boot_start 开关控制）
boot_shizuku() {
    [ "$(get_flag boot_start 1)" = "1" ] || return 0
    ensure_shizuku || return 1

    if ! shizuku_running; then
        log "开机自动启动 Shizuku"
        restart_shizuku >/dev/null 2>&1
    fi

    if shizuku_running; then
        echo 1 > "$STATE_DIR/service_seen" 2>/dev/null
        set_flag pending_sync 0
        return 0
    fi
    return 1
}

# 重启 Shizuku 服务：让它在启动时重新读取运行时权限，授权立刻同步到 Shizuku 列表
restart_shizuku() {
    ensure_shizuku || { echo "Shizuku 未安装且内置包不可用"; return 1; }

    pm enable --user 0 "$SHIZUKU_PKG" >/dev/null 2>&1

    apk=$(shizuku_apk_path)
    if [ -z "$apk" ] || [ ! -f "$apk" ]; then
        echo "未安装 Shizuku"
        return 1
    fi

    cands=$(starter_candidates "$apk")
    if [ -z "$cands" ]; then
        echo "找不到 Shizuku 启动器"
        log "starter missing: apk=$apk abi=$(getprop ro.product.cpu.abi)"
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

    # 依次试每个候选启动器；同一个启动器再用两种参数写法，
    # 参数形式在不同版本间有过变化（--apk=path / --apk path）
    while IFS= read -r starter; do
        [ -n "$starter" ] || continue
        log "尝试启动器：$starter"
        if [ -x "$starter" ]; then
            ( "$starter" --apk="$apk" >>"$LOG_FILE" 2>&1 & )
        else
            log "启动器没有执行位，改用 linker64"
            ( /system/bin/linker64 "$starter" --apk="$apk" >>"$LOG_FILE" 2>&1 & )
        fi
        sleep 3
        shizuku_running && break

        log "失败，再用空格参数试一次：$starter"
        ( "$starter" --apk "$apk" >>"$LOG_FILE" 2>&1 & )
        sleep 2
        shizuku_running && break

        if [ -x /system/bin/su ]; then
            log "再经 su 试一次：$starter"
            ( /system/bin/su -c "$starter --apk=$apk" >>"$LOG_FILE" 2>&1 & )
            sleep 3
            shizuku_running && break
        fi
    done <<EOF
$cands
EOF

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

# 诊断信息：手机上出问题时，把这段发出来就能定位
diag_report() {
    echo "shizuku兼容 · 诊断"
    echo "时间：$(date '+%m-%d %H:%M:%S')"
    echo "机型：$(getprop ro.product.brand) $(getprop ro.product.model)"
    echo "系统：Android $(getprop ro.build.version.release)（SDK $(getprop ro.build.version.sdk)）"
    echo "ABI：$(getprop ro.product.cpu.abi) / $(getprop ro.product.cpu.abilist)"
    echo "SELinux：$(getenforce 2>/dev/null || echo 未知)"
    echo "uid：$(id -u 2>/dev/null)"
    echo "模块目录：$MODDIR"
    if [ -f "$SHIZUKU_APK_FILE" ]; then
        echo "内置 APK：存在，$(apk_bytes "$SHIZUKU_APK_FILE") 字节"
    else
        echo "内置 APK：缺失（$SHIZUKU_APK_FILE）"
    fi

    apk=$(shizuku_apk_path)
    if [ -n "$apk" ]; then
        echo "Shizuku 包：已安装（模块自带的这份，卸载后会自动补装）"
        echo "  路径：$apk"
        cands=$(starter_candidates "$apk")
        if [ -n "$cands" ]; then
            echo "启动器：可用"
            echo "$cands" | sed 's/^/  - /'
        else
            echo "启动器：缺失（系统没解压 native 库，模块自带起步器也没找到）"
        fi
    else
        echo "Shizuku 包：未安装（pm path 为空）"
    fi

    echo "服务进程：$(pidof shizuku_server 2>/dev/null || echo 无)"
    echo "用户：$(user_ids)"
    echo "探针识别：$(list_pkgs_dex 2>/dev/null | wc -l | tr -d ' ') 个"
    echo "dumpsys 识别：$(list_pkgs_shell 2>/dev/null | wc -l | tr -d ' ') 个"
    echo "packages.xml 识别：$(list_pkgs_xml 2>/dev/null | wc -l | tr -d ' ') 个"
    echo "开关：boot_start=$(get_flag boot_start 1) keep_alive=$(get_flag keep_alive 1)"
    echo "----- 最近日志 -----"
    tail -n 20 "$LOG_FILE" 2>/dev/null
}

# 把 dumpsys 扫到、但 dex 没返回的应用补进 state JSON
merge_missing_apps() {
    tmp=$1
    grep -o '"pkg":"[^"]*"' "$tmp" 2>/dev/null | sed 's/^"pkg":"//; s/"$//' | sort -u > "$tmp.have" 2>/dev/null
    [ -s "$tmp.have" ] || { rm -f "$tmp.have"; return 0; }

    src=$(list_pkgs_xml 2>/dev/null)
    [ -n "$src" ] || src=$(list_pkgs_shell 2>/dev/null)
    printf '%s\n' "$src" | sed '/^[[:space:]]*$/d' | sort -u \
        | grep -Fxv -f "$tmp.have" > "$tmp.miss" 2>/dev/null
    [ -s "$tmp.miss" ] || { rm -f "$tmp.have" "$tmp.miss"; return 0; }

    size=$(wc -c < "$tmp" | tr -d ' \r\n')
    head -c $((size - 2)) "$tmp" > "$tmp.new" 2>/dev/null || { rm -f "$tmp.have" "$tmp.miss" "$tmp.new"; return 0; }

    while IFS= read -r p; do
        is_valid_pkg "$p" || continue
        sel=$(app_state "$p")
        case "$sel" in 0|1) ;; *) sel=-1 ;; esac
        gr=-1
        case "$(pm check-permission "$PERM" "$p" 2>/dev/null)" in
            *granted*) gr=1 ;;
            *denied*)  gr=0 ;;
        esac
        printf ',{"pkg":"%s","label":"%s","uid":0,"sys":0,"granted":%s,"selected":%s,"icon":""}' "$p" "$p" "$gr" "$sel" >> "$tmp.new"
        log "state 补入应用：$p"
    done < "$tmp.miss"

    printf ']}' >> "$tmp.new"
    mv -f "$tmp.new" "$tmp"
    rm -f "$tmp.have" "$tmp.miss"
}

# 供 WebUI 调用的 JSON 状态输出（带缓存，避免每次切页都重扫应用）
build_state() {
    ensure_dirs
    force=${1:-}
    cache="$DATA_DIR/state.json"

    # 20 秒内的缓存直接吐，切页面不再等 app_process + 包扫描
    if [ "$force" != "force" ] && [ -s "$cache" ]; then
        m=$(stat -c %Y "$cache" 2>/dev/null || echo 0)
        now=$(date +%s 2>/dev/null || echo 0)
        if [ "$m" -gt 0 ] 2>/dev/null && [ $((now - m)) -lt 20 ] 2>/dev/null; then
            cat "$cache"
            return 0
        fi
    fi

    tmp="$DATA_DIR/.state.$$"

    if dex_ready; then
        # 不能把整包 JSON 塞进变量再 printf：Android 单个参数上限 128KB，
        # 应用一多就会报 "printf: Argument list too long"。这里落盘再 cat。
        probe state "$DATA_DIR" > "$tmp" 2>/dev/null
        # 末尾必须是 }，否则说明 dex 中途挂了，输出不完整，走降级
        if [ -s "$tmp" ] && [ "$(tail -c 1 "$tmp" 2>/dev/null)" = "}" ]; then
            merge_missing_apps "$tmp"
            patch_state "$tmp"
            mv -f "$tmp" "$cache"
            cat "$cache"
            return 0
        fi
        rm -f "$tmp"
        log "state 探测失败，使用降级输出"
    fi

    installed=0
    shizuku_installed && installed=1
    running=0
    shizuku_running && running=1

    {
        printf '{"ok":0,"mode":"shell","enabled":%s,"autoNew":%s,"restartApp":%s,"autoSync":%s,"pendingSync":%s,"shizuku":{"installed":%s,"running":%s,"version":""},"apps":[' \
            "$(get_flag enabled 1)" "$(get_flag auto_new 1)" "$(get_flag restart_app 0)" \
            "$(get_flag auto_sync 1)" "$(get_flag pending_sync 0)" "$installed" "$running"

        first=1
        while IFS= read -r pkg; do
            is_valid_pkg "$pkg" || continue
            sel=$(app_state "$pkg")
            case "$sel" in 0|1) ;; *) sel=-1 ;; esac
            [ "$first" = "1" ] || printf ','
            first=0
            printf '{"pkg":"%s","label":"%s","uid":0,"sys":0,"granted":-1,"selected":%s,"icon":""}' "$pkg" "$pkg" "$sel"
        done <<EOF
$(list_pkgs)
EOF
        printf ']}'
    } > "$tmp"

    patch_state "$tmp"
    mv -f "$tmp" "$cache"
    cat "$cache"
}
