#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

source "$ROOT/wrt_core/modules/lib/network.sh"
source "$ROOT/wrt_core/modules/rust_feed_compat.sh"
source "$ROOT/wrt_core/modules/feeds.sh"

SOURCE="$WORK/packages"
mkdir -p "$SOURCE/lang/rust"
cat >"$SOURCE/lang/rust/Makefile" <<'MAKE'
PKG_VERSION:=1.96.1

$(eval $(call HostBuild))
MAKE
printf 'RUST_PACKAGE_HELPER=legacy\n' >"$SOURCE/lang/rust/rust-package.mk"
printf 'RUSTC_TARGET_ARCH:=aarch64-unknown-linux-musl\n' \
    >"$SOURCE/lang/rust/rust-values.mk"
git init -q -b main "$SOURCE"
git -C "$SOURCE" add lang/rust
git -C "$SOURCE" -c user.name=QA -c user.email=qa@example.invalid \
    commit -qm 'rust feed fixture'
SOURCE_REVISION=$(git -C "$SOURCE" rev-parse HEAD)

git_retry() {
    local args=()
    local arg

    for arg in "$@"; do
        if [[ "$arg" == "$LEGACY_RUST_FEED_REPO" ]]; then
            arg="file://$SOURCE"
        elif [[ "$arg" == "$LEGACY_RUST_FEED_REVISION" ]]; then
            arg=$SOURCE_REVISION
        fi
        args+=("$arg")
    done
    git "${args[@]}"
}

PON_BUILD="$WORK/pon-build"
mkdir -p "$PON_BUILD/include" "$PON_BUILD/scripts"
touch "$PON_BUILD/include/bpf.mk"
cat >"$PON_BUILD/feeds.conf.default" <<'FEEDS'
src-git packages https://github.com/immortalwrt/packages.git
src-git luci https://github.com/immortalwrt/luci.git
src-git pon_userspace https://github.com/pbs05/openwrt-pon-userspace.git
FEEDS
cat >"$PON_BUILD/scripts/feeds" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == update ]]
shift
if [[ "$1" == packages ]]; then
    [[ ! -e feeds/packages/lang/rust/Makefile ]]
    printf 'packages\n' >>"$FEED_ORDER"
else
    [[ -f feeds/packages/lang/rust/Makefile ]]
    [[ -f feeds/packages/lang/rust/rust-package.mk ]]
    printf 'other-feeds\n' >>"$FEED_ORDER"
fi
SCRIPT
chmod +x "$PON_BUILD/scripts/feeds"
(
    cd "$PON_BUILD"
    BUILD_DIR="$PON_BUILD"
    FEEDS_CONF=feeds.conf.default
    FEED_ORDER="$WORK/feed-order"
    NETWORK_RETRY_MAX=1
    export FEED_ORDER
    update_feeds
)
[[ $(cat "$WORK/feed-order") == $'packages\nother-feeds' ]]
echo "PASS: packages update completes before Rust is restored and PON feeds are indexed"

MX_BUILD="$WORK/mx-build"
mkdir -p "$MX_BUILD/include" "$MX_BUILD/scripts" \
    "$MX_BUILD/package/emortal/quickfile/quickfile"
touch "$MX_BUILD/include/bpf.mk"
cat >"$MX_BUILD/feeds.conf.default" <<'FEEDS'
src-git packages https://github.com/immortalwrt/packages.git
src-git luci https://github.com/immortalwrt/luci.git
FEEDS
cat >"$MX_BUILD/scripts/feeds" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == update && "$2" == -a ]]
SCRIPT
chmod +x "$MX_BUILD/scripts/feeds"
cat >"$MX_BUILD/package/emortal/quickfile/quickfile/Makefile" <<'MAKE'
PKG_BUILD_DEPENDS:=rust/host
include $(TOPDIR)/feeds/packages/lang/rust/rust-package.mk
MAKE
(
    cd "$MX_BUILD"
    BUILD_DIR="$MX_BUILD"
    FEEDS_CONF=feeds.conf.default
    NETWORK_RETRY_MAX=1
    update_feeds
)
restore_legacy_rust_feed "$MX_BUILD"
[[ -f "$MX_BUILD/feeds/packages/lang/rust/Makefile" ]]
[[ -f "$MX_BUILD/feeds/packages/lang/rust/rust-package.mk" ]]
echo "PASS: MX4x00 quickfile restores the Rust helper before packageinfo collection"

INCOMPLETE_BUILD="$WORK/incomplete-build"
mkdir -p "$INCOMPLETE_BUILD/package/emortal/quickfile/quickfile" \
    "$INCOMPLETE_BUILD/feeds/packages/lang/rust"
cat >"$INCOMPLETE_BUILD/package/emortal/quickfile/quickfile/Makefile" <<'MAKE'
include $(TOPDIR)/feeds/packages/lang/rust/rust-package.mk
MAKE
printf 'preserve-partial-state\n' \
    >"$INCOMPLETE_BUILD/feeds/packages/lang/rust/partial-marker"
if restore_legacy_rust_feed "$INCOMPLETE_BUILD" >"$WORK/incomplete.log" 2>&1; then
    echo "FAIL: incomplete Rust feed was accepted" >&2
    exit 1
fi
grep -Fqx 'preserve-partial-state' \
    "$INCOMPLETE_BUILD/feeds/packages/lang/rust/partial-marker"
echo "PASS: incomplete Rust feed fails without overwriting existing files"
