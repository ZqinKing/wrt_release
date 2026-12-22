require("luci.sys")
require("luci.util")
require("io")

local m, s, o, o1
local fs = require "nixio.fs"
local uci = require "luci.model.uci".cursor()

local configpath = uci:get("AdGuardHome", "AdGuardHome", "configpath") or "/etc/AdGuardHome.yaml"
local binpath = uci:get("AdGuardHome", "AdGuardHome", "binpath") or "/usr/bin/AdGuardHome"
local httpport = uci:get("AdGuardHome", "AdGuardHome", "httpport") or "3000"

local function service_running()
	if not fs.access(binpath) then
		return false
	end
	return luci.sys.call("/etc/init.d/AdGuardHome status >/dev/null 2>&1") == 0
end

m = Map("AdGuardHome", "AdGuard Home")
m.description = translate("Free and open source, powerful network-wide ads & trackers blocking DNS server.")
-- 2026-12-22：24.10 的 Lua CBI 兼容层在 on_commit 之后才 uci apply/commit；
-- 开启 apply_on_parse=false 让 CBI 先提交本页配置，on_commit 再按新配置重载。
m.apply_on_parse = false

-- Inject card-style CSS for AGH pages


-- ============================================================
-- Section 1: Basic Settings
-- ============================================================
s = m:section(NamedSection, "AdGuardHome", "AdGuardHome", "基本设置")

o = s:option(Flag, "enabled", translate("Enable"))
o.default = "0"
o.optional = false
o.template = "AdGuardHome/enable_switch"
-- 2026-12-22：优先显示配置中的 enabled（on_commit 自动启用后页面保持一致），
-- 其次才按运行状态判断。
o.cfgvalue = function()
	local e = uci:get("AdGuardHome", "AdGuardHome", "enabled")
	if e == "1" then
		return "1"
	end
	return service_running() and "1" or "0"
end
-- 2026-12-22：enable 开关由页面开关的 AJAX toggle 接口写入，表单保存不再处理 enabled。
-- 该自定义模板未输出 CBI Flag 依赖的 cbi.opt.* 存在标记，Flag.parse 会走 else 分支
-- 调用 remove()，在暂存区留下 `uci del AdGuardHome.AdGuardHome.enabled`（LuCI 显示
-- “未保存的配置”）。这里直接跳过 enabled 的表单解析，既不写入也不删除。
o.parse = function(self, section, novld)
	return false
end

o = s:option(Value, "httpport", translate("Browser management port"))
o.placeholder = "3000"
o.default = "3000"
o.datatype = "port"
o.optional = false

o = s:option(Button, "restart", translate("Update"))
o.inputtitle = translate("Update core version")
o.template = "AdGuardHome/AdGuardHome_check"
o.showfastconfig = not fs.access(configpath)

o = s:option(ListValue, "release_channel", translate("更新通道"),
	translate("正式版稳定；预发布版抢先体验 AdGuard 团队 beta 构建。"))
o:value("stable", translate("正式版 (stable)"))
o:value("beta", translate("预发布版 (beta)"))
o.default = "stable"
o.rmempty = false

local port = luci.sys.exec("awk '/^  port:/{print $2;exit}' " .. configpath .. " 2>/dev/null")
if not port or port == "" then
	port = "?"
end

o = s:option(ListValue, "redirect", port .. translate("Redirect"), translate("AdGuardHome redirect mode"))
o:value("none", translate("不启用"))
o:value("dnsmasq-upstream", translate("作为 dnsmasq 上游服务器"))
o:value("redirect", translate("将 53 端口劫持到 AdGuardHome"))
o:value("exchange", translate("使用 53 端口替代 dnsmasq"))
o.default = "none"
o.optional = true

-- ============================================================
-- Section 2: Paths & Logs
-- ============================================================
s = m:section(NamedSection, "AdGuardHome", "AdGuardHome", "路径与日志")

o = s:option(Value, "binpath", translate("Bin Path"), translate("AdGuardHome Bin path if no bin will auto download"))
o.default = "/usr/bin/AdGuardHome"
o.datatype = "string"
o.optional = false
o.rmempty = false
o.validate = function(self, value)
	if value == "" then return nil end
	if fs.stat(value, "type") == "dir" then
		fs.rmdir(value)
	end
	if fs.stat(value, "type") == "dir" then
		m.message = (m.message or "") .. "\n" .. translate("Error: bin path is a directory")
		return nil
	end
	return value
end

o = s:option(Value, "configpath", translate("Config Path"), translate("AdGuardHome config path"))
o.default = "/etc/AdGuardHome.yaml"
o.datatype = "string"
o.optional = false
o.rmempty = false
o.validate = function(self, value)
	if not value then return nil end
	if fs.stat(value, "type") == "dir" then
		fs.rmdir(value)
	end
	if fs.stat(value, "type") == "dir" then
		m.message = (m.message or "") .. "\n" .. translate("Error: config path is a directory")
		return nil
	end
	return value
end

o = s:option(Value, "workdir", translate("Work dir"), translate("AdGuardHome work dir include rules,audit log and database"))
o.default = "/etc/AdGuardHome"
o.datatype = "string"
o.optional = false
o.rmempty = false
o.validate = function(self, value)
	if value == "" then return nil end
	if fs.stat(value, "type") == "reg" then
		m.message = (m.message or "") .. "\n" .. translate("Error: work dir is a file")
		return nil
	end
	if value:sub(-1) == "/" then
		return value:sub(1, -2)
	end
	return value
end

o = s:option(Value, "logfile", translate("Runtime log file"), translate("AdGuardHome runtime Log file if 'syslog': write to system log;if empty no log"))
o.datatype = "string"
o.rmempty = true
o.validate = function(self, value)
	if value and value ~= "" and fs.stat(value, "type") == "dir" then
		fs.rmdir(value)
	end
	if value and value ~= "" and fs.stat(value, "type") == "dir" then
		m.message = (m.message or "") .. "\n" .. translate("Error: log file is a directory")
		return nil
	end
	return value
end

o = s:option(Flag, "verbose", translate("Verbose log"))
o.default = "0"
o.optional = true

-- ============================================================
-- Section 3: Advanced Settings
-- ============================================================
s = m:section(NamedSection, "AdGuardHome", "AdGuardHome", "高级设置")

o = s:option(ListValue, "upxflag", translate("use upx to compress bin after download"))
o:value("", translate("none"))
o:value("-1", translate("compress faster"))
o:value("-9", translate("compress better"))
o:value("--best", translate("compress best(can be slow for big files)"))
o:value("--brute", translate("try all available compression methods & filters [slow]"))
o:value("--ultra-brute", translate("try even more compression variants [very slow]"))
o.default = ""
o.description = translate("bin use less space,but may have compatibility issues")
o.rmempty = true

o = s:option(Value, "user", translate("Service user"), translate("User the service runs under. If empty, defaults to 'adguardhome'."))
o.placeholder = "adguardhome"
o.datatype = "string"
o.rmempty = true

o = s:option(Value, "group", translate("Service group"), translate("Group the service runs under. If empty, defaults to 'adguardhome'."))
o.placeholder = "adguardhome"
o.datatype = "string"
o.rmempty = true

-- Helper：兼容把旧的 newline-separated 字符串读成 table（仅一次性迁移期需要）
local function split_legacy_list(value)
	if type(value) ~= "string" or value == "" then return value end
	if not value:find("[\r\n]") then return value end
	local t = {}
	for line in value:gmatch("[^\r\n]+") do
		line = line:match("^%s*(.-)%s*$")
		if line ~= "" then t[#t+1] = line end
	end
	return t
end

o = s:option(DynamicList, "jail_mount", translate("只读文件访问"),
	translate("AdGuardHome 可以读取的目录或文件路径，每行一项。"))
o.placeholder = "/etc/hosts"
o.rmempty = true
o.cfgvalue = function(self, section)
	return split_legacy_list(uci:get("AdGuardHome", section, "jail_mount"))
end

o = s:option(DynamicList, "jail_mount_rw", translate("读写文件访问"),
	translate("AdGuardHome 可以读写的目录或文件路径，每行一项。"))
o.placeholder = "/var/log/AdGuardHome"
o.rmempty = true
o.cfgvalue = function(self, section)
	return split_legacy_list(uci:get("AdGuardHome", section, "jail_mount_rw"))
end

-- Probe system memory to suggest a sane MiB cap (≈50% of total RAM)
local total_mem_kb = tonumber(luci.sys.exec("awk '/MemTotal/{print $2}' /proc/meminfo 2>/dev/null")) or 0
local mem_suggest_mib = (total_mem_kb > 0) and math.floor(total_mem_kb / 1024 / 2) or 128

o = s:option(Value, "memlimit", translate("内存上限 (MiB)"),
	translate("达到阈值时主动触发 GC，避免被系统 OOM 杀进程。留空 = 不限制。建议设为系统内存的 50%。"))
o.datatype = "uinteger"
o.placeholder = translate("推荐 ") .. tostring(mem_suggest_mib)
o.rmempty = true

o = s:option(Flag, "waitonboot", translate("On boot when network ok restart"))
o.default = "1"
o.rmempty = true

-- ============================================================
-- Commit handler
-- ============================================================
fs.writefile("/var/run/lucilogpos", "0")

function m.on_commit(map)
	-- 2026-12-22：替换原有 ucitracktest 逻辑（首次保存会跳过重载，且 on_commit 早于
	-- uci commit 时后台重载读到旧 redirect 值，导致选择“作为 dnsmasq 上游服务器”后
	-- dnsmasq 的 DNS 转发没有写入 127.0.0.1#5553）。
	-- 配合 m.apply_on_parse = false（已先提交），在 on_commit 中：
	--   1) 若选择了任重定向模式而服务尚未启用，则自动 enabled=1 并提交，避免
	--      start_service 因 enabled=0 直接跳过 _do_redirect 导致配置不生效；
	--   2) 立即重载 AdGuardHome，由 init 的 _do_redirect 写入 dnsmasq 上游或 nft 重定向。
	local redirect = uci:get("AdGuardHome", "AdGuardHome", "redirect")
	if redirect and redirect ~= "none" then
		if uci:get("AdGuardHome", "AdGuardHome", "enabled") ~= "1" then
			uci:set("AdGuardHome", "AdGuardHome", "enabled", "1")
			uci:commit("AdGuardHome")
		end
	end
	luci.sys.call("/etc/init.d/AdGuardHome reload >/dev/null 2>&1 &")
end

return m
