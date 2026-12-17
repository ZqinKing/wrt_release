#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
TEMPINFO_SCRIPT=${TEMPINFO_SCRIPT:-$ROOT/wrt_core/files/misc/tempinfo}
REAL_AWK=$(command -v awk)
export REAL_AWK
mkdir -p "$WORK/bin"

cat >"$WORK/bin/cat" <<'EOF'
#!/bin/sh
case "${1:-}" in
    /sys/class/ieee80211/*)
        [ -f "$WIFI_TEMP_FILE" ] || exit 1
        exec /bin/cat "$WIFI_TEMP_FILE"
        ;;
    *)
        exec /bin/cat "$@"
        ;;
esac
EOF

cat >"$WORK/bin/awk" <<'EOF'
#!/bin/sh
target=
for arg do
    target=$arg
done
if [ "$target" = /sys/class/thermal/thermal_zone0/temp ]; then
    [ -f "$CPU_TEMP_FILE" ] || exit 1
    set -- "$1" "$CPU_TEMP_FILE"
fi
exec "$REAL_AWK" "$@"
EOF
chmod +x "$WORK/bin/cat" "$WORK/bin/awk"

run_tempinfo() {
    env PATH="$WORK/bin:$PATH" \
        WIFI_TEMP_FILE="$WORK/wifi-temp" \
        CPU_TEMP_FILE="$WORK/cpu-temp" \
        sh "$TEMPINFO_SCRIPT"
}

assert_output() {
    local scenario=$1 expected=$2 actual=$3
    if [[ "$actual" != "$expected" ]]; then
        printf 'FAIL: %s expected <%s>, got <%s>\n' "$scenario" "$expected" "$actual" >&2
        return 1
    fi
}

printf '42000\n' >"$WORK/cpu-temp"
assert_output "CPU-only" 'CPU: 42.0°C' "$(run_tempinfo)"
echo "PASS: CPU temperature is reported when Wi-Fi sensor data is absent"

rm -f "$WORK/cpu-temp"
printf '53000\n48000\n' >"$WORK/wifi-temp"
assert_output "Wi-Fi-only" 'WiFi: 53.0°C 48.0°C' "$(run_tempinfo)"
echo "PASS: all Wi-Fi temperatures are reported when CPU data is absent"

printf '42000\n' >"$WORK/cpu-temp"
assert_output "CPU-and-Wi-Fi" 'CPU: 42.0°C, WiFi: 53.0°C 48.0°C' "$(run_tempinfo)"
echo "PASS: CPU and Wi-Fi temperatures are reported together"

rm -f "$WORK/cpu-temp" "$WORK/wifi-temp"
assert_output "no-sensors" 'No temperature info' "$(run_tempinfo)"
echo "PASS: missing temperature sensors have a stable empty result"
