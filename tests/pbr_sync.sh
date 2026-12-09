#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
echo "PBR sync fixture: $WORK"

BASE_PATH="$ROOT/wrt_core"
BUILD_DIR="$WORK/build"
export NETWORK_RETRY_MAX=1 NETWORK_RETRY_DELAY=0

source "$BASE_PATH/modules/lib/network.sh"
source "$BASE_PATH/modules/lib/feed_sync.sh"
source "${SOURCE_SYNC_MODULE:-$BASE_PATH/modules/source_sync.sh}"

mkdir -p "$WORK/repos"
git init -q -b master "$WORK/repos/packages"
mkdir -p "$WORK/repos/packages/net/pbr/files/lib/pbr" "$WORK/repos/packages/net/other"
cp "$ROOT/tests/fixtures/pbr-1.2.4.Makefile" "$WORK/repos/packages/net/pbr/Makefile"
printf "compat: '38'\n" >"$WORK/repos/packages/net/pbr/files/lib/pbr/pkg.uc"
printf "untouched\n" >"$WORK/repos/packages/net/other/sentinel"
git -C "$WORK/repos/packages" add .
git -C "$WORK/repos/packages" -c user.name=QA -c user.email=qa@example.invalid commit -qm pbr-master

git init -q -b master "$WORK/repos/luci"
mkdir -p "$WORK/repos/luci/applications/luci-app-pbr/root/usr/share/rpcd/ucode"
printf 'PKG_VERSION:=1.2.4\nPKG_RELEASE:=2\n' >"$WORK/repos/luci/applications/luci-app-pbr/Makefile"
printf 'const rpcdCompat = 38;\n' >"$WORK/repos/luci/applications/luci-app-pbr/root/usr/share/rpcd/ucode/luci.pbr"
git -C "$WORK/repos/luci" add .
git -C "$WORK/repos/luci" -c user.name=QA -c user.email=qa@example.invalid commit -qm luci-pbr-master

git init -q -b master "$WORK/repos/luci-broken"
mkdir -p "$WORK/repos/luci-broken/applications/other"
printf 'x\n' >"$WORK/repos/luci-broken/applications/other/Makefile"
git -C "$WORK/repos/luci-broken" add .
git -C "$WORK/repos/luci-broken" -c user.name=QA -c user.email=qa@example.invalid commit -qm luci-broken

LUCI_ORIGIN="$WORK/repos/luci"
git_retry() {
    local args=("$@") i
    for ((i = 0; i < ${#args[@]}; i++)); do
        case "${args[$i]}" in
            https://github.com/openwrt/packages.git) args[$i]="file://$WORK/repos/packages" ;;
            https://github.com/openwrt/luci.git) args[$i]="file://$LUCI_ORIGIN" ;;
            https://*) echo "Unexpected network access: ${args[$i]}" >&2; return 1 ;;
        esac
    done
    git "${args[@]}"
}

mkdir -p "$BUILD_DIR/feeds/packages/net/pbr" "$BUILD_DIR/feeds/luci/applications/luci-app-pbr"
printf 'PKG_VERSION:=1.2.2\n' >"$BUILD_DIR/feeds/packages/net/pbr/Makefile"
printf 'PKG_VERSION:=1.2.2\n' >"$BUILD_DIR/feeds/luci/applications/luci-app-pbr/Makefile"

update_pbr
cmp "$ROOT/tests/fixtures/pbr-1.2.4.Makefile" "$BUILD_DIR/feeds/packages/net/pbr/Makefile"
grep -q "PKG_VERSION:=1.2.4" "$BUILD_DIR/feeds/luci/applications/luci-app-pbr/Makefile"
[[ ! -e "$BUILD_DIR/feeds/packages/net/other" ]]
echo "PASS: update_pbr replaces both pbr and luci-app-pbr from OpenWrt master snapshots"

EMPTY_BUILD="$WORK/empty-build"
mkdir -p "$EMPTY_BUILD"
(
    BUILD_DIR="$EMPTY_BUILD"
    update_pbr
)
[[ ! -e "$EMPTY_BUILD/feeds" ]]
echo "PASS: update_pbr skips cleanly when neither pbr feed directory exists"

BROKEN_BUILD="$WORK/broken-build"
mkdir -p "$BROKEN_BUILD/feeds/packages/net/pbr" "$BROKEN_BUILD/feeds/luci/applications/luci-app-pbr"
if (
    BUILD_DIR="$BROKEN_BUILD"
    LUCI_ORIGIN="$WORK/repos/luci-broken"
    update_pbr
) >"$WORK/broken.log" 2>&1; then
    echo "FAIL: update_pbr accepted missing luci-app-pbr upstream" >&2
    exit 1
fi
grep -q '同步 luci-app-pbr 到 master 分支失败' "$WORK/broken.log"
echo "PASS: update_pbr fails when luci-app-pbr pair sync fails"
