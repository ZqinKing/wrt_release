#!/usr/bin/env bash
# netcontrol 分支 dnsmasq 上游同步与 DNS 阻断补丁安装。

_normalize_dnsmasq_repo_url() {
    local url="${1:-}"
    url="${url%/}"
    url="${url%.git}"
    printf '%s\n' "$url"
}

is_dnsmasq_upstream_source() {
    local upstream_repo="${DNSMASQ_UPSTREAM_REPO:-https://github.com/immortalwrt/immortalwrt.git}"
    local upstream_branch="${DNSMASQ_UPSTREAM_BRANCH:-openwrt-25.12}"
    local current_url expected_url

    current_url=$(_normalize_dnsmasq_repo_url "${REPO_URL:-}")
    expected_url=$(_normalize_dnsmasq_repo_url "$upstream_repo")
    [[ "$current_url" == "$expected_url" && "${REPO_BRANCH:-}" == "$upstream_branch" ]]
}

sync_dnsmasq_upstream_source() {
    local upstream_repo="${DNSMASQ_UPSTREAM_REPO:-https://github.com/immortalwrt/immortalwrt.git}"
    local upstream_branch="${DNSMASQ_UPSTREAM_BRANCH:-openwrt-25.12}"
    local pkg_subpath="package/network/services/dnsmasq"
    local dnsmasq_dir="$BUILD_DIR/$pkg_subpath"
    local parent_dir tmp_dir fetched_dir stage_dir

    if is_dnsmasq_upstream_source; then
        echo "当前构建源已是 ${upstream_repo} (${upstream_branch})，跳过 dnsmasq 上游同步。"
        return 0
    fi

    parent_dir=$(dirname "$dnsmasq_dir")
    if [ ! -d "$parent_dir" ]; then
        echo "错误：dnsmasq 父目录不存在：$parent_dir" >&2
        return 1
    fi

    tmp_dir=$(mktemp -d) || return 1
    if ! git_retry clone --depth 1 --filter=blob:none --sparse -b "$upstream_branch" "$upstream_repo" "$tmp_dir"; then
        rm -rf "$tmp_dir"
        echo "错误：克隆 dnsmasq 上游仓库失败：${upstream_repo} (${upstream_branch})" >&2
        return 1
    fi

    if ! git_retry -C "$tmp_dir" sparse-checkout set "$pkg_subpath"; then
        rm -rf "$tmp_dir"
        echo "错误：sparse-checkout 拉取 ${pkg_subpath} 失败" >&2
        return 1
    fi

    fetched_dir="$tmp_dir/$pkg_subpath"
    if [ ! -f "$fetched_dir/Makefile" ] || [ ! -d "$fetched_dir/files" ] || [ ! -d "$fetched_dir/patches" ]; then
        rm -rf "$tmp_dir"
        echo "错误：拉取的 dnsmasq 目录结构不完整：$fetched_dir" >&2
        return 1
    fi

    stage_dir=$(mktemp -d "$parent_dir/.dnsmasq-sync.XXXXXX") || {
        rm -rf "$tmp_dir"
        return 1
    }
    if ! cp -a "$fetched_dir/." "$stage_dir/" || ! chmod 0755 "$stage_dir"; then
        rm -rf "$stage_dir" "$tmp_dir"
        echo "错误：复制 dnsmasq 上游目录到暂存目录失败" >&2
        return 1
    fi

    rm -rf "$tmp_dir"
    if ! rm -rf "$dnsmasq_dir" || ! mv "$stage_dir" "$dnsmasq_dir"; then
        rm -rf "$stage_dir"
        echo "错误：替换 dnsmasq 目录失败：$dnsmasq_dir" >&2
        return 1
    fi

    echo "已从 ${upstream_repo} (${upstream_branch}) 同步并覆盖 dnsmasq 目录。"
}

install_dnsmasq_netcontrol_patch() {
    local dnsmasq_dir="$BUILD_DIR/package/network/services/dnsmasq"
    local makefile="$dnsmasq_dir/Makefile"
    local patch_file="$BASE_PATH/patches/dnsmasq/300-netcontrol-dns-block.patch"
    local upstream_version

    if [ ! -f "$makefile" ]; then
        echo "错误：dnsmasq Makefile 不存在：$makefile" >&2
        return 1
    fi

    if [ ! -f "$patch_file" ]; then
        echo "错误：dnsmasq 补丁文件不存在：$patch_file" >&2
        return 1
    fi

    upstream_version=$(awk -F':=' '
        /^[[:space:]]*PKG_UPSTREAM_VERSION[[:space:]]*:=/ {
            value = $2
            gsub(/[[:space:]]/, "", value)
            print value
            exit
        }
    ' "$makefile")

    if [ "$upstream_version" != "2.93" ]; then
        echo "错误：dnsmasq PKG_UPSTREAM_VERSION 为 ${upstream_version:-未定义}，期望 2.93" >&2
        return 1
    fi

    install -Dm644 "$patch_file" "$dnsmasq_dir/patches/300-netcontrol-dns-block.patch"
}
