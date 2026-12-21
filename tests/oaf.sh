#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
BASE_PATH="$ROOT/wrt_core"
source "$BASE_PATH/modules/custom_feed.sh"
source "${FEED_FIXES_MODULE:-$BASE_PATH/modules/feed_fixes.sh}"
BUILD_DIR=$(mktemp -d)
trap 'rm -rf "$BUILD_DIR"' EXIT
echo "OAF startup fixture: $BUILD_DIR"
fixture="$ROOT/tests/fixtures/oaf-appfilter.init"
init="$(get_custom_feed_worktree_dir)/open-app-filter/files/appfilter.init"
mkdir -p "${init%/*}"
cp "$fixture" "$init"
update_oaf_deconfig
sh -n "$init"

# Run the patched service with a private /etc and no host module or HNAT changes.
sed -e '/^\. /d' -e "s|/etc/|$BUILD_DIR/etc/|g" \
    -e "s|/usr/bin/hnat.sh|$BUILD_DIR/hnat.sh|g" "$init" >"$BUILD_DIR/service"
source "$BUILD_DIR/service"
fwx="$BUILD_DIR/etc/config/fwx"
uci() {
    local section=${3#fwx.}
    [[ $1 == -q && $2 == get && $3 == fwx.*.enable ]] || return 1
    awk -v name="${section%.enable}" '
        $1 == "config" { active = ($2 == name) }
        active && $2 == "enable" { gsub(/\047/, "", $3); print $3 }
    ' "$fwx"
}
lsmod() { echo 'oaf'; echo lsmod >>"$BUILD_DIR/actions"; }
modprobe() { echo modprobe >>"$BUILD_DIR/actions"; }
procd_open_instance() { :; }
procd_close_instance() { :; }
procd_set_param() {
    if [[ $1 == command ]]; then echo "$2" >>"$BUILD_DIR/actions"; fi
}

start_service
for section in appfilter macfilter record; do
    [[ $(uci -q get "fwx.$section.enable") == 0 ]]
done
[[ ! -e "$BUILD_DIR/actions" ]]
echo 'PASS: first boot creates disabled defaults and skips startup'

for flags in 000 001 010 011 100 101 110 111; do
    printf 'config appfilter appfilter\n option enable %s\nconfig macfilter macfilter\n option enable %s\nconfig record record\n option enable %s\n' \
        "${flags:0:1}" "${flags:1:1}" "${flags:2:1}" >"$fwx"
    cp "$fwx" "$BUILD_DIR/saved"
    : >"$BUILD_DIR/actions"
    start_service
    cmp "$fwx" "$BUILD_DIR/saved"
    if [[ $flags == 000 ]]; then
        [[ ! -s "$BUILD_DIR/actions" ]]
    else
        diff -u <(printf '%s\n' lsmod /usr/bin/oafd /usr/bin/rule_manager) "$BUILD_DIR/actions"
    fi
    echo "PASS: saved settings $flags"
done

cp "$init" "$BUILD_DIR/once"
update_oaf_deconfig
cmp "$init" "$BUILD_DIR/once"
echo 'PASS: applying the fix twice leaves identical bytes'

reject_drift() {
    if [[ -f "$init" ]]; then
        cp "$init" "$BUILD_DIR/before"
    fi
    if update_oaf_deconfig; then
        echo "FAIL: accepted $1" >&2
        exit 1
    fi
    if [[ -f "$BUILD_DIR/before" ]]; then
        cmp "$BUILD_DIR/before" "$init"
        rm "$BUILD_DIR/before"
    else
        [[ ! -e "$init" ]]
    fi
    echo "PASS: rejected $1"
}
sed 's/option enable 1/option enabled 1/' "$fixture" >"$init"
reject_drift 'changed enable option'
sed 's/ensure_default_configs/load_defaults/g' "$fixture" >"$init"
reject_drift 'changed startup anchor'
rm "$init"
reject_drift 'missing appfilter.init'
