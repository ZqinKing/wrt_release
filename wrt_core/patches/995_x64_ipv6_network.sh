#!/bin/sh
# 2026-12-21：X86_64 网络接口 IPv6 默认配置（仅 X64_DEVICE_DEFAULTS=1 的设备注入）。
# 注入：wrt_core/modules/target_fixes.sh 的 apply_x64_device_defaults() 安装到
#       package/base-files/files/etc/uci-defaults/，固件首次启动时执行（排在 15_odhcpd
#       与 config_generate 之后，覆盖 odhcpd 默认在 LAN 上启用的 server 模式）。
#
# 要求：
#   - WAN6 高级设置：IPv6 源路由、委派 IPv6 前缀不勾选，IPv6 前缀分配长度=已禁用；
#     DHCP 服务器 IPv6 设置：指定主接口打勾，RA / DHCPv6 / NDP 均中继，学习路由打勾。
#   - LAN 高级设置：委派 IPv6 前缀不勾选，IPv6 前缀分配长度=已禁用；
#     DHCP 服务器 IPv6 设置：RA / DHCPv6 / NDP 均中继，学习路由打勾，主接口不勾选。

has_network_iface() {
    [ -n "$(uci -q get "network.$1" 2>/dev/null)" ]
}

# --- 接口高级设置 ---
if has_network_iface wan6; then
    uci -q set network.wan6.sourcefilter='0'
    uci -q set network.wan6.delegate='0'
    uci -q delete network.wan6.ip6assign
fi

if has_network_iface lan; then
    uci -q set network.lan.delegate='0'
    uci -q delete network.lan.ip6assign
fi

# --- DHCP 服务器 IPv6 设置：WAN6 作为中继主接口 ---
if has_network_iface wan6; then
    if ! uci -q get dhcp.wan6 >/dev/null 2>&1; then
        uci -q set dhcp.wan6=dhcp
        uci -q set dhcp.wan6.interface='wan6'
    fi
    uci -q set dhcp.wan6.ignore='1'
    uci -q set dhcp.wan6.master='1'
    uci -q set dhcp.wan6.ra='relay'
    uci -q set dhcp.wan6.dhcpv6='relay'
    uci -q set dhcp.wan6.ndp='relay'
    uci -q set dhcp.wan6.ndproxy_routing='1'
fi

# --- DHCP 服务器 IPv6 设置：LAN 作为中继下游 ---
if has_network_iface lan; then
    if ! uci -q get dhcp.lan >/dev/null 2>&1; then
        uci -q set dhcp.lan=dhcp
        uci -q set dhcp.lan.interface='lan'
    fi
    uci -q delete dhcp.lan.master
    uci -q set dhcp.lan.ra='relay'
    uci -q set dhcp.lan.dhcpv6='relay'
    uci -q set dhcp.lan.ndp='relay'
    uci -q set dhcp.lan.ndproxy_routing='1'
fi

uci -q commit network
uci -q commit dhcp

exit 0
