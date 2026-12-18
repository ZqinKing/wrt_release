#!/usr/bin/env bash
set -euo pipefail

readonly HOST_BUILD_MARKER='$(eval $(call HostBuild))'
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$SCRIPT_DIR/rust_host_cache.sh"

skip_prebuilt() {
    echo "Rust host prebuild skipped: $1; keeping the feed's source build."
}

rust_host_is_required() {
    local build_root=$1
    local package_info="$build_root/tmp/.packageinfo"
    local root
    local makefile
    local package
    local enabled
    local found_package

    [[ -f "$build_root/.config" ]] || return 1
    if [[ -s "$package_info" ]]; then
        awk -v config_file="$build_root/.config" '
            FILENAME == config_file {
                if ($0 ~ /^CONFIG_PACKAGE_[^=]+=[ym]$/) {
                    config[$0] = 1
                }
                next
            }
            /^Source-Makefile:/ {
                rust_host = 0
                next
            }
            /^Build-Depends(:|\/host)/ {
                if ($0 ~ /(^|[[:space:]])rust\/host([[:space:]]|$)/) {
                    rust_host = 1
                }
                next
            }
            /^Package:[[:space:]]+/ {
                package = $2
                if (rust_host && (("CONFIG_PACKAGE_" package "=y") in config ||
                                  ("CONFIG_PACKAGE_" package "=m") in config)) {
                    found = 1
                }
            }
            END {
                exit(found ? 0 : 1)
            }
        ' "$build_root/.config" "$package_info" && return 0
    fi

    for root in "$build_root/package" "$build_root/feeds" "$build_root/custom_feed"; do
        [[ -d "$root" ]] || continue
        while IFS= read -r makefile; do
            awk '
                /^[[:space:]]*(PKG_BUILD_DEPENDS|HOST_BUILD_DEPENDS)[[:space:]]*[:+?]?=/ {
                    line = $0
                    while (line ~ /\\[[:space:]]*$/) {
                        sub(/\\[[:space:]]*$/, "", line)
                        if ((getline next_line) <= 0) {
                            break
                        }
                        line = line " " next_line
                    }
                    if (line ~ /(^|[[:space:]])rust\/host([[:space:]]|$)/) {
                        found = 1
                    }
                }
                END {
                    exit(found ? 0 : 1)
                }
            ' "$makefile" || continue
            found_package=0
            while IFS= read -r package; do
                [[ -n "$package" ]] || continue
                found_package=1
                for enabled in y m; do
                    if grep -Fqx "CONFIG_PACKAGE_${package}=$enabled" "$build_root/.config"; then
                        return 0
                    fi
                done
            done < <(
                awk '
                    /^[[:space:]]*PKG_NAME[[:space:]]*:=/ {
                        package_name = $0
                        sub(/^[^:]*:=/, "", package_name)
                        sub(/^[[:space:]]+/, "", package_name)
                        sub(/[[:space:]]+$/, "", package_name)
                    }
                    /^[[:space:]]*define[[:space:]]+Package\// {
                        name = $2
                        sub(/^Package\//, "", name)
                        sub(/\/.*/, "", name)
                        gsub(/\$\((PKG_NAME)\)|\$\{PKG_NAME\}/, package_name, name)
                        if (name !~ /\$/) {
                            print name
                        }
                    }' "$makefile"
            )
            if (( ! found_package )); then
                package=$(sed -n -E 's/^[[:space:]]*PKG_NAME[[:space:]]*:=+[[:space:]]*//p' "$makefile" | head -n 1)
                for enabled in y m; do
                    if [[ -n "$package" ]] &&
                        grep -Fqx "CONFIG_PACKAGE_${package}=$enabled" "$build_root/.config"; then
                        return 0
                    fi
                done
            fi
        done < <(find "$root" -type f -name Makefile -print)
    done
    return 1
}

prepare_rust_host() {
    local build_root=$1
    local rust_feed="$build_root/feeds/packages/lang/rust"
    local makefile="$rust_feed/Makefile"
    local include_file="$rust_feed/ci-prebuilt.mk"
    local template="$SCRIPT_DIR/rust_prebuilt.mk"
    local stage_root="$build_root/staging_dir/host"
    local stage_bin="$stage_root/bin"
    local stamp_dir="$stage_root/stamp"
    local state_dir=""
    local rustup_bin=""
    local rust_version=""
    local rust_target=""
    local rust_root=""
    local marker_count=0
    local tmp
    local tool

    restore_cached_rust_host "$build_root"

    if [[ ! -f "$makefile" || ! -f "$template" ]]; then
        skip_prebuilt "Rust feed Makefile or CI template is missing"
        return 0
    fi

    if ! rust_host_is_required "$build_root"; then
        skip_prebuilt "no enabled package depends on rust/host"
        return 0
    fi

    marker_count=$(grep -Fxc "$HOST_BUILD_MARKER" "$makefile" || true)
    if [[ "$marker_count" != "1" ]]; then
        skip_prebuilt "Rust HostBuild anchor is missing or ambiguous"
        return 0
    fi

    if ! rust_version=$(awk -F':=' '/^PKG_VERSION:=/ { count++; value=$2 } END { if (count == 1) print value; else exit 1 }' "$makefile"); then
        skip_prebuilt "Rust feed does not declare one PKG_VERSION"
        return 0
    fi
    if [[ ! "$rust_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        skip_prebuilt "Rust feed version is not a stable semver"
        return 0
    fi

    rustup_bin=$(command -v rustup || true)
    if [[ -z "$rustup_bin" ]]; then
        for tool in "$HOME/.cargo/bin/rustup" /usr/bin/rustup; do
            if [[ -x "$tool" ]]; then
                rustup_bin=$tool
                break
            fi
        done
    fi
    if [[ -z "$rustup_bin" ]]; then
        skip_prebuilt "rustup is unavailable on this runner"
        return 0
    fi

    if ! rust_target=$(make -C "$build_root" --no-print-directory -s -f - TOPDIR="$build_root" ci-rust-target <<'MAKE'
include $(TOPDIR)/rules.mk
include $(TOPDIR)/feeds/packages/lang/rust/rust-values.mk
.PHONY: ci-rust-target
ci-rust-target:
	@printf '%s\n' '$(RUSTC_TARGET_ARCH)'
MAKE
    ); then
        skip_prebuilt "Rust target triple could not be resolved"
        return 0
    fi
    if [[ ! "$rust_target" =~ ^[[:alnum:]_.-]+$ ]]; then
        skip_prebuilt "Rust target triple is empty or invalid"
        return 0
    fi

    mkdir -p "$stage_root/rustup"
    export RUSTUP_HOME="$stage_root/rustup"
    if ! "$rustup_bin" toolchain install "$rust_version" --profile minimal; then
        skip_prebuilt "Rust $rust_version could not be installed"
        return 0
    fi
    if ! "$rustup_bin" target add --toolchain "$rust_version" "$rust_target"; then
        skip_prebuilt "Rust target $rust_target could not be installed"
        return 0
    fi

    if ! rust_root=$("$rustup_bin" run "$rust_version" rustc --print sysroot); then
        skip_prebuilt "Rust sysroot could not be resolved"
        return 0
    fi
    for tool in cargo rustc rustdoc; do
        if [[ ! -x "$rust_root/bin/$tool" ]]; then
            skip_prebuilt "Rust toolchain is missing $tool"
            return 0
        fi
    done
    if [[ ! -d "$rust_root/lib/rustlib/$rust_target/lib" ]]; then
        skip_prebuilt "Rust target standard library is missing"
        return 0
    fi

    state_dir=$(mktemp -d "$(realpath -e -- "${RUNNER_TEMP:-/tmp}")/wrt-rust-prebuilt.XXXXXX")
    mkdir -p "$state_dir/bin" "$state_dir/stamp" "$stage_bin"
    for tool in cargo rustc rustdoc; do
        if [[ -e "$stage_bin/$tool" || -L "$stage_bin/$tool" ]]; then
            cp -a -- "$stage_bin/$tool" "$state_dir/bin/$tool"
        fi
    done
    if [[ -e "$stamp_dir/.rust_installed" || -L "$stamp_dir/.rust_installed" ]]; then
        cp -a -- "$stamp_dir/.rust_installed" "$state_dir/stamp/.rust_installed"
        rm -f -- "$stamp_dir/.rust_installed"
    fi
    printf '%s\n' "$state_dir" >"$build_root/$STATE_FILE_NAME"
    trap 'status=$?; trap - EXIT; restore_cached_rust_host "$build_root"; exit "$status"' EXIT

    for tool in cargo rustc rustdoc; do
        ln -sfn -- "$rust_root/bin/$tool" "$stage_bin/$tool"
    done

    tmp=$(mktemp "$rust_feed/ci-prebuilt.mk.XXXXXX")
    {
        printf 'CI_RUST_ROOT:=%s\n' "$rust_root"
        cat "$template"
    } >"$tmp"
    mv -f -- "$tmp" "$include_file"

    tmp=$(mktemp "$makefile.XXXXXX")
    if ! awk -v marker="$HOST_BUILD_MARKER" -v include_line="$GENERATED_INCLUDE" '
        $0 == include_line { next }
        $0 == marker { matches++; print include_line }
        { print }
        END { if (matches != 1) exit 1 }
    ' "$makefile" >"$tmp"; then
        rm -f -- "$tmp"
        skip_prebuilt "Rust HostBuild anchor changed during patching"
        return 0
    fi
    chmod --reference="$makefile" "$tmp"
    mv -f -- "$tmp" "$makefile"

    echo "Using cached runner Rust $rust_version for $rust_target."
    trap - EXIT
}

if [[ $# -ne 2 ]]; then
    echo "Usage: $0 <prepare|cleanup> <build-root>" >&2
    exit 2
fi

action=$1
build_root=$(cd -- "$2" && pwd)

case "$action" in
    prepare)
        prepare_rust_host "$build_root"
        ;;
    cleanup)
        restore_cached_rust_host "$build_root"
        ;;
    *)
        echo "Unsupported action: $action" >&2
        exit 2
        ;;
esac
