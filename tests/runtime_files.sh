#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
echo "Runtime fixture: $WORK"
BASE_PATH="$ROOT/wrt_core"
BUILD_DIR="$WORK/build"
REPO_URL=https://example.invalid/source.git
REPO_BRANCH=main
THEME_SET=vantage
source "${COMMON_MODULE_PATH:-$BASE_PATH/modules/lib/common.sh}"
source "$BASE_PATH/modules/default_settings.sh"
source "$BASE_PATH/modules/target_fixes.sh"
source "${SERVICE_FIXES_MODULE:-$BASE_PATH/modules/service_fixes.sh}"
validate_runtime_files

check_install() {
    cmp "$BASE_PATH/files/$1" "$BUILD_DIR/$2"
    [[ $(stat -c %a "$BUILD_DIR/$2") == "$3" ]]
}

mkdir -p "$BUILD_DIR/target/linux/qualcommax" "$BUILD_DIR/target/linux/mediatek"
mkdir -p "$BUILD_DIR/package/kernel/mac80211/files"
mkdir -p "$BUILD_DIR/package/feeds/packages/pbr"
mkdir -p "$BUILD_DIR/package/emortal/autocore/files"
touch "$BUILD_DIR/package/kernel/mac80211/files/nss_diag.sh"
touch "$BUILD_DIR/package/emortal/autocore/files/tempinfo"
chmod 600 "$BUILD_DIR/package/emortal/autocore/files/tempinfo"
fix_default_set
change_cpuusage
update_nss_diag
install_pbr_cmcc
check_install uci-defaults/991_custom_settings package/base-files/files/etc/uci-defaults/991_custom_settings 544
check_install uci-defaults/992_set-wifi-uci.sh package/base-files/files/etc/uci-defaults/992_set-wifi-uci.sh 544
check_install sbin/cpuusage target/linux/qualcommax/base-files/sbin/cpuusage 755
check_install sbin/hnatusage target/linux/mediatek/filogic/base-files/sbin/cpuusage 755
check_install sbin/nss_diag.sh package/kernel/mac80211/files/nss_diag.sh 755
check_install pbr/pbr.user.cmcc package/feeds/packages/pbr/files/usr/share/pbr/pbr.user.cmcc 644
check_install pbr/pbr.user.cmcc6 package/feeds/packages/pbr/files/usr/share/pbr/pbr.user.cmcc6 644
check_install misc/tempinfo package/emortal/autocore/files/tempinfo 600
echo "PASS: eight runtime files retain their installed content and modes"

PBR124_DIR="$WORK/build-pbr-124"
mkdir -p "$PBR124_DIR/package/feeds/packages/pbr/files/etc/config"
cp "$ROOT/tests/fixtures/pbr-1.2.4.Makefile" "$PBR124_DIR/package/feeds/packages/pbr/Makefile"
cp "$ROOT/tests/fixtures/pbr-1.2.4.config" "$PBR124_DIR/package/feeds/packages/pbr/files/etc/config/pbr"
(
    BUILD_DIR="$PBR124_DIR"
    install_pbr_cmcc
    install_pbr_cmcc
)
[[ $(grep -Fc "pbr.user.cmcc " "$PBR124_DIR/package/feeds/packages/pbr/Makefile") == 1 ]]
[[ $(grep -Fc "pbr.user.cmcc6 " "$PBR124_DIR/package/feeds/packages/pbr/Makefile") == 1 ]]
[[ $(grep -Fc "option path '/usr/share/pbr/pbr.user.cmcc'" "$PBR124_DIR/package/feeds/packages/pbr/files/etc/config/pbr") == 1 ]]
[[ $(grep -Fc "option path '/usr/share/pbr/pbr.user.cmcc6'" "$PBR124_DIR/package/feeds/packages/pbr/files/etc/config/pbr") == 1 ]]
echo "PASS: install_pbr_cmcc injects idempotently into real pbr 1.2.4-2 Makefile and .uc config"

PBR122_DIR="$WORK/build-pbr-122"
mkdir -p "$PBR122_DIR/package/feeds/packages/pbr/files/etc/config"
sed 's/pbr\.user\.netflix\.uc/pbr.user.netflix/g' "$ROOT/tests/fixtures/pbr-1.2.4.config" \
    >"$PBR122_DIR/package/feeds/packages/pbr/files/etc/config/pbr"
(
    BUILD_DIR="$PBR122_DIR"
    install_pbr_cmcc
)
[[ $(grep -Fc "option path '/usr/share/pbr/pbr.user.cmcc'" "$PBR122_DIR/package/feeds/packages/pbr/files/etc/config/pbr") == 1 ]]
echo "PASS: install_pbr_cmcc preserves legacy non-.uc netflix config anchor compatibility"

PBR_DRIFT_DIR="$WORK/build-pbr-drift"
mkdir -p "$PBR_DRIFT_DIR/package/feeds/packages/pbr/files/etc/config"
grep -v "pbr.user.netflix" "$ROOT/tests/fixtures/pbr-1.2.4.config" \
    >"$PBR_DRIFT_DIR/package/feeds/packages/pbr/files/etc/config/pbr"
if (BUILD_DIR="$PBR_DRIFT_DIR" install_pbr_cmcc) >"$WORK/pbr-drift.log" 2>&1; then
    echo "FAIL: missing netflix config anchor was accepted silently" >&2
    exit 1
fi
grep -q '未能在 PBR 默认配置中定位' "$WORK/pbr-drift.log"
echo "PASS: install_pbr_cmcc fails fast when config anchor is missing"

write_owrt_wifi_fixtures() {
    local hotplug_path="$1"
    local mac_path="$2"
    mkdir -p "$(dirname "$hotplug_path")" "$(dirname "$mac_path")"
    cp "$ROOT/tests/fixtures/vikingyfy-owrt-10-wifi-detect" "$hotplug_path"
    cp "$ROOT/tests/fixtures/vikingyfy-owrt-mac80211.uc" "$mac_path"
}

REPO_URL=https://github.com/VIKINGYFY/immortalwrt.git
REPO_BRANCH=owrt
HOTPLUG="$BUILD_DIR/package/network/config/wifi-scripts/files/etc/hotplug.d/ieee80211/10-wifi-detect"
MAC80211_UC="$BUILD_DIR/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
write_owrt_wifi_fixtures "$HOTPLUG" "$MAC80211_UC"
cp "$HOTPLUG" "$WORK/10-wifi-detect.orig"
fix_default_set
fix_default_set
cmp "$WORK/10-wifi-detect.orig" "$HOTPLUG"
check_install uci-defaults/992_set-wifi-uci.sh package/base-files/files/usr/libexec/992_set-wifi-uci.sh 755
[[ ! -e "$BUILD_DIR/package/base-files/files/etc/uci-defaults/992_set-wifi-uci.sh" ]]
[[ $(grep -Fc "'/usr/libexec/992_set-wifi-uci.sh', '--hotplug'" "$MAC80211_UC") == 1 ]]
grep -Fq 'push(created, name);' "$MAC80211_UC"
grep -Fq 'if (length(created)) {' "$MAC80211_UC"
echo "PASS: owrt patches mac80211.uc idempotently, keeps 10-wifi-detect untouched, and removes legacy hook"

NON_OWRT_DIR="$WORK/build-other-branch"
mkdir -p "$NON_OWRT_DIR"
write_owrt_wifi_fixtures \
    "$NON_OWRT_DIR/package/network/config/wifi-scripts/files/etc/hotplug.d/ieee80211/10-wifi-detect" \
    "$NON_OWRT_DIR/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
cp "$NON_OWRT_DIR/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc" "$WORK/mac80211.non-owrt.orig"
(
    BUILD_DIR="$NON_OWRT_DIR"
    REPO_URL=https://github.com/VIKINGYFY/immortalwrt.git
    REPO_BRANCH=main
    fix_default_set
)
cmp "$WORK/mac80211.non-owrt.orig" "$NON_OWRT_DIR/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
[[ ! -e "$NON_OWRT_DIR/package/base-files/files/usr/libexec/992_set-wifi-uci.sh" ]]
cmp "$BASE_PATH/files/uci-defaults/992_set-wifi-uci.sh" "$NON_OWRT_DIR/package/base-files/files/etc/uci-defaults/992_set-wifi-uci.sh"
echo "PASS: non-owrt branch leaves mac80211.uc untouched and uses uci-defaults"

NON_IMM_NSS_DIR="$WORK/build-immortalwrt"
mkdir -p "$NON_IMM_NSS_DIR"
write_owrt_wifi_fixtures \
    "$NON_IMM_NSS_DIR/package/network/config/wifi-scripts/files/etc/hotplug.d/ieee80211/10-wifi-detect" \
    "$NON_IMM_NSS_DIR/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
cp "$NON_IMM_NSS_DIR/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc" "$WORK/mac80211.immortalwrt.orig"
(
    BUILD_DIR="$NON_IMM_NSS_DIR"
    REPO_URL=https://github.com/immortalwrt/immortalwrt.git
    REPO_BRANCH=openwrt-25.12
    fix_default_set
)
cmp "$WORK/mac80211.immortalwrt.orig" "$NON_IMM_NSS_DIR/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
[[ ! -e "$NON_IMM_NSS_DIR/package/base-files/files/usr/libexec/992_set-wifi-uci.sh" ]]
cmp "$BASE_PATH/files/uci-defaults/992_set-wifi-uci.sh" "$NON_IMM_NSS_DIR/package/base-files/files/etc/uci-defaults/992_set-wifi-uci.sh"
echo "PASS: non-imm-nss ImmortalWrt source preserves mac80211.uc and regular uci-defaults installation"

NON_VIKINGYFY_OWRT_DIR="$WORK/build-other-source-owrt"
mkdir -p "$NON_VIKINGYFY_OWRT_DIR"
write_owrt_wifi_fixtures \
    "$NON_VIKINGYFY_OWRT_DIR/package/network/config/wifi-scripts/files/etc/hotplug.d/ieee80211/10-wifi-detect" \
    "$NON_VIKINGYFY_OWRT_DIR/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
cp "$NON_VIKINGYFY_OWRT_DIR/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc" "$WORK/mac80211.other-source.orig"
(
    BUILD_DIR="$NON_VIKINGYFY_OWRT_DIR"
    REPO_URL=https://github.com/immortalwrt/immortalwrt.git
    REPO_BRANCH=owrt
    fix_default_set
)
cmp "$WORK/mac80211.other-source.orig" "$NON_VIKINGYFY_OWRT_DIR/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
[[ ! -e "$NON_VIKINGYFY_OWRT_DIR/package/base-files/files/usr/libexec/992_set-wifi-uci.sh" ]]
cmp "$BASE_PATH/files/uci-defaults/992_set-wifi-uci.sh" "$NON_VIKINGYFY_OWRT_DIR/package/base-files/files/etc/uci-defaults/992_set-wifi-uci.sh"
echo "PASS: non-VIKINGYFY owrt source preserves mac80211.uc and ordinary uci-defaults"

NEG_LEGACY="$WORK/neg-legacy"
write_owrt_wifi_fixtures \
    "$NEG_LEGACY/package/network/config/wifi-scripts/files/etc/hotplug.d/ieee80211/10-wifi-detect" \
    "$NEG_LEGACY/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
printf '/sbin/wifi config\nubus call network.wireless retry\n' \
    >"$NEG_LEGACY/package/network/config/wifi-scripts/files/etc/hotplug.d/ieee80211/10-wifi-detect"
if (BUILD_DIR="$NEG_LEGACY" fix_default_set) >"$WORK/neg-legacy.log" 2>&1; then
    echo "FAIL: legacy two-line 10-wifi-detect was accepted" >&2
    exit 1
fi
grep -q '热插拔流程与预期不符' "$WORK/neg-legacy.log"

NEG_MISSING_MAC="$WORK/neg-missing-mac"
write_owrt_wifi_fixtures \
    "$NEG_MISSING_MAC/package/network/config/wifi-scripts/files/etc/hotplug.d/ieee80211/10-wifi-detect" \
    "$NEG_MISSING_MAC/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
rm -f "$NEG_MISSING_MAC/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
if (BUILD_DIR="$NEG_MISSING_MAC" fix_default_set) >"$WORK/neg-missing-mac.log" 2>&1; then
    echo "FAIL: missing mac80211.uc was accepted" >&2
    exit 1
fi
grep -q '缺少预期的无线生成脚本' "$WORK/neg-missing-mac.log"

NEG_DRIFT="$WORK/neg-drift"
write_owrt_wifi_fixtures \
    "$NEG_DRIFT/package/network/config/wifi-scripts/files/etc/hotplug.d/ieee80211/10-wifi-detect" \
    "$NEG_DRIFT/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
sed -i 's/let commit;/let dirty_flag;/' "$NEG_DRIFT/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
if (BUILD_DIR="$NEG_DRIFT" fix_default_set) >"$WORK/neg-drift.log" 2>&1; then
    echo "FAIL: drifted mac80211.uc was accepted by zero-fuzz patch" >&2
    exit 1
fi
grep -q '无法零模糊应用' "$WORK/neg-drift.log"

NEG_ORDER="$WORK/neg-order"
write_owrt_wifi_fixtures \
    "$NEG_ORDER/package/network/config/wifi-scripts/files/etc/hotplug.d/ieee80211/10-wifi-detect" \
    "$NEG_ORDER/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
sed -i "s/ARGV\[0\] == '--deferred'/ARGV[0] == '--other'/" "$NEG_ORDER/package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
if (BUILD_DIR="$NEG_ORDER" fix_default_set) >"$WORK/neg-order.log" 2>&1; then
    echo "FAIL: mac80211.uc missing --deferred path passed timing guard" >&2
    exit 1
fi
grep -q '钩子时序与预期不符' "$WORK/neg-order.log"
echo "PASS: owrt rejects legacy 10-wifi-detect, missing/drifted mac80211.uc, and broken timing"

bash "$BASE_PATH/../tests/wifi_defaults.sh"
mkdir "$WORK/core"
cp -a "$BASE_PATH/modules" "$WORK/core/modules"
cp "$BASE_PATH/update.sh" "$WORK/core/update.sh"
if bash "$WORK/core/update.sh" "$REPO_URL" "$REPO_BRANCH" "$WORK/never-cloned" none >"$WORK/missing.log" 2>&1; then
    echo "FAIL: missing runtime source accepted" >&2
    exit 1
fi
grep -q '运行时源文件不存在' "$WORK/missing.log"
[[ ! -e "$WORK/never-cloned" ]]
echo "PASS: missing runtime source fails before repository checkout"
