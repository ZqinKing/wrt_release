#!/usr/bin/env bash

get_feeds_path() {
    local feeds_path="$BUILD_DIR/$FEEDS_CONF"
    if [[ -f "$BUILD_DIR/feeds.conf" ]]; then
        feeds_path="$BUILD_DIR/feeds.conf"
    fi
    printf '%s\n' "$feeds_path"
}

append_feed_if_missing() {
    local feeds_path="$1"
    local match_pattern="$2"
    local feed_entry="$3"

    if ! grep -q "$match_pattern" "$feeds_path"; then
        [ -z "$(tail -c 1 "$feeds_path")" ] || echo "" >>"$feeds_path"
        echo "$feed_entry" >>"$feeds_path"
    fi
}

update_feeds() {
    local FEEDS_PATH
    local -a remaining_feeds=()

    FEEDS_PATH=$(get_feeds_path)
    sed -i '/^#/d' "$FEEDS_PATH"
    sed -i '/packages_ext/d' "$FEEDS_PATH"
    sed -i '/video/d' "$FEEDS_PATH"
    sed -i '/[[:space:]]small8[[:space:]]/d' "$FEEDS_PATH"
    sed -i '/[[:space:]]custom_feed[[:space:]]/d' "$FEEDS_PATH"

    append_feed_if_missing "$FEEDS_PATH" "openwrt_bandix" "src-git openwrt_bandix https://github.com/timsaya/openwrt-bandix.git;main"
    append_feed_if_missing "$FEEDS_PATH" "luci_app_bandix" "src-git luci_app_bandix https://github.com/timsaya/luci-app-bandix.git;main"

    if [ ! -f "$BUILD_DIR/include/bpf.mk" ]; then
        touch "$BUILD_DIR/include/bpf.mk"
    fi

    if grep -Eq '^src-[^[:space:]]+[[:space:]]+pon_userspace[[:space:]]' "$FEEDS_PATH"; then
        network_retry ./scripts/feeds update packages
        prepare_legacy_rust_feed_for_index "$BUILD_DIR"
        mapfile -t remaining_feeds < <(
            awk '$1 ~ /^src-/ && $2 != "packages" { print $2 }' "$FEEDS_PATH"
        )
        if (( ${#remaining_feeds[@]} > 0 )); then
            network_retry ./scripts/feeds update "${remaining_feeds[@]}"
        fi
    else
        network_retry ./scripts/feeds update -a
    fi
}

install_feeds() {
    network_retry ./scripts/feeds update -i
    ./scripts/feeds install -a -f
    ./scripts/feeds install -f luci-theme-vantage luci-app-vantage
}
