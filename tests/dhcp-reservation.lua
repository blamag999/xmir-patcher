-- Run from the repository root with Lua 5.1 (or texlua).
local dhcp = dofile("data/custom_ui/dhcp_reservation.lua")
local config = "/etc/config/dhcp"
local work = "/etc/.xmir-dhcp.test"
local staged = work .. "/xmir_dhcp_reservation"
local original = work .. "/original"
local replacement = work .. "/replacement"
local a, b = "02:00:00:00:00:01", "02:00:00:00:00:02"
local dnsfile, leasefile = "/var/etc/dnsmasq.conf.cfg1", "/tmp/custom.leases"
local function normalize(value)
	if type(value) ~= "string" then return end
	value = value:upper():gsub("-", ":")
	if value:match("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") then return value end
end

local function fixture(hosts)
	local f = { reloads = 0, pid = 31, files = {}, configs = {}, hosts = hosts or {} }
	local function render()
		local lines = { "# dnsmasq", "dhcp-range=set:lan,10.1.4.5,10.1.5.240,255.255.254.0,12h",
			"dhcp-leasefile=" .. leasefile, "resolv-file=/tmp/tx3-dns/resolv.conf" }
		for _, host in ipairs(f.configs[f.files[config]]) do
			lines[#lines + 1] = "dhcp-host=" .. table.concat(type(host.mac) == "table" and host.mac or { host.mac }, ",") .. "," .. host.ip
		end
		f.files[dnsfile] = table.concat(lines, "\n") .. "\n"
		f.files["/proc/" .. f.pid .. "/cmdline"] = "/usr/sbin/dnsmasq\0-C\0" .. dnsfile .. "\0-k\0"
	end
	f.files[config] = "stock"
	f.configs.stock = f.hosts
	f.files[leasefile] = "0 " .. a .. " 10.1.4.20 test-client *\n1 " .. b .. " 10.1.4.21 expired *\n"
	render()
	io.open = function(path)
		local text = f.files[path]
		if text then return { read = function() return text end, close = function() end } end
	end
	local cursor = {}
	function cursor:load()
		return not f.load_fails
	end
	function cursor:foreach(_, kind, visit)
		if not kind then return false end
		if kind == "host" then
			for _, host in ipairs(f.draft) do visit(host) end
			return #f.draft > 0
		elseif kind == "dnsmasq" then visit({ leasefile = leasefile })
		elseif kind == "dhcp" then visit({ interface = "lan", start = "5", leasetime = "12h" }) end
		return true
	end
	function cursor:add()
		f.draft[#f.draft + 1] = { [".type"] = "host", [".name"] = "cfg_new" }
		return "cfg_new"
	end
	function cursor:set(_, name, key, value)
		for _, host in ipairs(f.draft) do
			if host[".name"] == name then host[key] = value; return true end
		end
	end
	function cursor:delete(_, name)
		for i, host in ipairs(f.draft) do
			if host[".name"] == name then table.remove(f.draft, i); return true end
		end
	end
	function cursor:commit()
		local version = "revision" .. f.reloads
		f.configs[version] = f.draft
		f.files[staged] = version
		return true
	end
	local sys = {}
	function sys.exec(cmd)
		if cmd:find("uci changes", 1, true) then return f.pending and "changesXMIR_CLEAN" or "XMIR_CLEAN" end
		if cmd:find("mktemp", 1, true) then return work .. "\n" end
		if cmd:find("for d in", 1, true) then return work .. "\n" end
		if cmd:find("pidof", 1, true) then return tostring(f.pid) end
		if cmd:find("ubus call", 1, true) then return "lan" end
		if cmd:find("ip -4 addr", 1, true) then return "inet 10.1.4.1/23\n    inet 10.1.5.2/32" end
		if cmd:find("ip -4 neigh", 1, true) then return f.neighbor or "" end
		error(cmd)
	end
	function sys.call(cmd)
		cmd = assert(cmd:match("^(.*) >/dev/null 2>&1$"))
		if cmd:find("cp -p " .. config, 1, true) == 1 then
			f.files[original], f.files[staged] = f.files[config], f.files[config]
		elseif cmd:match("^cp %-p %S+ %S+$") then
			f.files[replacement] = f.truncate_copy and "" or f.files[assert(cmd:match("^cp %-p (%S+) "))]
		elseif cmd:find("cmp -s ", 1, true) == 1 then
			return f.files[cmd:match("^cmp %-s (%S+) ")] == f.files[config] and 0 or 1
		elseif cmd:find("mv -f ", 1, true) == 1 then
			f.files[config] = f.files[replacement]
		elseif cmd == "/etc/init.d/dnsmasq reload" then
			f.reloads = f.reloads + 1
			if f.fail_reload == f.reloads then return 1 end
			f.pid = f.pid + 1
			render()
		elseif cmd:find("rm -rf ", 1, true) == 1 then
			f.files[original] = nil
		elseif cmd ~= "/usr/sbin/dnsmasq --test -C " .. dnsfile and cmd ~= "sleep 1" then error(cmd) end
		return 0
	end
	f.ctx = {
		sys = sys, normalize = normalize, lan = "br-lan", fs = {},
		nixio = { open = function() return { lock = function() return not f.busy end, close = function() end } end },
		decode = function() return { up = true, l3_device = "br-lan", ["ipv4-address"] = {{ address = "10.1.4.1", mask = 23 }} } end,
		cursor = function()
			f.draft = {}
			for i, host in ipairs(f.configs[f.files[config]]) do
				f.draft[i] = {}
				for k, v in pairs(host) do f.draft[i][k] = v end
			end
			return cursor
		end
	}
	function f:write(mac, ip, old, remove)
		return dhcp.update(self.ctx, mac, ip, old, remove)
	end
	return f
end

local function expect(code, result)
	assert(result.code == code, ("expected %s, got %s"):format(tostring(code), tostring(result.code)))
end
local function host(mac, ip, extra)
	local result = { [".type"] = "host", [".name"] = "cfg_other", mac = mac, ip = ip, name = "offline" }
	for k, v in pairs(extra or {}) do result[k] = v end
	return result
end

local f = fixture({ host(b, "10.1.5.55", { leasetime = "3h" }) })
local leases = {}
assert(dhcp.leases(f.ctx.cursor(), function(mac, ip) leases[mac] = ip end))
assert(leases[a] == "10.1.4.20" and not leases[b])
local devices = { [a] = { ip = leases[a] } }
assert(dhcp.annotate(f.ctx.cursor(), normalize, devices))
assert(devices[a].reservation_available and devices[b].saved_only)
assert(devices[b].reservation_ip == "10.1.5.55" and devices[b].reservation_editable and not devices[b].reservation_removable)
assert(f:write("02-00-00-00-00-01", "10.1.4.20", "").ok)
assert(f:write(a, "10.1.4.20", "").ok and f.reloads == 1)
assert(f:write(a, "10.1.5.20", "10.1.4.20").ok)
expect("changed", f:write(a, "10.1.5.21", "10.1.4.20"))
assert(f:write(a, nil, "10.1.5.20", true).ok)
assert(f:write(a, nil, "10.1.5.20", true).ok and f.reloads == 3)
assert(#f.configs[f.files[config]] == 1 and f.configs[f.files[config]][1].leasetime == "3h")
expect("complex", f:write(b, nil, "10.1.5.55", true))
expect("subnet", f:write(a, "10.1.6.20", ""))
expect("invalid", f:write(a, "10.1.4.999", ""))
expect("invalid", f:write(a, "10.1.4.20; echo test", ""))
expect("invalid", f:write(a .. ";", "10.1.4.20", ""))
expect("duplicate", f:write(a, "10.1.5.55", ""))
for _, ip in ipairs({ "10.1.4.1", "10.1.4.0", "10.1.5.255", "10.1.5.2" }) do
	expect("reserved_address", f:write(a, ip, ""))
end
f.files[leasefile] = "0 " .. b .. " 10.1.4.22 occupied *\n"
expect("occupied", f:write(a, "10.1.4.22", ""))
f.neighbor = "10.1.4.23 dev br-lan lladdr " .. b .. " STALE\n"
expect("occupied", f:write(a, "10.1.4.23", ""))
f.files["/proc/net/arp"] = "10.1.4.24 0x1 0x2 " .. b .. " * br-lan\n"
expect("occupied", f:write(a, "10.1.4.24", ""))
f.pending = true
expect("pending", f:write(a, "10.1.4.20", ""))
f.pending, f.busy = false, true
expect("busy", f:write(a, "10.1.4.20", ""))
f = fixture({ host({ a, b }, "10.1.4.20") })
expect("complex", f:write(a, "10.1.4.21", "10.1.4.20"))
f = fixture()
local empty_devices = { [a] = { ip = "10.1.4.20" } }
assert(dhcp.annotate(f.ctx.cursor(), normalize, empty_devices))
assert(empty_devices[a].reservation_available)
f.load_fails = true
assert(not dhcp.annotate(f.ctx.cursor(), normalize, {}))
expect("unavailable", f:write(a, "10.1.4.20", ""))
f = fixture()
f.truncate_copy = true
expect("save", f:write(a, "10.1.4.20", ""))
assert(f.files[config] == "stock" and f.reloads == 0)
f = fixture()
f.fail_reload = 1
expect("rolled_back", f:write(a, "10.1.4.20", ""))
assert(f.files[config] == "stock" and f.reloads == 2 and f.files[original] == nil)
f = fixture()
f.files[dnsfile] = f.files[dnsfile] .. "dhcp-host=" .. b .. ",10.1.4.20\n"
expect("runtime_conflict", f:write(a, "10.1.4.20", ""))
print("DHCP reservation mock tests passed")

-- The firmware LuCI dispatcher supplies the authenticated session. Verify the
-- controller's additional method and same-origin AJAX guard independently.
module = module or function() end
local rejected, method, header
local http = {
	formvalue = function(key) if key == "action" then return "device_reserve" end end,
	getenv = function(key) return key == "REQUEST_METHOD" and method or header end,
	prepare_content = function() end,
	write_json = function(result) rejected = result end
}
package.loaded["luci.http"] = http
package.loaded["luci.sys"] = {}
local controller = assert(loadfile("data/custom_ui/custom.lua"))
controller()
local api = action_api or package.loaded["luci.controller.web.custom"].action_api
method, header = "GET", "XMLHttpRequest"
api()
expect("request", rejected)
method, header = "POST", nil
api()
expect("request", rejected)
print("DHCP reservation request guards passed")
