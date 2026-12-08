#!/usr/bin/env bash
# 系统默认设置与初始 distfeeds。

fix_default_set() {
    # 替换默认主题依赖，并注入系统设置和目标平台通用补丁。
    if [ -d "$BUILD_DIR/feeds/luci/collections/" ]; then
        find "$BUILD_DIR/feeds/luci/collections/" -type f -name "Makefile" -exec sed -i "s/luci-theme-bootstrap/luci-theme-$THEME_SET/g" {} \;
    fi

    install -Dm544 "$BASE_PATH/files/uci-defaults/991_custom_settings" "$BUILD_DIR/package/base-files/files/etc/uci-defaults/991_custom_settings"
    local wifi_defaults_path="$BUILD_DIR/package/base-files/files/etc/uci-defaults/992_set-wifi-uci.sh"
    if is_vikingyfy_owrt_build; then
        local wifi_detect_path="$BUILD_DIR/package/network/config/wifi-scripts/files/etc/hotplug.d/ieee80211/10-wifi-detect"
        local mac80211_uc_path="$BUILD_DIR/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
        local mac80211_patch_path="$BASE_PATH/patches/vikingyfy-mac80211-early-wifi-defaults.patch"
        local wifi_hotplug_count

        if [[ ! -f "$wifi_detect_path" ]]; then
            echo "错误：VIKINGYFY owrt 缺少预期的 IEEE 802.11 热插拔脚本：$wifi_detect_path" >&2
            return 1
        fi

        wifi_hotplug_count=$(grep -Ec '^[[:space:]]*\[ "\$\{ACTION\}" = "add" \] && \[ -f /etc/board\.json \] && /sbin/wifi config --hotplug$' "$wifi_detect_path" || true)
        if [[ "$wifi_hotplug_count" != "1" ]]; then
            echo "错误：VIKINGYFY owrt 的 IEEE 802.11 热插拔流程与预期不符，拒绝安装早期 Wi-Fi 默认值。" >&2
            return 1
        fi

        if [[ ! -f "$mac80211_uc_path" ]]; then
            echo "错误：VIKINGYFY owrt 缺少预期的无线生成脚本：$mac80211_uc_path" >&2
            return 1
        fi

        if [[ ! -f "$mac80211_patch_path" ]]; then
            echo "错误：缺少 VIKINGYFY Wi-Fi 默认值补丁：$mac80211_patch_path" >&2
            return 1
        fi

        if ! patch --reverse --force --fuzz=0 --dry-run -d "$BUILD_DIR" -p1 <"$mac80211_patch_path" >/dev/null 2>&1; then
            if ! patch --batch --forward --fuzz=0 --dry-run -d "$BUILD_DIR" -p1 <"$mac80211_patch_path" >/dev/null ||
                ! patch --batch --forward --fuzz=0 -d "$BUILD_DIR" -p1 <"$mac80211_patch_path" >/dev/null; then
                echo "错误：VIKINGYFY owrt mac80211.uc 早期 Wi-Fi 默认值补丁无法零模糊应用：$mac80211_patch_path" >&2
                return 1
            fi
        fi

        if ! awk '
            /cfg\.commit\('\''wireless'\''\)/ { commit_line = NR; commits++ }
            /\/usr\/libexec\/992_set-wifi-uci\.sh'\'', '\''--hotplug'\''/ { hook_line = NR; hooks++ }
            hook_line && !ret_after_hook && /^[[:space:]]*return 0;[[:space:]]*$/ { ret_after_hook = NR }
            /ARGV\[0\] == '\''--deferred'\''/ { deferred_line = NR }
            /let result = generate\(\);/ { gen_call = NR }
            /config\.change/ { notify_line = NR }
            /^[[:space:]]*retry_hotplug\(bus\);/ { retry_line = NR }
            END {
                exit !(commits == 1 && hooks == 1 && commit_line && hook_line && ret_after_hook &&
                    deferred_line && gen_call && notify_line && retry_line &&
                    commit_line < hook_line && hook_line < ret_after_hook &&
                    ret_after_hook < deferred_line && deferred_line < gen_call &&
                    gen_call < notify_line && notify_line < retry_line)
            }
        ' "$mac80211_uc_path"; then
            echo "错误：VIKINGYFY mac80211.uc 早期 Wi-Fi 默认值钩子时序与预期不符。" >&2
            return 1
        fi

        install -Dm755 "$BASE_PATH/files/uci-defaults/992_set-wifi-uci.sh" "$BUILD_DIR/package/base-files/files/usr/libexec/992_set-wifi-uci.sh"
        rm -f "$wifi_defaults_path"
    else
        install -Dm544 "$BASE_PATH/files/uci-defaults/992_set-wifi-uci.sh" "$wifi_defaults_path"
    fi

    if [ -f "$BUILD_DIR/package/emortal/autocore/files/tempinfo" ]; then
        if [ -f "$BASE_PATH/files/misc/tempinfo" ]; then
            \cp -f "$BASE_PATH/files/misc/tempinfo" "$BUILD_DIR/package/emortal/autocore/files/tempinfo"
        fi
    fi
}

install_opkg_distfeeds() {
    local emortal_def_dir="$BUILD_DIR/package/emortal/default-settings"
    local distfeeds_conf="$emortal_def_dir/files/99-distfeeds.conf"

    if [ -d "$emortal_def_dir" ] && [ ! -f "$distfeeds_conf" ]; then
        cat <<'EOF' >"$distfeeds_conf"
src/gz openwrt_base https://downloads.immortalwrt.org/releases/24.10-SNAPSHOT/packages/aarch64_cortex-a53/base/
src/gz openwrt_luci https://downloads.immortalwrt.org/releases/24.10-SNAPSHOT/packages/aarch64_cortex-a53/luci/
src/gz openwrt_packages https://downloads.immortalwrt.org/releases/24.10-SNAPSHOT/packages/aarch64_cortex-a53/packages/
src/gz openwrt_routing https://downloads.immortalwrt.org/releases/24.10-SNAPSHOT/packages/aarch64_cortex-a53/routing/
src/gz openwrt_telephony https://downloads.immortalwrt.org/releases/24.10-SNAPSHOT/packages/aarch64_cortex-a53/telephony/
EOF

        sed -i "/define Package\/default-settings\/install/a\\
\\t\$(INSTALL_DIR) \$(1)/etc\\n\
\t\$(INSTALL_DATA) ./files/99-distfeeds.conf \$(1)/etc/99-distfeeds.conf\n" $emortal_def_dir/Makefile

        sed -i "/exit 0/i\\
[ -f \'/etc/99-distfeeds.conf\' ] && mv \'/etc/99-distfeeds.conf\' \'/etc/opkg/distfeeds.conf\'\n\
sed -ri \'/check_signature/s@^[^#]@#&@\' /etc/opkg.conf\n" $emortal_def_dir/files/99-default-settings
    fi
}
