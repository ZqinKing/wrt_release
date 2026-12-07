#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
echo "Dnsmasq sync fixture: $WORK"

BASE_PATH="$ROOT/wrt_core"
DNSMASQ_MODULE="${DNSMASQ_FIXES_MODULE:-$BASE_PATH/modules/dnsmasq_fixes.sh}"
source "$DNSMASQ_MODULE"

make_upstream_repo() {
    local repo_dir=$1
    local include_patches=$2
    git init -q -b openwrt-25.12 "$repo_dir"
    mkdir -p "$repo_dir/package/network/services/dnsmasq/files"
    cat >"$repo_dir/package/network/services/dnsmasq/Makefile" <<'EOF'
PKG_NAME:=dnsmasq
PKG_UPSTREAM_VERSION:=2.93
PKG_RELEASE:=4
EOF
    printf 'option dns_redirect 1\n' >"$repo_dir/package/network/services/dnsmasq/files/dhcp.conf"
    if [ "$include_patches" = "1" ]; then
        mkdir -p "$repo_dir/package/network/services/dnsmasq/patches"
        printf 'upstream-patch-003\n' >"$repo_dir/package/network/services/dnsmasq/patches/003-Fix-information-disclosure2.patch"
    fi
    git -C "$repo_dir" add .
    git -C "$repo_dir" -c user.name=QA -c user.email=qa@example.invalid commit -qm snapshot
}

seed_build_tree() {
    local build_dir=$1
    rm -rf "$build_dir"
    mkdir -p "$build_dir/package/network/services/dnsmasq/files" "$build_dir/package/network/services/dnsmasq/patches"
    cat >"$build_dir/package/network/services/dnsmasq/Makefile" <<'EOF'
PKG_NAME:=dnsmasq
PKG_UPSTREAM_VERSION:=2.93
PKG_RELEASE:=1
EOF
    printf 'legacy\n' >"$build_dir/package/network/services/dnsmasq/files/dhcp.conf"
    printf 'stale\n' >"$build_dir/package/network/services/dnsmasq/patches/001-stale.patch"
    printf 'keep\n' >"$build_dir/package/network/services/dnsmasq/sentinel"
}

make_upstream_repo "$WORK/upstream" 1
make_upstream_repo "$WORK/invalid" 0

BUILD_DIR="$WORK/build-skip"
seed_build_tree "$BUILD_DIR"
unset DNSMASQ_UPSTREAM_REPO DNSMASQ_UPSTREAM_BRANCH
git_retry() {
    echo "FAIL: git_retry should not run when source already matches" >&2
    return 99
}
REPO_URL="https://github.com/immortalwrt/immortalwrt.git"
REPO_BRANCH="openwrt-25.12"
sync_dnsmasq_upstream_source >"$WORK/skip1.log"
[[ -f "$BUILD_DIR/package/network/services/dnsmasq/sentinel" ]]
REPO_URL="https://github.com/immortalwrt/immortalwrt/"
sync_dnsmasq_upstream_source >"$WORK/skip2.log"
[[ -f "$BUILD_DIR/package/network/services/dnsmasq/sentinel" ]]
echo "PASS: exact source match skips sync with or without .git and trailing slash"

git_retry() { git "$@"; }
DNSMASQ_UPSTREAM_REPO="file://$WORK/upstream"
DNSMASQ_UPSTREAM_BRANCH="openwrt-25.12"

BUILD_DIR="$WORK/build-url-mismatch"
seed_build_tree "$BUILD_DIR"
REPO_URL="https://github.com/LiBwrt/openwrt-6.x.git"
REPO_BRANCH="openwrt-25.12"
sync_dnsmasq_upstream_source >"$WORK/url_mismatch.log"
grep -q '^PKG_RELEASE:=4$' "$BUILD_DIR/package/network/services/dnsmasq/Makefile"
[[ -f "$BUILD_DIR/package/network/services/dnsmasq/patches/003-Fix-information-disclosure2.patch" ]]
[[ ! -e "$BUILD_DIR/package/network/services/dnsmasq/patches/001-stale.patch" ]]
[[ ! -e "$BUILD_DIR/package/network/services/dnsmasq/sentinel" ]]
[[ $(stat -c %a "$BUILD_DIR/package/network/services/dnsmasq") == 755 ]]
echo "PASS: URL mismatch syncs and replaces dnsmasq directory cleanly"

BUILD_DIR="$WORK/build-branch-mismatch"
seed_build_tree "$BUILD_DIR"
REPO_URL="file://$WORK/upstream"
REPO_BRANCH="master"
sync_dnsmasq_upstream_source >"$WORK/branch_mismatch.log"
grep -q '^PKG_RELEASE:=4$' "$BUILD_DIR/package/network/services/dnsmasq/Makefile"
[[ ! -e "$BUILD_DIR/package/network/services/dnsmasq/sentinel" ]]
echo "PASS: branch mismatch syncs even when repository URL matches"

BUILD_DIR="$WORK/build-fail-closed"
seed_build_tree "$BUILD_DIR"
REPO_URL="https://github.com/ZqinKing/immortalwrt.git"
REPO_BRANCH="sn-r1"
DNSMASQ_UPSTREAM_REPO="file://$WORK/invalid"
if sync_dnsmasq_upstream_source >"$WORK/invalid.log" 2>&1; then
    echo "FAIL: incomplete upstream dnsmasq directory accepted" >&2
    exit 1
fi
grep -q '^PKG_RELEASE:=1$' "$BUILD_DIR/package/network/services/dnsmasq/Makefile"
[[ -f "$BUILD_DIR/package/network/services/dnsmasq/sentinel" ]]

DNSMASQ_UPSTREAM_REPO="file://$WORK/nonexistent-repo"
if sync_dnsmasq_upstream_source >"$WORK/nonexistent.log" 2>&1; then
    echo "FAIL: nonexistent upstream repository accepted" >&2
    exit 1
fi
grep -q '^PKG_RELEASE:=1$' "$BUILD_DIR/package/network/services/dnsmasq/Makefile"
[[ -f "$BUILD_DIR/package/network/services/dnsmasq/sentinel" ]]
echo "PASS: invalid or unreachable upstream fails closed without damaging destination"

BUILD_DIR="$WORK/build-url-mismatch"
install_dnsmasq_netcontrol_patch
cmp "$BASE_PATH/patches/dnsmasq/300-netcontrol-dns-block.patch" \
    "$BUILD_DIR/package/network/services/dnsmasq/patches/300-netcontrol-dns-block.patch"
sed -i 's/PKG_UPSTREAM_VERSION:=2.93/PKG_UPSTREAM_VERSION:=2.94/' \
    "$BUILD_DIR/package/network/services/dnsmasq/Makefile"
if install_dnsmasq_netcontrol_patch >"$WORK/version_mismatch.log" 2>&1; then
    echo "FAIL: non-2.93 dnsmasq version accepted" >&2
    exit 1
fi
echo "PASS: netcontrol patch installs on 2.93 and rejects mismatched upstream versions"

MUTATED="$WORK/mutated_dnsmasq_fixes.sh"
sed 's/if is_dnsmasq_upstream_source; then/if false; then/' "$DNSMASQ_MODULE" >"$MUTATED"
if bash -euo pipefail -c '
    source "$1"
    git_retry() { return 99; }
    BUILD_DIR="$2"
    REPO_URL="https://github.com/immortalwrt/immortalwrt.git"
    REPO_BRANCH="openwrt-25.12"
    unset DNSMASQ_UPSTREAM_REPO DNSMASQ_UPSTREAM_BRANCH
    sync_dnsmasq_upstream_source
' _ "$MUTATED" "$WORK/build-skip" >"$WORK/mutation.log" 2>&1; then
    echo "FAIL: mutation removing skip guard unexpectedly passed" >&2
    exit 1
fi
echo "PASS: mutation control removing skip guard fails as expected"
