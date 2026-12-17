#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
BASE_PATH="$ROOT/wrt_core"
SCRIPT_UNDER_TEST="${SCRIPT_UNDER_TEST:-$BASE_PATH/files/uci-defaults/991_custom_settings}"
EXPECTED_HASH='$5$23991c830af3344b$mgRgEwELDXAjE18IlRAoE77otQYb0LJ6hgBkRpdzPO0'
SCENARIO="${1:-fresh-password}"
TMP_PARENT="${TMPDIR:-/tmp}"
mkdir -p "$TMP_PARENT"
WORK=$(mktemp -d "$TMP_PARENT/default-password.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

STUB_BIN="$WORK/stub-bin"
ROOTFS="$WORK/rootfs"
FAKE_LOG="$WORK/events.log"
mkdir -p "$STUB_BIN" "$ROOTFS/etc/init.d"

cat >"$STUB_BIN/sysctl" <<'EOF'
#!/bin/sh
case "${1:-}" in
    -n) printf '%s\n' "${FAKE_CONNTRACK_MAX:-262144}" ;;
    -p) printf 'sysctl:-p\n' >>"$FAKE_LOG" ;;
esac
EOF

cat >"$STUB_BIN/uci" <<'EOF'
#!/bin/sh
case "${1:-}" in
    show)
        if [ "${FAKE_DIRECT_INTERFACE:-0}" = "1" ]; then
            printf "dropbear.main.DirectInterface='lan'\n"
        fi
        ;;
    delete|commit) printf 'uci:%s\n' "$*" >>"$FAKE_LOG" ;;
esac
EOF

cat >"$ROOTFS/etc/init.d/dropbear" <<'EOF'
#!/bin/sh
printf 'dropbear:%s\n' "$*" >>"$FAKE_LOG"
EOF
chmod +x "$STUB_BIN/sysctl" "$STUB_BIN/uci" "$ROOTFS/etc/init.d/dropbear"

case "$SCENARIO" in
    fresh-password|preserve-startup-settings)
        printf 'root::0:99999:7:::\ndaemon:*:0:0:99999:7:::\n' >"$ROOTFS/etc/shadow"
        ;;
    preserve-existing)
        printf 'root:$6$existing-salt$existing-hash:0:99999:7:::\ndaemon:*:0:0:99999:7:::\n' \
            >"$ROOTFS/etc/shadow"
        ;;
    preserve-locked)
        printf 'root:!:0:99999:7:::\ndaemon:*:0:0:99999:7:::\n' >"$ROOTFS/etc/shadow"
        ;;
    *)
        echo "FAIL: unknown scenario: $SCENARIO" >&2
        exit 2
        ;;
esac
cp "$ROOTFS/etc/shadow" "$WORK/shadow.before"

printf 'net.netfilter.nf_conntrack_max = 64000\nnet.ipv4.tcp_syncookies = 1\n' \
    >"$ROOTFS/etc/sysctl.conf"
sed \
    -e "s|/etc/shadow|$ROOTFS/etc/shadow|g" \
    -e "s|/etc/sysctl.conf|$ROOTFS/etc/sysctl.conf|g" \
    -e "s|/etc/init.d/dropbear|$ROOTFS/etc/init.d/dropbear|g" \
    "$SCRIPT_UNDER_TEST" >"$WORK/991_custom_settings.sh"

export FAKE_LOG
: >"$FAKE_LOG"

case "$SCENARIO" in
    preserve-startup-settings)
        export FAKE_CONNTRACK_MAX=65536 FAKE_DIRECT_INTERFACE=1
        ;;
    *)
        export FAKE_CONNTRACK_MAX=262144 FAKE_DIRECT_INTERFACE=0
        ;;
esac

PATH="$STUB_BIN:$PATH" sh "$WORK/991_custom_settings.sh"
actual_hash=$(awk -F: '$1 == "root" { print $2; exit }' "$ROOTFS/etc/shadow")

case "$SCENARIO" in
    fresh-password)
        [[ "$actual_hash" == "$EXPECTED_HASH" ]] || {
            echo "FAIL: fresh root account did not receive the expected password hash" >&2
            exit 1
        }
        cp "$ROOTFS/etc/shadow" "$WORK/shadow.after-first-run"
        PATH="$STUB_BIN:$PATH" sh "$WORK/991_custom_settings.sh"
        cmp "$WORK/shadow.after-first-run" "$ROOTFS/etc/shadow"
        echo "PASS: fresh root password hash is installed and remains stable on rerun"
        ;;
    preserve-existing)
        cmp "$WORK/shadow.before" "$ROOTFS/etc/shadow"
        echo "PASS: an existing root password remains unchanged"
        ;;
    preserve-locked)
        cmp "$WORK/shadow.before" "$ROOTFS/etc/shadow"
        echo "PASS: a locked root account remains locked"
        ;;
    preserve-startup-settings)
        [[ "$actual_hash" == "$EXPECTED_HASH" ]]
        printf 'net.ipv4.tcp_syncookies = 1\nnet.netfilter.nf_conntrack_max = 262144\n' \
            >"$WORK/sysctl.expected"
        cmp "$WORK/sysctl.expected" "$ROOTFS/etc/sysctl.conf"
        printf 'sysctl:-p\nuci:delete dropbear.main.DirectInterface\nuci:commit dropbear\ndropbear:restart\n' \
            >"$WORK/events.expected"
        cmp "$WORK/events.expected" "$FAKE_LOG"
        echo "PASS: password initialization preserves conntrack and Dropbear setup"
        ;;
esac
