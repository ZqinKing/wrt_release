#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
BASE_PATH="$ROOT/wrt_core"
source "$BASE_PATH/modules/custom_feed.sh"
source "${FEED_FIXES_MODULE:-$BASE_PATH/modules/feed_fixes.sh}"
BUILD_DIR=$(mktemp -d)
trap 'rm -rf "$BUILD_DIR"' EXIT
echo "NetWiz wakeup fixture: $BUILD_DIR"
rpcd="$(get_custom_feed_worktree_dir)/luci-app-netwiz/root/usr/libexec/rpcd"
mkdir -p "$rpcd" "$BUILD_DIR/init.d"
cp "$ROOT/tests/fixtures/"{netwiz,netwiz_dev} "$rpcd/"
disable_netwiz_proxy_wakeup

# Every installed service reports enabled. Record probes as well as restarts.
cd "$BUILD_DIR"
printf '%s\n' '#!/bin/sh' 'echo "${0##*/} $1" >>actions' >service
chmod +x service
for app in openclash passwall shadowsocksr bypass vssr homeproxy mihomo nikki passwall2 \
    mosdns tailscale ddns dockerd mwan3; do
    ln -s ../service "init.d/$app"
done

check_wakeup() {
    local script=$1 entry=$2
    shift 2
    sh -n "$rpcd/$script"
    sed 's|/etc/init.d/|./init.d/|g' "$rpcd/$script" >wakeup
    : >actions
    sh -eu -c '
        log() { :; }
        logger() { :; }
        uci() { [ "$*" = "-q get network.wwan" ]; }
        . ./wakeup
        "$1"
        wait
    ' sh "$entry"
    printf '%s\n' "$@" | sort >expected
    if [ "$#" -eq 0 ]; then
        : >expected
    fi
    diff -u expected <(sort actions)
    echo "PASS: $script skips proxy probes and restarts, preserves other services"
}

# WISP prevents mwan3 restart even when enabled.
check_wakeup netwiz restart_depend_apps 'mosdns enabled' 'mosdns restart' \
    'tailscale enabled' 'tailscale restart' 'ddns enabled' 'ddns restart' \
    'dockerd enabled' 'dockerd restart' 'mwan3 enabled'
check_wakeup netwiz_dev wakeup_apps

cp -R "$rpcd" once
disable_netwiz_proxy_wakeup
diff -r once "$rpcd"
echo 'PASS: repeated application leaves both files unchanged'

reject_drift() {
    cp -R "$rpcd" before
    if disable_netwiz_proxy_wakeup >patch.log 2>&1; then
        echo "FAIL: accepted $1" >&2
        exit 1
    fi
    diff -r before "$rpcd"
    rm -r before
    echo "PASS: rejected $1 without partial writes"
}

cp "$ROOT/tests/fixtures/netwiz" "$rpcd/"
reject_drift 'only netwiz_dev patched'
sed 's/homeproxy mihomo/homeproxy mihomo nikki/' "$ROOT/tests/fixtures/netwiz_dev" >"$rpcd/netwiz_dev"
reject_drift 'changed proxy list in second script'
rm "$rpcd/netwiz_dev"
reject_drift 'missing netwiz_dev'
