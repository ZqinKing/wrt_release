#!/usr/bin/env bash

readonly LEGACY_RUST_FEED_REPO="https://github.com/immortalwrt/packages.git"
readonly LEGACY_RUST_FEED_REVISION="54a8cd9fc5496dc330ee8c080c486e6cb498d229"

restore_legacy_rust_feed_snapshot() (
    set -e

    local build_root=$1
    local rust_feed_dir="$build_root/feeds/packages/lang/rust"
    local feed_parent
    local tmp_dir
    local rust_makefile
    local rust_version
    local host_build_count

    feed_parent=$(dirname "$rust_feed_dir")
    mkdir -p "$feed_parent"
    if [[ -e "$rust_feed_dir" || -L "$rust_feed_dir" ]]; then
        echo "错误：Rust feed 目录已存在，拒绝覆盖：$rust_feed_dir" >&2
        return 1
    fi

    tmp_dir=$(mktemp -d "$feed_parent/.rust-feed-compat.XXXXXX") || return 1
    trap 'rm -rf -- "$tmp_dir"' EXIT

    if ! git_retry -C "$tmp_dir" init -q ||
        ! git_retry -C "$tmp_dir" fetch --depth 1 --filter=blob:none \
            "$LEGACY_RUST_FEED_REPO" "$LEGACY_RUST_FEED_REVISION" ||
        ! git_retry -C "$tmp_dir" sparse-checkout init --cone ||
        ! git_retry -C "$tmp_dir" sparse-checkout set lang/rust ||
        ! git_retry -C "$tmp_dir" checkout --detach FETCH_HEAD; then
        echo "错误：无法从固定提交恢复 ImmortalWrt lang/rust feed。" >&2
        return 1
    fi

    rust_makefile="$tmp_dir/lang/rust/Makefile"
    if [[ ! -f "$rust_makefile" ||
        ! -f "$tmp_dir/lang/rust/rust-package.mk" ||
        ! -f "$tmp_dir/lang/rust/rust-values.mk" ]]; then
        echo "错误：固定 Rust feed 快照缺少必要文件。" >&2
        return 1
    fi

    rust_version=$(awk -F':=' '
        /^PKG_VERSION:=/ {
            count++
            value = $2
        }
        END {
            if (count != 1) {
                exit 1
            }
            print value
        }
    ' "$rust_makefile") || {
        echo "错误：固定 Rust feed 快照没有唯一的 PKG_VERSION。" >&2
        return 1
    }
    if [[ ! "$rust_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo "错误：固定 Rust feed 快照的 PKG_VERSION 无效：$rust_version" >&2
        return 1
    fi

    host_build_count=$(grep -Fxc '$(eval $(call HostBuild))' "$rust_makefile" || true)
    if [[ "$host_build_count" != "1" ]]; then
        echo "错误：固定 Rust feed 快照不满足 CI Rust host 预编译接口。" >&2
        return 1
    fi
    if [[ -e "$rust_feed_dir" || -L "$rust_feed_dir" ]]; then
        echo "错误：Rust feed 目录在恢复期间已出现，拒绝覆盖：$rust_feed_dir" >&2
        return 1
    fi

    mv -- "$tmp_dir/lang/rust" "$rust_feed_dir"
    echo "已恢复 ImmortalWrt lang/rust $rust_version，供旧版 Rust 包接口使用。"
)

ensure_legacy_rust_feed() {
    local build_root=$1
    local rust_feed_dir="$build_root/feeds/packages/lang/rust"

    if [[ -d "$rust_feed_dir" ]]; then
        if [[ -f "$rust_feed_dir/Makefile" &&
            -f "$rust_feed_dir/rust-package.mk" &&
            -f "$rust_feed_dir/rust-values.mk" ]]; then
            return 0
        fi
        echo "错误：旧版 Rust 接口包需要 Rust feed，但现有目录不完整，拒绝覆盖：$rust_feed_dir" >&2
        return 1
    fi
    if [[ -e "$rust_feed_dir" || -L "$rust_feed_dir" ]]; then
        echo "错误：旧版 Rust 接口包需要 Rust feed，但目标路径不是目录：$rust_feed_dir" >&2
        return 1
    fi

    restore_legacy_rust_feed_snapshot "$build_root"
}

prepare_legacy_rust_feed_for_index() {
    ensure_legacy_rust_feed "$1"
}

restore_legacy_rust_feed() {
    local build_root=${1:-${BUILD_DIR:-}}
    local root
    local makefile

    if [[ -z "$build_root" ]]; then
        echo "错误：未设置 OpenWrt build root。" >&2
        return 1
    fi

    for root in "$build_root/feeds" "$build_root/package" "$build_root/custom_feed"; do
        [[ -d "$root" ]] || continue
        while IFS= read -r -d '' makefile; do
            if grep -Eq '^[[:space:]]*include[[:space:]]+\$\(TOPDIR\)/feeds/packages/lang/rust/rust-package\.mk([[:space:]]|$)' "$makefile"; then
                ensure_legacy_rust_feed "$build_root"
                return
            fi
        done < <(find "$root" -type f -name Makefile -print0)
    done
}
