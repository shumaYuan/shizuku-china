#!/system/bin/sh
# ============================================================
#  shizuku兼容 · WebUI 后端入口
#  所有 WebUI 的读写都通过这里，参数都做过校验
# ============================================================

SELF_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
. "$SELF_DIR/lib.sh"

cmd=$1
shift 2>/dev/null

case "$cmd" in

    # 完整状态（含应用名、包名、图标 base64、授权状态）
    state)
        ensure_dirs
        build_state
        ;;

    # 开关：set enabled 1 / set auto_new 0 / set restart_app 1
    set)
        key=$1
        val=$2
        case "$key" in
            enabled|auto_new|restart_app|auto_sync|interval|boot_start|keep_alive|hide_icon)
                if [ "$key" = "interval" ]; then
                    case "$val" in
                        ''|*[!0-9]*) echo "bad"; exit 2 ;;
                    esac
                    [ "$val" -ge 10 ] 2>/dev/null || val=10
                    [ "$val" -le 3600 ] 2>/dev/null || val=3600
                    echo "$val" > "$STATE_DIR/interval"
                else
                    set_flag "$key" "$val"
                fi
                if [ "$key" = "enabled" ] && [ "$val" = "1" ]; then
                    # 授权是慢活（每个应用一次 pm grant），丢后台，别卡住按钮
                    background apply_all
                fi
                if [ "$key" = "hide_icon" ]; then
                    if [ "$val" = "1" ]; then hide_shizuku_icon; else show_shizuku_icon; fi
                fi
                echo "ok"
                ;;
            *)
                echo "bad"; exit 2
                ;;
        esac
        ;;

    # 单个应用：setapp com.foo 1
    setapp)
        pkg=$1
        val=$2
        is_valid_pkg "$pkg" || { echo "bad"; exit 2; }
        case "$val" in
            0|1) ;;
            *) echo "bad"; exit 2 ;;
        esac

        ensure_dirs
        old=$(app_state "$pkg")
        set_app_state "$pkg" "$val"

        if [ "$val" = "1" ]; then
            if shizuku_installed; then
                grant_pkg "$pkg"
                [ "$(get_flag restart_app 0)" = "1" ] && restart_pkg "$pkg"
            fi
        else
            if shizuku_installed; then
                revoke_pkg "$pkg"
            fi
        fi
        # Shizuku 只在启动时读权限，改动后需要它重启才能同步
        if [ "$old" != "$val" ] && shizuku_running; then
            set_flag pending_sync 1
        fi
        echo "ok"
        ;;

    # 全选 / 全不选：setall 1
    setall)
        val=$1
        case "$val" in
            0|1) ;;
            *) echo "bad"; exit 2 ;;
        esac

        ensure_dirs
        set_all_bg() {
            list_pkgs | while IFS= read -r pkg; do
                is_valid_pkg "$pkg" || continue
                set_app_state "$pkg" "$1"
                if shizuku_installed; then
                    if [ "$1" = "1" ]; then grant_pkg "$pkg"; else revoke_pkg "$pkg"; fi
                fi
            done
            [ "$1" = "1" ] && [ "$(get_flag restart_app 0)" = "1" ] && list_pkgs | while IFS= read -r pkg; do
                is_valid_pkg "$pkg" && restart_pkg "$pkg"
            done
            shizuku_running && set_flag pending_sync 1
            invalidate_state
        }
        background set_all_bg "$val"
        echo "ok"
        ;;

    # 立即重新校验一遍授权
    apply)
        ensure_dirs
        background apply_all
        echo "ok"
        ;;

    # 清掉图标缓存并重新扫描
    refresh)
        ensure_dirs
        rm -rf "$ICON_DIR"
        mkdir -p "$ICON_DIR"
        build_state force
        ;;

    # 轻量开关状态（不进 dex，用于新增的内置 Shizuku 开关）
    flags)
        ensure_dirs
        apk=0; [ -f "$SHIZUKU_APK_FILE" ] && apk=1
        inst=0; shizuku_installed && inst=1
        printf '{"bootStart":%s,"keepAlive":%s,"apk":%s,"installed":%s,"bundled":"%s"}' \
            "$(get_flag boot_start 1)" "$(get_flag keep_alive 1)" "$apk" "$inst" "$SHIZUKU_BUNDLED_VER"
        ;;

    # 诊断：把环境、APK、包状态、启动器和最近日志一次打印出来
    diag)
        ensure_dirs
        diag_report
        ;;

    # 一键修复：强制重装内置 Shizuku，再拉起服务
    repair)
        ensure_dirs
        rm -rf "$DATA_DIR/install.lock" 2>/dev/null
        log "WebUI 触发一键修复"
        echo "== 重新安装内置 Shizuku =="
        install_shizuku_apk 1
        install_companion_app
        hide_shizuku_icon
        invalidate_state
        echo
        echo "== 启动 Shizuku =="
        restart_shizuku
        echo
        diag_report
        ;;

    # 启用内置 Shizuku：只用模块里的文件拉起服务，不往桌面装东西
    enable-embedded|install-shizuku)
        ensure_dirs
        set_flag hide_icon 1
        hide_shizuku_icon
        echo "使用模块内置的 Shizuku 13.6.0 启动服务，桌面不会出现任何图标"
        restart_shizuku
        if shizuku_running; then
            echo "Shizuku 已在运行"
        else
            echo "没起来，点「诊断 / 一键修复」看具体原因"
        fi
        invalidate_state
        ;;

    # 重启 Shizuku 服务，让授权立刻同步
    restart-shizuku)
        # 启动要依次试多个启动器，可能十几秒，不能卡住前端
        background restart_shizuku
        echo "已发送启动指令"
        ;;

    # 赞赏码弹窗：hit 每次进页面调用一次；never 表示以后不再弹
    donate)
        ensure_dirs
        case "$1" in
            hit)
                if [ "$(get_flag donate_never 0)" = "1" ]; then
                    printf '{"never":1,"show":0}'
                    exit 0
                fi
                c=$(cat "$STATE_DIR/donate_count" 2>/dev/null | tr -d ' \r\n')
                case "$c" in
                    ''|*[!0-9]*) c=0 ;;
                esac
                c=$((c + 1))
                echo "$c" > "$STATE_DIR/donate_count"
                # 第 1 次弹，之后每两次弹一次
                if [ $((c % 2)) -eq 1 ]; then
                    s=1
                else
                    s=0
                fi
                printf '{"never":0,"show":%s,"count":%s}' "$s" "$c"
                ;;
            never)
                set_flag donate_never 1
                echo "ok"
                ;;
            *)
                echo "bad"
                exit 2
                ;;
        esac
        ;;

    # 清空日志
    clearlog)
        : > "$LOG_FILE"
        echo "ok"
        ;;

    # 查看最近日志
    log)
        trim_log
        tail -n 120 "$LOG_FILE" 2>/dev/null
        ;;

    *)
        echo "unknown"
        exit 2
        ;;
esac
