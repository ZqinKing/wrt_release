#!/usr/bin/env bash

readonly STATE_FILE_NAME=".wrt-rust-prebuilt-state"
readonly GENERATED_INCLUDE="include ./ci-prebuilt.mk"

strip_generated_include() {
    local makefile=$1
    local include_file=$2
    local tmp

    if [[ -f "$makefile" ]] && grep -Fqx "$GENERATED_INCLUDE" "$makefile"; then
        tmp=$(mktemp "${makefile}.XXXXXX")
        awk -v line="$GENERATED_INCLUDE" '$0 != line { print }' "$makefile" >"$tmp"
        chmod --reference="$makefile" "$tmp"
        mv -f -- "$tmp" "$makefile"
    fi
    rm -f -- "$include_file"
}

restore_cached_rust_host() {
    local build_root=$1
    local state_dir=""
    local runner_temp=${RUNNER_TEMP:-/tmp}
    local runner_temp_real
    local state_real
    local state_base
    local state_relative
    local rust_feed="$build_root/feeds/packages/lang/rust"
    local makefile="$rust_feed/Makefile"
    local include_file="$rust_feed/ci-prebuilt.mk"
    local stage_bin="$build_root/staging_dir/host/bin"
    local stamp_dir="$build_root/staging_dir/host/stamp"
    local link_target
    local stale_runner_link=0
    local tool

    if [[ -f "$build_root/$STATE_FILE_NAME" ]]; then
        state_dir=$(<"$build_root/$STATE_FILE_NAME")
    fi
    if [[ -n "$state_dir" ]]; then
        if [[ "$runner_temp" != "/" ]]; then
            runner_temp=${runner_temp%/}
        fi
        runner_temp_real=$(realpath -e -- "$runner_temp" 2>/dev/null) || {
            echo "Invalid Rust cache state path; refusing cleanup." >&2
            return 1
        }
        state_real=$(realpath -e -- "$state_dir" 2>/dev/null) || {
            echo "Invalid Rust cache state path; refusing cleanup." >&2
            return 1
        }
        state_base=${state_real##*/}
        state_relative=${state_real#"$runner_temp_real"/}
        if [[ "$state_relative" == "$state_real" ||
            "$state_relative" != "$state_base" ||
            "$state_dir" != "$state_real" ||
            "$state_real" != "$runner_temp_real/$state_base" ||
            ! "$state_base" =~ ^wrt-rust-prebuilt\.[[:alnum:]]{6}$ ]]; then
            echo "Invalid Rust cache state path; refusing cleanup." >&2
            return 1
        fi
        if [[ ! -d "$state_dir" || -L "$state_dir" ]]; then
            echo "Rust cache state directory is missing or unsafe." >&2
            return 1
        fi
    fi

    strip_generated_include "$makefile" "$include_file"

    if [[ -n "$state_dir" && -d "$state_dir" ]]; then
        mkdir -p "$stage_bin"
        for tool in cargo rustc rustdoc; do
            rm -f -- "$stage_bin/$tool"
            if [[ -e "$state_dir/bin/$tool" || -L "$state_dir/bin/$tool" ]]; then
                cp -a -- "$state_dir/bin/$tool" "$stage_bin/$tool"
            fi
        done

        if [[ -d "$stamp_dir" ]]; then
            rm -f -- "$stamp_dir/.rust_installed"
            if [[ -d "$state_dir/stamp" ]]; then
                cp -a -- "$state_dir/stamp/." "$stamp_dir/"
            fi
        fi
        rm -rf -- "$state_dir"
    else
        for tool in cargo rustc rustdoc; do
            if [[ -L "$stage_bin/$tool" ]]; then
                link_target=$(readlink -- "$stage_bin/$tool")
                case "$link_target" in
                    */staging_dir/host/rustup/toolchains/*)
                        rm -f -- "$stage_bin/$tool"
                        stale_runner_link=1
                        ;;
                esac
            fi
        done
        if (( stale_runner_link )) && [[ -d "$stamp_dir" ]]; then
            rm -f -- "$stamp_dir/.rust_installed"
        fi
    fi
    rm -f -- "$build_root/$STATE_FILE_NAME"
}
