local M = {}
local CONFIG = "/etc/config/dhcp"
local INIT = "/etc/init.d/dnsmasq"
local function fail(code)
	return { ok = false, code = code }
end

local function ipv4(value)
	if type(value) ~= "string" then return nil end
	local a, b, c, d = value:match("^(%d%d?%d?)%.(%d%d?%d?)%.(%d%d?%d?)%.(%d%d?%d?)$")
	if not a then return nil end
	local n = 0
	for _, part in ipairs({ a, b, c, d }) do
		local octet = tonumber(part)
		if octet > 255 or tostring(octet) ~= part then return nil end
		n = n * 256 + octet
	end
	return n
end

local function read(path, mode)
	local f = io.open(path, mode or "r")
	if not f then return nil end
	local data = f:read("*a")
	f:close()
	return data
end

local function rows(text)
	return (text or ""):gmatch("[^\r\n]+")
end

local function option_words(value)
	return table.concat(type(value) == "table" and value or { value or "" }, " ")
end

local function disabled(value)
	return value == "0" or value == "off" or value == "false" or value == "no" or value == "disabled"
end

local function reservations(cursor, normalize, package)
	package = package or "dhcp"
	-- Xiaomi UCI can return false for an untyped iterator or an empty match.
	if not cursor:load(package) then return nil end
	local hosts, by_mac = {}, {}
	cursor:foreach(package, "host", function(section)
		local entry = { section = section, macs = {}, ip = ipv4(section.ip), enabled = not disabled(section.enable) }
		local tokens = 0
		for word in option_words(section.mac):gmatch("%S+") do
			tokens = tokens + 1
			local mac = normalize(word)
			if mac then
				entry.macs[#entry.macs + 1] = mac
				by_mac[mac] = by_mac[mac] or {}
				table.insert(by_mac[mac], entry)
			end
		end
		entry.editable = entry.enabled and entry.ip ~= nil and tokens == 1 and #entry.macs == 1
			and not section.duid and not section.hostid and not section.tag and not section.networkid
		entry.removable = entry.editable
		for key in pairs(section) do
			if key:sub(1, 1) ~= "." and key ~= "ip" and key ~= "mac" and key ~= "name" and key ~= "enable" then
				entry.removable = false
			end
		end
		hosts[#hosts + 1] = entry
	end)
	return hosts, by_mac
end

local function lease_path(cursor, package)
	local path, count = nil, 0
	cursor:foreach(package or "dhcp", "dnsmasq", function(s)
		if s.disabled == nil or disabled(s.disabled) then
			count = count + 1
			path = s.leasefile or "/tmp/dhcp.leases"
		end
	end)
	if count == 1 and type(path) == "string" and path:sub(1, 1) == "/" then return path end
end

function M.leases(cursor, visit, package)
	local path = lease_path(cursor, package)
	local text = path and read(path)
	for line in rows(text) do
		local expires, mac, ip, hostname = line:match("^(%d+)%s+(%S+)%s+(%S+)%s+(%S+)")
		expires = tonumber(expires)
		if expires and (expires == 0 or expires > os.time()) and ipv4(ip) then visit(mac, ip, hostname) end
	end
	return text ~= nil
end

function M.annotate(cursor, normalize, devices)
	local hosts, by_mac = reservations(cursor, normalize)
	if not hosts then return false end
	for mac, entries in pairs(by_mac) do
		for _, entry in ipairs(entries) do
			if entry.ip and entry.enabled then
				local device = devices[mac] or { mac = mac, saved_only = true }
				devices[mac] = device
				device.reservation_ips = device.reservation_ips or {}
				device.reservation_ips[#device.reservation_ips + 1] = entry.section.ip
				device.reservation_ip = device.reservation_ip or entry.section.ip
				device.ip = device.ip or entry.section.ip
				device.hostname = device.hostname or entry.section.name
				device.reservation_editable = #entries == 1 and entry.editable
				device.reservation_removable = #entries == 1 and entry.removable
			end
		end
	end
	for mac, device in pairs(devices) do
		device.reservation_available = by_mac[mac] == nil and not device.saved_only
	end
	return true
end

local function lan_check(sys, decode, lan, ip)
	local ok, status = pcall(decode, sys.exec("ubus call network.interface.lan status 2>/dev/null") or "")
	if not ok or type(status) ~= "table" or status.up ~= true or status.l3_device ~= lan then return "unavailable" end
	local matching = 0
	for _, address in ipairs(status["ipv4-address"] or {}) do
		local router, prefix = ipv4(address.address), tonumber(address.mask)
		if router and prefix and prefix >= 1 and prefix <= 30 and prefix % 1 == 0 then
			local size = 2 ^ (32 - prefix)
			local network = math.floor(router / size) * size
			if ip >= network and ip < network + size then
				if ip == router or ip == network or ip == network + size - 1 then return "reserved_address" end
				matching = matching + 1
			end
		end
	end
	if matching ~= 1 then return "subnet" end
	local addresses = sys.exec("ip -4 addr show 2>/dev/null") or ""
	if not addresses:find("inet ", 1, true) then return "unavailable" end
	for addr in addresses:gmatch("%sinet%s+(%d+%.%d+%.%d+%.%d+)/") do
		if ipv4(addr) == ip then return "reserved_address" end
	end
end

local function occupied(cursor, sys, normalize, lan, target, mac, package)
	local conflict = false
	local function check(raw_mac, ip)
		local owner = normalize(raw_mac)
		if target and ipv4(ip) == target and owner ~= mac then conflict = true end
	end
	if target then M.leases(cursor, check, package) end
	for line in rows(read("/proc/net/arp")) do
		local ip, flags, owner, dev = line:match("^(%S+)%s+%S+%s+0x(%x+)%s+(%S+)%s+%S+%s+(%S+)")
		if flags and dev == lan and math.floor(tonumber(flags, 16) / 2) % 2 == 1 then check(owner, ip) end
	end
	for line in rows(sys.exec("ip -4 neigh show 2>/dev/null")) do
		local ip, dev, owner = line:match("^(%S+)%s+dev%s+(%S+)%s+lladdr%s+(%S+)")
		if dev == lan then check(owner, ip) end
	end
	for line in rows(read("/etc/ethers")) do
		local owner, ip = line:match("^%s*([^#%s]+)%s+(%S+)")
		if normalize(owner) == mac or (target and owner and ipv4(ip) == target) then conflict = true end
	end
	return conflict
end

local function running(sys)
	local pid = (sys.exec("pidof dnsmasq 2>/dev/null") or ""):match("^%s*(%d+)%s*$")
	local cmd = pid and read("/proc/" .. pid .. "/cmdline", "rb")
	local path = cmd and cmd:match("%z%-C%z(/var/etc/dnsmasq%.conf%.[%w_]+)%z")
	local text = path and read(path)
	if text and text:match("[\r\n]dhcp%-range=[^\r\n]*%d+%.%d+%.%d+%.%d+") then
		return path, text, pid
	end
end

local function runtime_hosts(text, normalize, mac, old, target, fs)
	local contents, visited, bytes = { text }, {}, #text
	local function include(path)
		if not path:match("^/[%w_./%-]+$") or visited[path] or #contents >= 64 then return false end
		local stat = fs.stat(path)
		if not stat or stat.type ~= "reg" or bytes + stat.size > 262144 then return false end
		local data = read(path)
		if not data then return false end
		bytes = bytes + #data
		visited[path] = true
		contents[#contents + 1] = data
		return true
	end
	local index = 1
	while index <= #contents do
		for line in rows(contents[index]) do
			local file = line:match("^%s*conf%-file%s*=%s*(%S+)%s*$")
			local dir = line:match("^%s*conf%-dir%s*=%s*(%S+)%s*$")
			if file and not include(file) then return false end
			if dir then
				if not dir:match("^/[%w_./%-]+$") then return false end
				local files = fs.dir(dir)
				if not files then return false end
				for name in files do
					if not name:match("^%.") and not name:match("~$") and not name:match("^#.*#$") then
						local candidate = dir .. "/" .. name
						local stat = fs.stat(candidate)
						if stat and stat.type ~= "dir" and not include(candidate) then return false end
					end
				end
			end
		end
		index = index + 1
	end
	text = table.concat(contents, "\n")
	local found = false
	for line in rows(text) do
		local options = line:match("^%s*dhcp%-host%s*=%s*(.+)$")
		if options then
			local same_mac, same_ip, old_ip = false, false, false
			for option in options:gmatch("[^,]+") do
				if normalize(option) == mac then same_mac = true end
				if target and ipv4(option) == target then same_ip = true end
				if old and option == old then old_ip = true end
			end
			if same_mac and old_ip then
				if found then return false end
				found = true
			elseif same_mac or same_ip then
				return false
			end
		elseif line:match("^%s*dhcp%-hostsfile%s*=") or line:match("^%s*dhcp%-hostsdir%s*=") then
			return false
		end
	end
	return (old ~= nil) == found
end

local function command(sys, cmd)
	return sys.call(cmd .. " >/dev/null 2>&1") == 0
end

local function clean_uci(sys)
	return sys.exec("uci changes dhcp 2>/dev/null && printf XMIR_CLEAN") == "XMIR_CLEAN"
end

local function apply(sys, verify, previous_pid)
	if not command(sys, INIT .. " reload") then return false end
	for attempt = 1, 5 do
		if attempt > 1 then command(sys, "sleep 1") end
		local path, text, pid = running(sys)
		if path and pid ~= previous_pid and verify(text) and command(sys, "/usr/sbin/dnsmasq --test -C " .. path) then return true end
	end
	return false
end

local STAGED_PACKAGE = "xmir_dhcp_reservation"

local function transaction(ctx, work, mac, requested, expected, removing)
	local sys, normalize, lan = ctx.sys, ctx.normalize, ctx.lan
	if not clean_uci(sys) then return fail("pending") end
	if not command(sys, "cp -p " .. CONFIG .. " " .. work .. "/original && cp -p " .. work .. "/original " .. work .. "/" .. STAGED_PACKAGE) then
		return fail("backup")
	end
	local cursor = ctx.cursor(work, work .. "/delta")
	local hosts, by_mac = reservations(cursor, normalize, STAGED_PACKAGE)
	local path, runtime, previous_pid = running(sys)
	local lease = lease_path(cursor, STAGED_PACKAGE)
	if not hosts or not path or not lease or not lan then return fail("unavailable") end
	local lan_pools, tag = 0, nil
	cursor:foreach(STAGED_PACKAGE, "dhcp", function(section)
		if section.interface == "lan" and (not section.ignore or disabled(section.ignore)) then
			lan_pools = lan_pools + 1
			tag = section.networkid or "lan"
		end
	end)
	if lan_pools ~= 1 or type(tag) ~= "string" or not runtime:find("dhcp-leasefile=" .. lease .. "\n", 1, true) then
		return fail("unavailable")
	end
	local active_lan = false
	for line in rows(runtime) do
		if line:match("^dhcp%-range=") and line:find("set:" .. tag .. ",", 1, true)
			and line:match("%d+%.%d+%.%d+%.%d+,") then active_lan = true end
	end
	if not active_lan then return fail("unavailable") end
	local entries = by_mac[mac] or {}
	local entry = entries[1]
	if #entries > 1 or (entry and not (removing and entry.removable or not removing and entry.editable)) then
		return fail("complex")
	end
	local old = entry and entry.section.ip
	if old == requested then return { ok = true } end
	if (old or "") ~= expected then return fail("changed") end
	if not entry and removing then return { ok = true } end
	local ip = ipv4(requested)
	if ip then
		local problem = lan_check(sys, ctx.decode, lan, ip)
		if problem then return fail(problem) end
		for _, host in ipairs(hosts) do
			if host ~= entry and host.ip == ip then return fail("duplicate") end
		end
	end
	if occupied(cursor, sys, normalize, lan, ip, mac, STAGED_PACKAGE) then return fail("occupied") end
	if not runtime_hosts(runtime, normalize, mac, old, ip, ctx.fs) then return fail("runtime_conflict") end
	local changed
	if removing then
		changed = cursor:delete(STAGED_PACKAGE, entry.section[".name"])
	elseif entry then
		changed = cursor:set(STAGED_PACKAGE, entry.section[".name"], "ip", requested)
	else
		local section = cursor:add(STAGED_PACKAGE, "host")
		changed = section and cursor:set(STAGED_PACKAGE, section, "mac", mac)
			and cursor:set(STAGED_PACKAGE, section, "ip", requested)
	end
	if not changed or not cursor:commit(STAGED_PACKAGE) then return fail("save") end
	local staged = work .. "/" .. STAGED_PACKAGE
	local original = work .. "/original"
	-- Stage separately from other UCI clients and replace the file atomically on its own filesystem.
	local replacement = work .. "/replacement"
	local function replace(source, expected_file)
		local contents = read(source)
		if not contents or #contents == 0 then return false end
		if not command(sys, "cp -p " .. source .. " " .. replacement)
			or read(replacement) ~= contents then return false end
		if not clean_uci(sys) or not command(sys, "cmp -s " .. expected_file .. " " .. CONFIG) then return nil end
		if not command(sys, "mv -f " .. replacement .. " " .. CONFIG) then return false end
		if read(CONFIG) ~= contents then return false, true end
		return true
	end
	local installed, verify_failed = replace(staged, original)
	if verify_failed then return fail("rollback_failed") end
	if installed == nil then return fail("pending") end
	if not installed then return fail("save") end
	local function verify(text)
		return read(CONFIG) == read(staged) and runtime_hosts(text, normalize, mac, requested, ip, ctx.fs)
	end
	local ok, applied = pcall(apply, sys, verify, previous_pid)
	if ok and applied then return { ok = true, warning = not removing } end
	-- Preserve a concurrent external commit and leave the backup available for manual recovery.
	if not replace(original, staged) then return fail("rollback_failed") end
	local _, failed_runtime, failed_pid = running(sys)
	local restored, healthy = pcall(apply, sys, function(text)
		return read(CONFIG) == read(original) and runtime_hosts(text, normalize, mac, old, ip, ctx.fs)
	end, failed_runtime ~= runtime and failed_pid or nil)
	if not restored or not healthy then return fail("rollback_failed") end
	return fail("rolled_back")
end

function M.update(ctx, mac_value, requested, expected, removing)
	local mac = ctx.normalize(mac_value)
	if not mac or (not removing and not ipv4(requested)) or (expected ~= "" and not ipv4(expected)) then
		return fail("invalid")
	end
	if removing then requested = nil end
	local lock = ctx.nixio.open("/tmp/xmir-dhcp-reservation.lock", "a", "0600")
	if not lock then return fail("unavailable") end
	if not lock:lock("tlock", 0) then lock:close(); return fail("busy") end
	local work = (ctx.sys.exec("umask 077 && mktemp -d /etc/.xmir-dhcp.XXXXXX 2>/dev/null") or ""):match("^(/etc/%.xmir%-dhcp%.%w+)%s*$")
	if not work then lock:close(); return fail("backup") end
	-- Keep a failed rollback backup, and require operator inspection before making another change.
	local pending = (ctx.sys.exec("for d in /etc/.xmir-dhcp.*; do [ -d \"$d\" ] && printf '%s\\n' \"$d\"; done") or "")
	local ok, result
	if pending == work .. "\n" then
		ok, result = pcall(transaction, ctx, work, mac, requested, expected, removing)
	else
		ok, result = true, fail("recovery_pending")
	end
	if ok and result.code ~= "rollback_failed" then command(ctx.sys, "rm -rf " .. work) end
	lock:close()
	return ok and result or fail("rollback_failed")
end

return M
