#!/usr/bin/env bash
# custom_feed 同步、注册和路径辅助。

get_custom_feed_name() {
    printf '%s\n' "custom_feed"
}


get_custom_feed_source_dir() {
    # install 前本地 src-link 的源目录。
    printf '%s\n' "$BUILD_DIR/$(get_custom_feed_name)"
}


get_custom_feed_worktree_dir() {
    # feeds update 后生成的 feeds/custom_feed 工作树。
    printf '%s\n' "$BUILD_DIR/feeds/$(get_custom_feed_name)"
}


get_custom_feed_package_dir() {
    # feeds install 后生成的 package/feeds/custom_feed 目录。
    printf '%s\n' "$BUILD_DIR/package/feeds/$(get_custom_feed_name)"
}


sync_sparse_packages_to_feed_dir() {
    local repo_url="$1"
    local repo_branch="$2"
    local target_dir="$3"
    local repo_label="$4"
    shift 4

    local packages=("$@")
    local tmp_dir
    local missing_packages=()
    local clone_args=(clone --depth 1 --filter=blob:none --sparse)
    local pkg
    local target_pkg

    tmp_dir=$(mktemp -d)

    if [ -n "$repo_branch" ]; then
        clone_args+=(-b "$repo_branch")
    fi

    clone_args+=("$repo_url" "$tmp_dir")

    echo "正在从 $repo_label 稀疏同步指定目录..."
    if ! git_retry "${clone_args[@]}"; then
        echo "错误：从 $repo_url 拉取仓库骨架失败" >&2
        rm -rf "$tmp_dir"
        return 1
    fi

    if ! git_retry -C "$tmp_dir" sparse-checkout set "${packages[@]}"; then
        echo "错误：配置 $repo_label 稀疏检出目录失败" >&2
        rm -rf "$tmp_dir"
        return 1
    fi

    for pkg in "${packages[@]}"; do
        if [ -d "$tmp_dir/$pkg" ]; then
            target_pkg="$target_dir/$pkg"
            if ! mkdir -p "$(dirname "$target_pkg")" || ! rm -rf "$target_pkg" || ! mv "$tmp_dir/$pkg" "$target_pkg"; then
                echo "错误：无法将 $repo_label 的 $pkg 移动到 $target_pkg" >&2
                rm -rf "$tmp_dir"
                return 1
            fi
        else
            missing_packages+=("$pkg")
        fi
    done

    rm -rf "$tmp_dir"

    if [ ${#missing_packages[@]} -ne 0 ]; then
        printf '错误：%s 仓库缺少以下必要目录：\n' "$repo_label" >&2
        printf '  - %s\n' "${missing_packages[@]}" >&2
        return 1
    fi
}


sync_repo_root_package_to_feed_dir() {
    local repo_url="$1"
    local repo_branch="$2"
    local target_dir="$3"
    local repo_label="$4"
    local package_name="$5"
    local tmp_dir
    local clone_args=(clone --depth 1 --filter=blob:none)

    tmp_dir=$(mktemp -d)

    if [ -n "$repo_branch" ]; then
        clone_args+=(-b "$repo_branch")
    fi

    clone_args+=("$repo_url" "$tmp_dir")

    echo "正在从 $repo_label 同步单包仓库..."
    if ! git_retry "${clone_args[@]}"; then
        echo "错误：从 $repo_url 克隆 $repo_label 失败" >&2
        rm -rf "$tmp_dir"
        return 1
    fi

    if [ ! -f "$tmp_dir/Makefile" ]; then
        echo "错误：$repo_label 仓库根目录缺少 OpenWrt 软件包 Makefile" >&2
        rm -rf "$tmp_dir"
        return 1
    fi

    rm -rf "$tmp_dir/.git"
    rm -rf "$target_dir/$package_name"

    if ! mv "$tmp_dir" "$target_dir/$package_name"; then
        echo "错误：无法将 $repo_label 移动到 $target_dir/$package_name" >&2
        rm -rf "$tmp_dir"
        return 1
    fi
}


remove_nested_airoha_npu_package() {
    local package_dir="$1"
    local nested_package_dir="$package_dir/luci-app-airoha-npu"

    if [ -f "$package_dir/Makefile" ] && [ -f "$nested_package_dir/Makefile" ]; then
        if ! rm -rf "$nested_package_dir"; then
            return 1
        fi
        echo "已移除 luci-app-airoha-npu 的重复嵌套包目录：$nested_package_dir"
    fi
}


fix_emmc_health_luci_js_deps() {
    local package_dir="$1"
    local makefile_path="$package_dir/Makefile"

    if [ ! -f "$makefile_path" ]; then
        echo "错误：luci-app-emmc-health Makefile 不存在：$makefile_path" >&2
        return 1
    fi

    if grep -q "luci-js-deps" "$makefile_path"; then
        sed -i '/^[[:space:]]*DEPENDS:=/ s/[[:space:]]*+luci-js-deps//g' "$makefile_path"
        echo "已移除 luci-app-emmc-health 的 luci-js-deps 兼容性依赖。"
    fi
}


fix_airoha_npu_luci_mk() {
    local package_dir="$1"
    local makefile_path

    while IFS= read -r -d '' makefile_path; do
        if grep -qE '^[[:space:]]*include[[:space:]]+\.\./\.\./luci\.mk[[:space:]]*$' "$makefile_path"; then
            sed -i 's|^[[:space:]]*include[[:space:]]\+\.\./\.\./luci\.mk[[:space:]]*$|include $(TOPDIR)/feeds/luci/luci.mk|' "$makefile_path"
            echo "已修复 luci-app-airoha-npu 的 LuCI Makefile 引用：$makefile_path"
        fi
    done < <(find "$package_dir" -type f -name Makefile -print0)
}


register_local_feed_source() {
    local custom_feed_dir="$1"
    local feeds_path="$2"
    local feed_name
    feed_name=$(get_custom_feed_name)

    sed -i "/[[:space:]]$feed_name[[:space:]]/d" "$feeds_path"
    [ -z "$(tail -c 1 "$feeds_path")" ] || echo "" >>"$feeds_path"
    echo "src-link $feed_name $custom_feed_dir" >>"$feeds_path"
    echo "已将 $feed_name 作为本地源 (src-link) 添加到 $feeds_path"
}


install_custom_feed() {
    local feeds_path
    local fullconenat_nft_dir="$BUILD_DIR/package/network/utils/fullconenat-nft"
    local fullconenat_dir="$BUILD_DIR/package/network/utils/fullconenat"
    local custom_feed_dir
    local custom_feed_worktree_dir
    local custom_feed_name

    # 2026-11-07：DDNSTO 远程访问插件。已核实本仓库在用的第三方源
    # https://github.com/kenzok8/small-package.git 顶层已包含 ddnsto 与 luci-app-ddnsto，
    # 因此复用现有 small-package 源稀疏同步，不额外注册新的 feed。
    # luci-app-ddnsto 的 LUCI_DEPENDS 为 +ddnsto +block-mount，两个包需一并同步。
    # 2026-11-07：默认主题改为 Argon。已核实 https://github.com/kenzok8/small-package.git
    # 顶层含 luci-theme-argon 目录（Makefile 中 LUCI_TITLE:=Argon Theme），
    # 因此复用现有 small-package 源稀疏同步，不额外注册 feed。
    # 2026-11-09：X86_64 新增微信推送 luci-app-wechatpush。
    # 已核实仓库在用的 https://github.com/kenzok8/small-package.git 顶层
    # 已有该包目录（Makefile 中 PKG_NAME:=luci-app-wechatpush），其 LUCI_DEPENDS 为
    # +iputils-arping +curl +jq +bash +luci-lua-runtime，故复用现有源稀疏同步，不额外注册 feed。
    local base_custom_feed_packages=(
        xray-core xray-plugin dns2tcp dns2socks haproxy hysteria \
        naiveproxy shadowsocks-rust sing-box v2ray-core v2ray-geodata geoview v2ray-plugin \
        tuic-client chinadns-ng ipt2socks tcping trojan-plus simple-obfs shadowsocksr-libev \
        v2dat ddns-go \
        luci-app-ddns-go taskd luci-lib-xterm luci-lib-taskd luci-app-store quickstart \
        luci-app-quickstart luci-app-istorex luci-app-cloudflarespeedtest netdata luci-app-netdata \
        lucky luci-app-lucky luci-app-openclash luci-app-homeproxy luci-app-amlogic \
        oaf open-app-filter luci-app-oaf easytier luci-app-easytier \
        msd_lite luci-app-msd_lite cups luci-app-cupsd \
        ddnsto luci-app-ddnsto \
        luci-theme-argon luci-app-wechatpush
    )
    # 2026-11-07：DDNSTO 两个目录加入安装后路径校验，确保稀疏同步生效后再继续编译。
    local required_feed_dirs=(
        cups tcping v2ray-geodata luci-lib-taskd luci-app-openclash
        luci-app-quickstart luci-app-store luci-app-homeproxy luci-app-mosdns geo2txt
        luci-app-passwall nikki luci-app-nikki mihomo-meta
        open-app-filter luci-app-oaf lucky luci-app-lucky luci-app-easytier
        luci-app-emmc-health luci-app-airoha-npu
        ddnsto luci-app-ddnsto luci-theme-argon luci-app-argon-config luci-app-turboacc luci-app-wechatpush
    )
    local custom_feed_sources=()
    local missing_feed_dirs=()
    local source_entry
    local repo_label
    local repo_url
    local repo_branch
    local repo_packages
    local repo_package_array=()

    if [ ! -d "$fullconenat_nft_dir" ]; then
        base_custom_feed_packages+=(fullconenat-nft)
    fi
    if [ ! -d "$fullconenat_dir" ]; then
        base_custom_feed_packages+=(fullconenat)
    fi

    # 统一从外部仓库同步指定包，避免分散维护 feeds.conf。
    custom_feed_sources=(
        "kenzok8/small-package|https://github.com/kenzok8/small-package.git||${base_custom_feed_packages[*]}"
        "sbwml/luci-app-mosdns|https://github.com/sbwml/luci-app-mosdns.git|v5|mosdns luci-app-mosdns geo2txt"
        "Openwrt-Passwall/openwrt-passwall|https://github.com/Openwrt-Passwall/openwrt-passwall.git|main|luci-app-passwall"
        "nikkinikki-org/OpenWrt-nikki|https://github.com/nikkinikki-org/OpenWrt-nikki.git|main|nikki luci-app-nikki mihomo-meta"
        # 2026-11-09：X86_64 的 Turboacc。已核实 immortalwrt/luci 未收录 luci-app-turboacc，
        # kenzok8/small-package 只有 other/lean/luci-app-turboacc（非顶层目录）；
        # 本仓库 luci 分支顶层即 luci-app-turboacc 包目录，可稀疏同步后直接落到 custom_feed 根。
        "chenmozhijin/turboacc|https://github.com/chenmozhijin/turboacc.git|luci|luci-app-turboacc"
    )

    feeds_path=$(get_feeds_path)
    custom_feed_name=$(get_custom_feed_name)
    custom_feed_dir=$(get_custom_feed_source_dir)
    custom_feed_worktree_dir=$(get_custom_feed_worktree_dir)

    if [ -d "$custom_feed_dir" ]; then
        echo "清理旧的自定义 feed 目录..."
        rm -rf "$custom_feed_dir"
    fi
    mkdir -p "$custom_feed_dir"

    for source_entry in "${custom_feed_sources[@]}"; do
        IFS='|' read -r repo_label repo_url repo_branch repo_packages <<< "$source_entry"
        read -r -a repo_package_array <<< "$repo_packages"

        if ! sync_sparse_packages_to_feed_dir "$repo_url" "$repo_branch" "$custom_feed_dir" "$repo_label" "${repo_package_array[@]}"; then
            rm -rf "$custom_feed_dir"
            return 1
        fi
    done

    if ! sync_repo_root_package_to_feed_dir "https://github.com/adminchenyu/eMMC-Health.git" "main" "$custom_feed_dir" "adminchenyu/eMMC-Health" "luci-app-emmc-health"; then
        rm -rf "$custom_feed_dir"
        return 1
    fi

    # 2026-11-07：添加 Argon 主题配置插件 luci-app-argon-config。
    # 已核实现有源 kenzok8/small-package 顶层没有该独立包目录（仅有
    # luci-theme-argon/compat/luci-app-argon-config 兼容子目录），因此改用官方单包仓库：
    # 仓库根目录即 OpenWrt 软件包（含 Makefile），适合 sync_repo_root_package_to_feed_dir。
    # 分支留空表示使用仓库默认分支，避免写死分支名导致 clone 失败。
    if ! sync_repo_root_package_to_feed_dir "https://github.com/jerrykuku/luci-app-argon-config.git" "" "$custom_feed_dir" "jerrykuku/luci-app-argon-config" "luci-app-argon-config"; then
        rm -rf "$custom_feed_dir"
        return 1
    fi

    if ! sync_repo_root_package_to_feed_dir "https://github.com/rchen14b/luci-app-airoha-npu.git" "main" "$custom_feed_dir" "rchen14b/luci-app-airoha-npu" "luci-app-airoha-npu"; then
        rm -rf "$custom_feed_dir"
        return 1
    fi

    # 2026-12-22：AdGuardHome 改为仓库内置维护（已从 kenzok8/small-package 拉取到
    # wrt_core/packages 并本地修改配置与修复），构建时不再从上游同步覆盖。
    if [ ! -d "$BASE_PATH/packages/adguardhome" ] || [ ! -d "$BASE_PATH/packages/luci-app-adguardhome" ]; then
        echo "错误：缺少仓库内置的 AdGuardHome 包目录（wrt_core/packages）" >&2
        rm -rf "$custom_feed_dir"
        return 1
    fi
    cp -a "$BASE_PATH/packages/adguardhome" "$custom_feed_dir/"
    cp -a "$BASE_PATH/packages/luci-app-adguardhome" "$custom_feed_dir/"
    echo "已将仓库内置的 adguardhome / luci-app-adguardhome 注入 custom_feed。"

    if ! remove_nested_airoha_npu_package "$custom_feed_dir/luci-app-airoha-npu"; then
        rm -rf "$custom_feed_dir"
        return 1
    fi

    if ! fix_airoha_npu_luci_mk "$custom_feed_dir/luci-app-airoha-npu"; then
        rm -rf "$custom_feed_dir"
        return 1
    fi

    if ! fix_emmc_health_luci_js_deps "$custom_feed_dir/luci-app-emmc-health"; then
        rm -rf "$custom_feed_dir"
        return 1
    fi

    register_local_feed_source "$custom_feed_dir" "$feeds_path"

    echo "正在更新 $custom_feed_name 本地 feed 索引..."
    network_retry ./scripts/feeds update "$custom_feed_name"

    collect_missing_directories "$custom_feed_worktree_dir" required_feed_dirs missing_feed_dirs

    if [ ${#missing_feed_dirs[@]} -ne 0 ]; then
        printf '错误：%s 本地 feed 未生成以下仓库依赖路径：\n' "$custom_feed_name" >&2
        printf '  - %s\n' "${missing_feed_dirs[@]}" >&2
        return 1
    fi

    echo "$custom_feed_name 指定包处理完成并已成功加载到 feeds 体系中！"
}


collect_missing_directories() {
    local base_dir="$1"
    local -n required_dirs_ref="$2"
    local -n missing_dirs_ref="$3"
    local dir_name

    for dir_name in "${required_dirs_ref[@]}"; do
        if [ ! -d "$base_dir/$dir_name" ]; then
            missing_dirs_ref+=("${base_dir#$BUILD_DIR/}/$dir_name")
        fi
    done
}
