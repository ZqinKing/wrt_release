#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
PROJECT="$WORK/project"
mkdir -p "$PROJECT/wrt_core" "$WORK/bin"
cp "$ROOT/build.sh" "$PROJECT/"
cp -a "$ROOT/wrt_core/compilecfg" "$ROOT/wrt_core/deconfig" "$ROOT/wrt_core/modules" "$ROOT/wrt_core/patches" "$PROJECT/wrt_core/"
export RECORD="$WORK/update-argument" MAKE_RECORD="$WORK/make-record"
REAL_MAKE=$(command -v make)
export PATH="$WORK/bin:$PATH"

cat >"$PROJECT/wrt_core/update.sh" <<'EOF'
#!/usr/bin/env bash
set -e
printf '%s\n' "$3" >"$RECORD"
build_dir=$3
[[ $build_dir == /* ]] || build_dir="$PWD/$build_dir"
mkdir -p "$build_dir/feeds/luci/collections/luci"
mkdir -p "$build_dir/package/emortal/default-settings/files"
mkdir -p "$build_dir/package/network/config/firewall4"
mkdir -p "$build_dir/target/linux/ramips/patches-6.12"
ramips="$build_dir/target/linux/ramips"
mkdir -p "$ramips/image" "$ramips/dts"
if [[ ! -f $ramips/image/mt7621.mk ]]; then
    printf 'define Device/zyxel_wsm20\nendef\nTARGET_DEVICES += zyxel_wsm20\n' >"$ramips/image/mt7621.mk"
fi
printf 'LUCI_DEPENDS:=+luci-light\n' >"$build_dir/feeds/luci/collections/luci/Makefile"
printf 'aarch64_cortex-a53\n' >"$build_dir/package/emortal/default-settings/files/99-distfeeds.conf"
printf 'PKG_SOURCE_DATE:=2025-03-17\nPKG_SOURCE_VERSION:=b6e5157527d361f99ad52eaa6da273cb0f2dfd59\n' >"$build_dir/package/network/config/firewall4/Makefile"
EOF
chmod +x "$PROJECT/wrt_core/update.sh"
cat >"$WORK/bin/make" <<'EOF'
#!/usr/bin/env bash
set -e
[[ $1 == defconfig ]]
cp .config "$MAKE_RECORD.config"
cp feeds/luci/collections/luci/Makefile "$MAKE_RECORD.luci"
cp package/emortal/default-settings/files/99-distfeeds.conf "$MAKE_RECORD.distfeeds"
EOF
chmod +x "$WORK/bin/make"

run_debug() {
    (cd "$PROJECT" && bash ./build.sh "$1" debug) >"$WORK/build.log" 2>&1
}

ramips="$PROJECT/imm-mt7621/target/linux/ramips"
run_debug xy_c5_immwrt
[[ -s $ramips/dts/mt7621_qd_rt85b.dts ]]
grep -qx 'CONFIG_TARGET_ramips_mt7621_DEVICE_xiaoyu_xy-c5=y' "$MAKE_RECORD.config"
grep -qx 'CONFIG_PACKAGE_kmod-usb-storage=y' "$MAKE_RECORD.config"
if grep -qx 'CONFIG_TARGET_ramips_mt7621_DEVICE_qd_rt85b=y' "$MAKE_RECORD.config"; then
    echo 'FAIL: XY-C5 unexpectedly selected the RT85B image' >&2
    exit 1
fi

count=0
for ini in "$PROJECT"/wrt_core/compilecfg/*.ini; do
    device=$(basename "$ini" .ini)
    [[ -f "$PROJECT/wrt_core/deconfig/$device.config" ]] || continue
    run_debug "$device"
    if grep -Eq '^CONFIG_[A-Za-z0-9_-]+=[ymn]#' "$MAKE_RECORD.config"; then
        echo "FAIL: $device contains concatenated configuration lines" >&2
        grep -nE '^CONFIG_[A-Za-z0-9_-]+=[ymn]#' "$MAKE_RECORD.config" >&2
        exit 1
    fi
    count=$((count + 1))
done
echo "PASS: $count device configurations have valid append boundaries"

assert_absent() {
    if grep -qx "$1" "$MAKE_RECORD.config"; then
        echo "FAIL: unexpected config entry: $1" >&2
        exit 1
    fi
}

shared_storage_pkgs=(
    CONFIG_PACKAGE_sgdisk=y
    CONFIG_PACKAGE_resize2fs=y
)
trimmed_storage_pkgs=(
    CONFIG_PACKAGE_smartmontools-drivedb=y
    CONFIG_PACKAGE_luci-app-diskman=y
    CONFIG_PACKAGE_luci-app-samba4=y
    CONFIG_PACKAGE_luci-app-quickfile=y
)
usb_fs_pkgs=(
    CONFIG_PACKAGE_kmod-fs-exfat=y
    CONFIG_PACKAGE_kmod-fs-ext4=y
    CONFIG_PACKAGE_kmod-fs-ntfs3=y
    CONFIG_PACKAGE_kmod-fs-vfat=y
    CONFIG_PACKAGE_ntfs3-mount=y
)

run_debug rt85b_immwrt
grep -qx 'CONFIG_TARGET_ramips_mt7621_DEVICE_qd_rt85b=y' "$MAKE_RECORD.config"
assert_absent 'CONFIG_TARGET_ramips_mt7621_DEVICE_xiaoyu_xy-c5=y'
grep -qx 'CONFIG_PACKAGE_luci-app-netcontrol=y' "$MAKE_RECORD.config"
grep -qx 'CONFIG_PACKAGE_luci-i18n-netcontrol-zh-cn=y' "$MAKE_RECORD.config"
assert_absent 'CONFIG_PACKAGE_kmod-usb-storage=y'
[[ -s "$ramips/patches-6.12/950-001-netfilter-preserve-bridged-flowtable-path.patch" ]]
[[ -s "$PROJECT/imm-mt7621/package/network/config/firewall4/patches/002-mt7621-ppe-wan-bridge-flow-offload.patch" ]]
echo "PASS: RT85B uses the wired NetControl profile and both MT7621 offload patches"

"$REAL_MAKE" -s -f "$ramips/image/mt7621.mk" -f - verify <<'EOF'
$(eval $(Device/qd_rt85b))
verify:
	@test "$(TARGET_DEVICES)" = 'zyxel_wsm20 qd_rt85b'
	@test "$(IMAGE_SIZE)" = '16064k'
	@test "$(filter -wpad-openssl,$(DEVICE_PACKAGES))" = '-wpad-openssl'
EOF
echo "PASS: shared MT7621 registration is idempotent and preserves the XY-C5 selection"

(
    BASE_PATH="$PROJECT/wrt_core"
    BUILD_ROOT="$PROJECT/imm-mt7621"
    source "${NETFILTER_FIXES:-$BASE_PATH/modules/netfilter_fixes.sh}"
    source "$BASE_PATH/compilecfg/rt85b_immwrt.ini"
    mk="$ramips/image/mt7621.mk"
    dts="$ramips/dts/mt7621_qd_rt85b.dts"
    patch -d "$BUILD_ROOT" -p1 --reverse --force --fuzz=0 --dry-run \
        -i "$BASE_PATH/patches/ramips/mt7621-qd-rt85b.patch"
    patch -d "$BUILD_ROOT" -p1 --reverse --force --fuzz=0 \
        -i "$BASE_PATH/patches/ramips/mt7621-qd-rt85b.patch"
    cp "$mk" "$WORK/original.mk"
    printf 'CONFIG_TARGET_ramips_mt7620=y\n' >"$BUILD_ROOT/.config"
    install_mt7621_ppe_wan_bridge_flow_offload_patch
    [[ ! -e $dts ]]
    cmp "$mk" "$WORK/original.mk"

    printf 'CONFIG_TARGET_ramips_mt7621=y\n' >"$BUILD_ROOT/.config"
    REPO_URL=https://example.invalid/other.git install_mt7621_ppe_wan_bridge_flow_offload_patch
    [[ ! -e $dts ]]
    cmp "$mk" "$WORK/original.mk"

    if REPO_BRANCH=main install_mt7621_ppe_wan_bridge_flow_offload_patch; then
        echo 'FAIL: unsupported MT7621 branch accepted' >&2
        exit 1
    fi
    [[ ! -e $dts ]]
    cmp "$mk" "$WORK/original.mk"

    REPO_URL=https://github.com/immortalwrt/immortalwrt.git
    if REPO_BRANCH=main install_mt7621_ppe_wan_bridge_flow_offload_patch; then
        echo 'FAIL: unsupported MT7621 branch accepted' >&2
        exit 1
    fi
    [[ ! -e $dts ]]
    cmp "$mk" "$WORK/original.mk"
    mkdir -p "$ramips/dts"
    printf 'existing board\n' >"$dts"
    if install_mt7621_ppe_wan_bridge_flow_offload_patch >"$WORK/conflict.log" 2>&1; then
        echo 'FAIL: conflicting board definition accepted' >&2
        exit 1
    fi
    cmp "$mk" "$WORK/original.mk"
    [[ $(<"$dts") == 'existing board' ]]

    rm "$dts"
    install_mt7621_ppe_wan_bridge_flow_offload_patch
    [[ -s $dts ]]
    cmp -s "$mk" "$WORK/original.mk" && {
        echo 'FAIL: supported MT7621 source did not register RT85B' >&2
        exit 1
    }
    cp "$mk" "$WORK/patched.mk"
    install_mt7621_ppe_wan_bridge_flow_offload_patch
    cmp "$mk" "$WORK/patched.mk"
)
echo "PASS: board registration rejects conflicts and stays within the expected source, branch and target"

run_debug cudy_tr3000_immwrt
grep -qx 'CONFIG_PACKAGE_kmod-usb-storage=y' "$MAKE_RECORD.config"
grep -qx 'CONFIG_PACKAGE_usbmuxd=y' "$MAKE_RECORD.config"
for pkg in "${shared_storage_pkgs[@]}" "${usb_fs_pkgs[@]}"; do
    grep -qx "$pkg" "$MAKE_RECORD.config"
done
assert_absent 'CONFIG_PACKAGE_luci-app-emmc-health=y'
for pkg in "${trimmed_storage_pkgs[@]}"; do
    assert_absent "$pkg"
done
grep -q 'luci-light' "$MAKE_RECORD.luci"

run_debug jdcloud_ax6000_immwrt
grep -qx 'CONFIG_PACKAGE_luci-app-emmc-health=y' "$MAKE_RECORD.config"
for pkg in "${shared_storage_pkgs[@]}"; do
    grep -qx "$pkg" "$MAKE_RECORD.config"
done
assert_absent 'CONFIG_PACKAGE_kmod-usb-storage=y'
for pkg in "${usb_fs_pkgs[@]}" "${trimmed_storage_pkgs[@]}"; do
    assert_absent "$pkg"
done
grep -q 'luci-light' "$MAKE_RECORD.luci"

run_debug cmcc_rax3000m_immwrt
grep -qx 'CONFIG_PACKAGE_kmod-usb-storage=y' "$MAKE_RECORD.config"
grep -qx 'CONFIG_PACKAGE_luci-app-emmc-health=y' "$MAKE_RECORD.config"
for pkg in "${shared_storage_pkgs[@]}" "${usb_fs_pkgs[@]}"; do
    grep -qx "$pkg" "$MAKE_RECORD.config"
done
for pkg in "${trimmed_storage_pkgs[@]}"; do
    assert_absent "$pkg"
done
grep -q 'luci-light' "$MAKE_RECORD.luci"

(cd "$PROJECT" && REMOVE_CONFIG_FRAGMENTS=usb bash ./build.sh cmcc_rax3000m_immwrt debug) >"$WORK/rm-usb.log" 2>&1
assert_absent 'CONFIG_PACKAGE_kmod-usb-storage=y'
for pkg in "${usb_fs_pkgs[@]}" "${trimmed_storage_pkgs[@]}"; do
    assert_absent "$pkg"
done
grep -qx 'CONFIG_PACKAGE_luci-app-emmc-health=y' "$MAKE_RECORD.config"
for pkg in "${shared_storage_pkgs[@]}"; do
    grep -qx "$pkg" "$MAKE_RECORD.config"
done
grep -q 'luci-light' "$MAKE_RECORD.luci"

(cd "$PROJECT" && REMOVE_CONFIG_FRAGMENTS=emmc bash ./build.sh cmcc_rax3000m_immwrt debug) >"$WORK/rm-emmc.log" 2>&1
grep -qx 'CONFIG_PACKAGE_kmod-usb-storage=y' "$MAKE_RECORD.config"
for pkg in "${shared_storage_pkgs[@]}" "${usb_fs_pkgs[@]}"; do
    grep -qx "$pkg" "$MAKE_RECORD.config"
done
assert_absent 'CONFIG_PACKAGE_luci-app-emmc-health=y'
for pkg in "${trimmed_storage_pkgs[@]}"; do
    assert_absent "$pkg"
done
grep -q 'luci-light' "$MAKE_RECORD.luci"
echo "PASS: USB-only, eMMC-only, and USB+eMMC partial-removal assembly contracts"

cat >"$PROJECT/wrt_core/compilecfg/fixture.ini" <<'EOF'
REPO_URL=https://example.invalid/source.git
REPO_BRANCH=main
BUILD_DIR=fixture-build
CONFIG_FRAGMENTS=fixture
EOF
printf 'CONFIG_TARGET_x86_64=y\nCONFIG_PACKAGE_luci-app-quickfile=y\nCONFIG_FIXTURE_OVERRIDE=n' >"$PROJECT/wrt_core/deconfig/fixture.config"
BASE="$PROJECT/wrt_core/deconfig/common/compile_base.config"
printf 'CONFIG_FIXTURE_BASE=y\nCONFIG_FIXTURE_OVERRIDE=y' >"$BASE"
printf 'CONFIG_FIXTURE_FRAGMENT=y' >"$PROJECT/wrt_core/deconfig/common/fixture.config"
run_debug fixture
grep -qx 'CONFIG_FIXTURE_BASE=y' "$MAKE_RECORD.config"
grep -qx 'CONFIG_FIXTURE_FRAGMENT=y' "$MAKE_RECORD.config"
base_override_line=$(grep -nx 'CONFIG_FIXTURE_OVERRIDE=y' "$MAKE_RECORD.config" | cut -d: -f1)
dev_override_line=$(grep -nx 'CONFIG_FIXTURE_OVERRIDE=n' "$MAKE_RECORD.config" | cut -d: -f1)
[[ -n $base_override_line && -n $dev_override_line && $base_override_line -lt $dev_override_line ]]
[[ ! -s "$MAKE_RECORD.luci" ]]
grep -qx 'aarch64_cortex-a53' "$MAKE_RECORD.distfeeds"
grep -qx 'x86_64' "$PROJECT/fixture-build/package/emortal/default-settings/files/99-distfeeds.conf"
echo "PASS: base-before-device override order, fragments without trailing newlines, and both defconfig hooks"

mkdir "$PROJECT/action_build"
(cd "$PROJECT/wrt_core" && bash ../build.sh fixture debug) >"$WORK/nested.log" 2>&1
[[ $(<"$RECORD") == "$PROJECT/action_build" ]]
[[ -f "$PROJECT/action_build/.config" ]]
echo "PASS: nested invocation resolves the root action_build directory"

ADD_CONFIG_FRAGMENTS=proxy REMOVE_CONFIG_FRAGMENTS=fixture \
    bash "$PROJECT/build.sh" fixture config_preview >"$WORK/preview.log"
grep -q 'Effective fragments: proxy' "$WORK/preview.log"
if (cd "$PROJECT" && ADD_CONFIG_FRAGMENTS=../invalid bash ./build.sh fixture config_preview) >"$WORK/invalid.log" 2>&1; then
    echo "FAIL: invalid fragment name accepted" >&2
    exit 1
fi
grep -q 'invalid config fragment name' "$WORK/invalid.log"
for mode_env in "ADD_CONFIG_FRAGMENTS=compile_base" "REMOVE_CONFIG_FRAGMENTS=compile_base"; do
    if (cd "$PROJECT" && env "$mode_env" bash ./build.sh fixture config_preview) >"$WORK/reserved.log" 2>&1; then
        echo "FAIL: reserved fragment compile_base accepted via $mode_env" >&2
        exit 1
    fi
    grep -q "'compile_base' is always applied and cannot be used as a config fragment" "$WORK/reserved.log"
done
echo "PASS: fragment override, reserved-name, and invalid-name boundaries"

rm -f "$RECORD"
mv "$BASE" "$BASE.saved"
for mode in config_preview container; do
    if (cd "$PROJECT" && bash ./build.sh fixture "$mode") >"$WORK/missing-$mode.log" 2>&1; then
        echo "FAIL: missing base configuration accepted in $mode mode" >&2
        exit 1
    fi
    grep -q 'Base config not found:' "$WORK/missing-$mode.log"
    [[ ! -e "$RECORD" ]]
done
echo "PASS: missing base configuration fails before preview or container work"
