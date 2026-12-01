module("luci.controller.web.custom", package.seeall)

local CTL_SH = "/etc/crontabs/patches/custom_ui/custom_ctl.sh"
local TRAFFIC_SH = "/etc/crontabs/patches/custom_ui/traffic_stat.sh"

function index()
	local page = entry({"web", "custom"}, template("web/custom"), "Custom Panel", 90)
	page.leaf = false

	local api = entry({"web", "custom", "api"}, call("action_api"), "", 91)
	api.leaf = true

	local bkp = entry({"web", "custom", "backup"}, call("action_backup"), "", 92)
	bkp.leaf = true
end

function action_backup()
	local http = require("luci.http")
	local sys = require("luci.sys")
	local tmp = (sys.exec("umask 077 && mktemp /tmp/cr8806-bkp-XXXXXX") or ""):gsub("%s+$", "")
	if tmp == "" then
		http.status(500, "Backup failed")
		http.prepare_content("text/plain")
		http.write("Failed to create temporary backup file")
		return
	end
	local rc = os.execute("umask 077 && tar -czf '" .. tmp .. "' --exclude='*gsheet.conf' /etc/config /data/xmir_custom 2>/dev/null")
	if rc ~= 0 and rc ~= true then
		os.remove(tmp)
		http.status(500, "Backup failed")
		http.prepare_content("text/plain")
		http.write("Failed to create config backup archive (tar error)")
		return
	end
	local f = io.open(tmp, "rb")
	if not f then
		os.remove(tmp)
		http.status(500, "Backup failed")
		http.prepare_content("text/plain")
		http.write("Failed to open config backup archive")
		return
	end
	http.header("Cache-Control", "no-store, no-cache, must-revalidate")
	http.header("Pragma", "no-cache")
	http.header("Content-Disposition", 'attachment; filename="cr8806-config-backup.tar.gz"')
	http.prepare_content("application/gzip")
	while true do
		local chunk = f:read(4096)
		if not chunk then break end
		http.write(chunk)
	end
	f:close()
	os.remove(tmp)
end

local function write_raw_json(str)
	luci.http.prepare_content("application/json")
	if str and #str > 0 then
		luci.http.write(str)
	else
		luci.http.write('{"ok":false,"err":"empty response"}')
	end
end

local function shell_quote(s)
	return "'" .. tostring(s or ""):gsub("'", "'\\''") .. "'"
end

local DEVICE_DIR = "/data/xmir_custom"
local ALIASES_FILE = DEVICE_DIR .. "/aliases.conf"
local TRUSTED_FILE = DEVICE_DIR .. "/trusted_macs.conf"
local DEVICE_LOCK = "/tmp/xmir-device-settings.flock"
local OUI_ARCHIVE = "/usr/share/xiaoqiang/oui.tar.gz"
local OUI_CACHE = "/tmp/xmir-device-oui"

local function normalize_mac(value)
	if type(value) ~= "string" then return nil end
	local mac = value:upper():gsub("%-", ":")
	if not mac:match("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") then return nil end
	if mac == "00:00:00:00:00:00" or tonumber(mac:sub(1, 2), 16) % 2 ~= 0 then return nil end
	return mac
end

local function read_lines(path, callback)
	local file = io.open(path, "r")
	if not file then return false end
	for line in file:lines() do callback(line) end
	file:close()
	return true
end

local function read_device_settings(path, aliases, fs)
	local records = {}
	local readable = read_lines(path, function(line)
		local mac, name
		if aliases then
			mac, name = line:match("^([^\t]+)\t(.+)$")
		else
			mac = line
		end
		mac = normalize_mac(mac)
		if mac and (not aliases or name) then records[mac] = name or true end
	end)
	if not readable and fs.stat(path) then return nil end
	return records
end

local PAUSE_SH = "/etc/crontabs/patches/custom_ui/pause_firewall.sh"
local PAUSED_FILE = DEVICE_DIR .. "/paused_macs.conf"

local function lan_device_name(sys)
	local status = sys.exec("ubus call network.interface.lan status 2>/dev/null") or ""
	local lan = status:match('"l3_device"%s*:%s*"([^"]+)"') or status:match('"device"%s*:%s*"([^"]+)"')
	if lan and lan:match("^[%w_.:][%w_.:%-]*$") then return lan end
end

local function management_mac(http, sys)
	local peer = http.getenv("REMOTE_ADDR") or ""
	peer = peer:match("^::[fF][fF][fF][fF]:([%d.]+)$") or peer
	local address, zone = peer:match("^([%x:%.]+)%%([%w_.%-]+)$")
	peer = (address or peer):lower()
	if not peer:match("^[%x:%.]+$") or #peer > 45 then return nil end
	local family = peer:find(":", 1, true) and "-6" or "-4"
	if family == "-4" and not peer:match("^%d+%.%d+%.%d+%.%d+$") then return nil end
	local lan = lan_device_name(sys)
	if not lan or (zone and (family ~= "-6" or zone ~= lan)) then return nil end
	if family == "-6" and peer:match("^fe[89ab]%x:") and not zone then return nil end
	local scope = zone and (" oif " .. shell_quote(lan)) or ""
	local route = sys.exec("ip " .. family .. " route get " .. shell_quote(peer) .. scope .. " 2>/dev/null") or ""
	local first = route:match("^[^\r\n]+") or ""
	if first:match("%s+via%s+") or first:match("%s+dev%s+(%S+)") ~= lan then return nil end
	local neighbours = sys.exec("ip " .. family .. " neigh show to " .. shell_quote(peer) .. " dev " .. shell_quote(lan) .. " 2>/dev/null") or ""
	local found
	for line in neighbours:gmatch("[^\r\n]+") do
		local raw_mac, suffix = line:match("^%S+%s+.*lladdr%s+(%S+)%s+(.*)")
		local valid = false
		local states = { REACHABLE = true, STALE = true, DELAY = true, PROBE = true, PERMANENT = true }
		for word in (suffix or ""):gmatch("%S+") do
			if states[word] then valid = true; break end
		end
		if raw_mac and valid then
			local mac = normalize_mac(raw_mac)
			if mac and found and mac ~= found then return nil end
			found = mac or found
		end
	end
	return found
end

local function monotonic_seconds()
	local file = io.open("/proc/uptime", "r")
	if not file then return nil end
	local line = file:read("*l") or ""
	file:close()
	return tonumber(line:match("^%S+"))
end

local function lan_devices(sys, fs)
	local devices = {}
	local function lookup(mac)
		mac = normalize_mac(mac)
		if not mac then return nil end
		if not devices[mac] then devices[mac] = { mac = mac } end
		return devices[mac]
	end

	read_lines("/tmp/dhcp.leases", function(line)
		local expires, mac, ip, host = line:match("^(%d+)%s+(%S+)%s+(%S+)%s+(%S+)")
		if not expires then return end
		local device = lookup(mac)
		if device then
			device.ip = ip
			if host ~= "*" then device.hostname = host end
		end
	end)

	local lan = lan_device_name(sys)
	if not lan then return devices end

	read_lines("/proc/net/arp", function(line)
		local ip, flags, mac, interface = line:match("^(%S+)%s+%S+%s+0x(%x+)%s+(%S+)%s+%S+%s+(%S+)")
		if interface ~= lan or not flags or math.floor(tonumber(flags, 16) / 2) % 2 == 0 then return end
		local device = lookup(mac)
		if device then device.ip = ip end
	end)

	local neighbours = sys.exec("ip -4 neigh show 2>/dev/null") or ""
	for line in neighbours:gmatch("[^\r\n]+") do
		local ip, interface, mac, state = line:match("^(%S+)%s+dev%s+(%S+)%s+lladdr%s+(%S+)%s+(.*)")
		if interface == lan and (state:match("%f[%w]REACHABLE%f[%W]")
			or state:match("%f[%w]DELAY%f[%W]") or state:match("%f[%w]PROBE%f[%W]")) then
			local device = lookup(mac)
			if device then
				device.ip = ip
				device.active = true
			end
		end
	end

	-- Spend at most four seconds discovering and querying bridged radios.
	local started = monotonic_seconds()
	local iter = started and fs and fs.dir and fs.dir("/sys/class/net/" .. lan .. "/brif")
	if iter then
		local function wifi_command(command)
			local now = monotonic_seconds()
			local seconds = now and math.min(2, math.floor(started + 4 - now)) or 0
			if seconds < 1 then return nil end
			return sys.exec("timeout -t " .. seconds .. " " .. command .. " 2>/dev/null") or ""
		end
		local radios = {}
		for line in (wifi_command("iwinfo") or ""):gmatch("[^\r\n]+") do
			local iface = line:match("^([%w_.%-]+)%s+ESSID:")
			if iface then radios[iface] = true end
		end
		for port in iter do
			if port:match("^[A-Za-z0-9_][A-Za-z0-9._%-]*$") then
				local netpath = "/sys/class/net/" .. port
				if radios[port] or fs.stat(netpath .. "/wireless") or fs.stat(netpath .. "/phy80211") then
					local assoc = wifi_command("iwinfo " .. shell_quote(port) .. " assoclist")
					if not assoc then break end
					for line in assoc:gmatch("[^\r\n]+") do
						local mac = line:match("^(%x%x:%x%x:%x%x:%x%x:%x%x:%x%x)%s")
						if mac then
							local device = lookup(mac)
							if device then device.active = true end
						end
					end
				end
			end
		end
	end
	return devices
end

local function oui_names(sys, fs, prefixes)
	if not next(prefixes) then return end
	if not fs.stat(OUI_CACHE) and fs.stat(OUI_ARCHIVE) then
		sys.exec("umask 077; f=$(mktemp /tmp/xmir-device-oui.XXXXXX) || exit 1; "
			.. "if tar -xOzf " .. OUI_ARCHIVE .. " oui > \"$f\" 2>/dev/null; then mv -f \"$f\" "
			.. OUI_CACHE .. "; fi; rm -f \"$f\"")
	end
	read_lines(OUI_CACHE, function(line)
		local prefix, vendor = line:match("^(%S+)%s+(.+)%s+ICON:%S+%s*$")
		if prefix and prefixes[prefix] == false then prefixes[prefix] = vendor end
	end)
end

local function inventory(http, sys, fs)
	local aliases = read_device_settings(ALIASES_FILE, true, fs)
	local trusted = read_device_settings(TRUSTED_FILE, false, fs)
	if not aliases or not trusted then return { ok = false, err = "Cannot read saved device settings" } end
	local paused = read_device_settings(PAUSED_FILE, false, fs)
	if not paused then return { ok = false, err = "Cannot read saved pause settings" } end
	local admin = management_mac(http, sys)
	local pause_status = admin and (sys.exec(PAUSE_SH .. " status") or ""):match("^([%w_]+)%s*$") or "session_unavailable"
	local pause_available = pause_status == "ready"
	local pause_pending = fs.stat("/tmp/xmir-device-pause.pending") or fs.stat("/tmp/xmir-device-pause.applying")
	local pause_verified = not pause_pending and fs.stat("/tmp/xmir-device-pause.verified") ~= nil
	local current, results, prefixes = lan_devices(sys, fs), {}, {}
	for mac in pairs(paused) do
		if not current[mac] then current[mac] = { mac = mac, saved_only = true } end
	end
	for mac, device in pairs(current) do
		device.paused = paused[mac] == true
		device.pause_pending = device.paused and pause_pending ~= nil
		device.pause_verified = device.paused and pause_verified
		device.can_pause = pause_available and admin ~= mac
		device.alias = aliases[mac]
		device.trusted = trusted[mac] == true
		device.active = device.active == true
		device.private_mac = math.floor(tonumber(mac:sub(1, 2), 16) / 2) % 2 == 1
		if not device.private_mac then prefixes[mac:sub(1, 8):gsub(":", "-")] = false end
		results[#results + 1] = device
	end
	oui_names(sys, fs, prefixes)
	for _, device in ipairs(results) do
		device.vendor = prefixes[device.mac:sub(1, 8):gsub(":", "-")] or nil
	end
	table.sort(results, function(a, b) return a.mac < b.mac end)
	return { ok = true, devices = results, pause_available = pause_available, pause_status = pause_status }
end

local function save_device_settings(path, records, aliases, fs)
	if not fs.stat(DEVICE_DIR) and not fs.mkdir(DEVICE_DIR, "0700") then return false end
	local keys = {}
	for mac in pairs(records) do keys[#keys + 1] = mac end
	table.sort(keys)
	local lines = {}
	for _, mac in ipairs(keys) do
		lines[#lines + 1] = aliases and (mac .. "\t" .. records[mac] .. "\n") or (mac .. "\n")
	end

	local tmp = path .. ".tmp"
	local file = io.open(tmp, "w")
	if not file then return false end
	local written = fs.chmod(tmp, "0600") and file:write(table.concat(lines))
	local closed = file:close()
	if written and closed and os.rename(tmp, path) then return true end
	os.remove(tmp)
	return false
end

local function update_device_settings(http, sys, fs, action)
	local renaming = action == "device_rename"
	local active_only = action == "device_trust_current"
	local name = ""
	if renaming then name = http.formvalue("name") end
	if type(name) ~= "string" or #name > 64 or name:find("[%z\1-\31\127]") then
		return { ok = false, err = "Use a name of up to 64 bytes without control characters" }
	end
	name = name:match("^%s*(.-)%s*$")
	local requested = active_only and http.formvalue("macs") or http.formvalue("mac")
	if type(requested) ~= "string" or requested == "" or #requested > 9216 then
		return { ok = false, err = "Select a valid device" }
	end
	local selected = {}
	for value in (requested .. ","):gmatch("([^,]*),") do
		local mac = normalize_mac(value)
		if not mac then return { ok = false, err = "Invalid MAC address" } end
		selected[mac] = true
	end
	if not active_only and not normalize_mac(requested) then
		return { ok = false, err = "Select one device" }
	end

	local current = lan_devices(sys, fs)
	for mac in pairs(selected) do
		if not current[mac] or (active_only and not current[mac].active) then
			return { ok = false, err = "Device list changed. Refresh and select the devices again." }
		end
	end

	local lock = require("nixio").open(DEVICE_LOCK, "a", "0600")
	if not lock then return { ok = false, err = "Cannot open device settings lock" } end
	if not lock:lock("tlock", 0) then
		lock:close()
		return { ok = false, err = "Device settings are busy. Try again." }
	end
	local ok, result = pcall(function()
		local path = renaming and ALIASES_FILE or TRUSTED_FILE
		local records = read_device_settings(path, renaming, fs)
		if not records then return { ok = false, err = "Cannot read saved device settings" } end
		local changed = false
		local value = true
		if renaming then
			value = nil
			if name ~= "" then value = name end
		end
		for mac in pairs(selected) do
			if records[mac] ~= value then
				records[mac] = value
				changed = true
			end
		end
		if changed and not save_device_settings(path, records, renaming, fs) then
			return { ok = false, err = "Cannot save device settings" }
		end
		return { ok = true }
	end)
	lock:close()
	if not ok then return { ok = false, err = "Cannot update device settings" } end
	return result
end

local WIFI_SCAN_LOCK = "/tmp/xmir-wifi-scan.lock"

local function wifi_radios(sys)
	local radios, iface = {}, nil
	for line in (sys.exec("iwinfo 2>/dev/null") or ""):gmatch("[^\r\n]+") do
		iface = line:match("^([%w_.%-]+)%s+ESSID:") or iface
		local mode = line:match("Mode:%s*(%S+)")
		if mode then
			if mode == "Master" and iface and iface:sub(1, 1) ~= "-" then radios[#radios + 1] = iface end
			iface = nil
		end
	end
	return radios
end

local function channel_width(text)
	local width = tonumber(text:match("HT(%d+)") or text:match("HE(%d+)") or text:match("[Cc]hannel [Ww]idth:%s*(%d+)"))
	if width == 20 or width == 40 or width == 80 or width == 160 then return width end
end

local function recommend_wifi(info, frequencies, scan)
	local current = tonumber(info:match("Channel:%s*(%d+)"))
	local band = tonumber(info:match("%((%d+%.%d+)%s+GHz%)"))
	if not current or not band or band < 2 or band >= 6 or (band >= 3 and band < 5) then
		return { ok = false, err = "Cannot identify the current Wi-Fi band and channel" }
	end
	local width = channel_width(info)
	local allowed = {}
	for line in frequencies:gmatch("[^\r\n]+") do
		local ghz, ch = line:match("(%d+%.%d+)%s+GHz%s+%(Channel%s+(%d+)%)")
		if ghz and math.floor(tonumber(ghz)) == math.floor(band) and not line:lower():find("restricted", 1, true) then
			allowed[tonumber(ch)] = true
		end
	end

	local networks, observation = {}, nil
	for line in scan:gmatch("[^\r\n]+") do
		if line:match("^%s*Cell%s+%d+") then
			observation = {}
			networks[#networks + 1] = observation
		end
		if observation then
			observation.channel = observation.channel or tonumber(line:match("Channel:%s*(%d+)"))
			observation.signal = observation.signal or tonumber(line:match("Signal:%s*(-%d+)%s*dBm"))
			observation.width = channel_width(line) or observation.width
		end
	end

	local function block(ch, mhz)
		if mhz == 20 then return { ch } end
		if band < 3 then return nil end -- no verified HT40 orientation
		local anchor = ch >= 149 and 149 or (ch >= 100 and 100 or 36)
		local count = mhz / 20
		local start = anchor + math.floor((ch - anchor) / (4 * count)) * count * 4
		local channels = {}
		for i = 0, count - 1 do channels[#channels + 1] = start + i * 4 end
		return channels
	end

	local estimate = not width or (band < 3 and width > 20)
	local used_width = estimate and 20 or width
	local scores, observations, incomplete = {}, 0, false
	for _, net in ipairs(networks) do
		if net.channel and net.signal and (net.channel <= 14) == (band < 3) then
			observations = observations + 1
			if not net.width then incomplete = true end
		end
	end
	if #networks > 0 and observations == 0 then
		return { ok = false, err = "Cannot interpret the channels and signal levels in the scan" }
	end
	local overlap = { [0] = 1, 0.8, 0.5, 0.25, 0.1 }
	for ch in pairs(allowed) do
		local channels = block(ch, used_width)
		local valid, dfs = true, false
		for _, c in ipairs(channels) do
			if not allowed[c] then valid = false end
			if c >= 52 and c <= 144 then dfs = true end
		end
		if valid then
			local score = 0
			for _, net in ipairs(networks) do
				if net.channel and net.signal and (net.channel <= 14) == (band < 3) then
					local weight = 0
					if band < 3 then
						local distance = math.abs(ch - net.channel)
						if net.width == 40 then distance = math.max(0, distance - 2) end
						weight = overlap[distance] or 0
					else
						local observed = block(net.channel, net.width or 20)
						for _, c in ipairs(channels) do
							for _, oc in ipairs(observed) do if c == oc then weight = weight + 1 end end
						end
					end
					score = score + weight * 10 ^ ((net.signal + 100) / 10)
				end
			end
			scores[#scores + 1] = { channel = ch, score = score, dfs = dfs }
		end
	end
	table.sort(scores, function(a, b)
		if a.dfs ~= b.dfs then return not a.dfs end
		if a.score ~= b.score then return a.score < b.score end
		if band < 3 then
			local preferred = { [1] = true, [6] = true, [11] = true }
			if preferred[a.channel] ~= preferred[b.channel] then return preferred[a.channel] == true end
		end
		return a.channel < b.channel
	end)
	if #scores == 0 then
		return { ok = false, err = "No legal channel group could be verified for this radio" }
	end
	return { ok = true, current = current, width = used_width, estimate = estimate or incomplete,
		observations = observations, recommendation = scores[1] }
end

local function acquire_wifi_scan_lock(fs)
	if fs.mkdir(WIFI_SCAN_LOCK, "0700") then return true end
	local stale = fs.stat(WIFI_SCAN_LOCK)
	if not stale or not stale.mtime or os.time() - stale.mtime < 60 then return false end
	-- The advisory lock is released when the request process exits.
	local nixio = require("nixio")
	local recovery = nixio.open(WIFI_SCAN_LOCK .. ".recovery", "a", "0600")
	if not recovery then return false end
	if not recovery:lock("tlock", 0) then
		recovery:close()
		return false
	end
	local current = fs.stat(WIFI_SCAN_LOCK)
	local acquired
	if not current then
		acquired = fs.mkdir(WIFI_SCAN_LOCK, "0700")
	elseif current.mtime and os.time() - current.mtime >= 60 then
		acquired = fs.rmdir(WIFI_SCAN_LOCK) and fs.mkdir(WIFI_SCAN_LOCK, "0700")
	end
	recovery:close()
	return acquired
end

local function scan_wifi(sys, fs, iface)
	local selected = false
	for _, radio in ipairs(wifi_radios(sys)) do
		if radio == iface then selected = true; break end
	end
	if not selected then return { ok = false, err = "Select an available Wi-Fi interface" } end
	if not acquire_wifi_scan_lock(fs) then return { ok = false, err = "Another Wi-Fi scan is running" } end
	local ok, result = pcall(function()
		local command = "iwinfo " .. shell_quote(iface)
		local info = sys.exec("timeout -t 3 " .. command .. " info 2>/dev/null") or ""
		local frequencies = sys.exec("timeout -t 3 " .. command .. " freqlist 2>/dev/null") or ""
		local scan = sys.exec("timeout -t 18 " .. command .. " scan 2>/dev/null && printf '\\nXMIR_SCAN_OK\\n'") or ""
		if not scan:match("XMIR_SCAN_OK%s*$") then return { ok = false, err = "Wi-Fi scan failed" } end
		return recommend_wifi(info, frequencies, scan)
	end)
	fs.rmdir(WIFI_SCAN_LOCK)
	if not ok then return { ok = false, err = "Cannot read Wi-Fi scan results" } end
	return result
end

local function send_wol(mac)
	if not mac or not mac:match("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") then
		return false, "Invalid MAC address format (use AA:BB:CC:DD:EE:FF)"
	end
	local ok, nixio = pcall(require, "nixio")
	if not ok or not nixio then
		return false, "nixio library unavailable"
	end
	local bytes = {}
	for hex in mac:gmatch("%x%x") do
		bytes[#bytes + 1] = string.char(tonumber(hex, 16))
	end
	local mac_bin = table.concat(bytes)
	local packet = string.rep("\255", 6) .. string.rep(mac_bin, 16)

	local sock = nixio.socket("inet", "dgram")
	if not sock then
		return false, "Failed to create UDP socket"
	end
	sock:setopt("socket", "broadcast", 1)
	local sent = sock:sendto(packet, "255.255.255.255", 9)
	-- Also try LAN subnet broadcast if available
	local uci = require("luci.model.uci").cursor()
	local lan_ip = uci:get("network", "lan", "ipaddr") or "192.168.31.1"
	local bcast = lan_ip:gsub("%.%d+$", ".255")
	if bcast ~= lan_ip then
		sock:sendto(packet, bcast, 9)
	end
	sock:close()
	if not sent then
		return false, "Failed to broadcast WOL packet"
	end
	return true, "Wake-on-LAN packet sent to " .. mac
end

local function effective_network(sys, overview)
	local fs = require("nixio.fs")
	local uci = require("luci.model.uci").cursor()
	local sections = {}
	local function section(title)
		local rows = {}
		sections[#sections + 1] = { title = title, rows = rows }
		return function(label, value)
			rows[#rows + 1] = { label = label, value = value or "" }
		end
	end
	local function list(value)
		if type(value) == "table" then return value end
		if not value then return {} end
		return { value }
	end
	local function read(path)
		local file = io.open(path, "r")
		if not file then return "" end
		local value = file:read("*a")
		file:close()
		return value
	end
	local function exec(command)
		return sys.exec(command .. " 2>/dev/null") or ""
	end
	local function first(value)
		return value:match("^([^\r\n]+)")
	end
	local function json(command)
		local ok, result = pcall(require("luci.json").decode, exec(command))
		return ok and type(result) == "table" and result or {}
	end
	local function mark(values, value)
		for _, item in ipairs(values) do
			if item == value then return end
		end
		values[#values + 1] = value
	end

	local dns = section("DNS")
	local resolv, no_resolv, inspected = "/etc/resolv.conf", false, false
	local servers, explicit, advertised = {}, {}, {}
	local function dns_options(path)
		return read_lines(path, function(line)
			local server = line:match("^%s*server=([^%s/#][^%s]*)")
			if server then mark(explicit, server) end
			resolv = line:match("^%s*resolv%-file=(%S+)") or resolv
			if line:match("^%s*no%-resolv%s*$") then no_resolv = true end
		end)
	end
	local pid = exec("pidof dnsmasq"):match("^%s*(%d+)")
	local cmdline = pid and read("/proc/" .. pid .. "/cmdline") or ""
	local config = cmdline:match("%z%-C%z([^%z]+)") or cmdline:match("%z%-%-conf%-file=([^%z]+)")
	if config then
		inspected = dns_options(config)
		local dir = read(config):match("conf%-dir=([^,%s]+)")
		if dir == "/tmp/dnsmasq.d" and fs.glob then
			for path in fs.glob(dir .. "/*.conf") do dns_options(path) end
		end
	end
	for _, server in ipairs(explicit) do mark(servers, server) end
	if inspected and not no_resolv then
		read_lines(resolv, function(line)
			local ip = line:match("^%s*nameserver%s+(%S+)")
			if ip then mark(servers, ip) end
		end)
	end
	if overview then
		local default_route = first(exec("ip -4 route show default")) or first(exec("ip -6 route show default"))
		local traffic = json(TRAFFIC_SH .. " json")
		return {
			ok = true,
			wan_interface = default_route and default_route:match("%f[%w]dev%s+(%S+)") or nil,
			dns = table.concat(servers, ", "),
			month = traffic.month
		}
	end

	local function dns_options_lan(options)
		for _, option in ipairs(list(options)) do
			local value = option:match("^6,(.+)") or option:match("^option:dns%-server,(.+)")
			if value then mark(advertised, value:gsub(",", ", ")) end
		end
	end
	local lan = uci:get_all("dhcp", "lan") or {}
	dns_options_lan(lan.dhcp_option)
	dns("Configured WAN DNS source", uci:get("network", "wan", "peerdns") == "0" and "Manual" or "Automatic")
	dns("dnsmasq upstream candidates", table.concat(servers, ", "))
	dns("Resolver source", inspected and (no_resolv and "Explicit servers only" or resolv) or nil)
	dns("LAN DHCPv4 DNS (configured)", #advertised > 0 and table.concat(advertised, ", ") or "Default (router)")
	dns("LAN IPv6 DNS (configured)", table.concat(list(lan.dns), ", "))

	local wan = section("WAN and IPv6")
	local state = json("ubus call network.interface.wan status")
	local state6 = json("ubus call network.interface.wan6 status")
	local route = first(exec("ip -4 route show default")) or ""
	local iface = route:match("%f[%w]dev%s+(%S+)") or state.l3_device
	wan("Connection type", state.proto or uci:get("network", "wan", "proto"))
	wan("Default interface", iface)
	wan("IPv4 gateway", route:match("%f[%w]via%s+(%S+)"))
	local address = (state["ipv4-address"] or {})[1] or {}
	wan("WAN IPv4", address.address or route:match("%f[%w]src%s+(%S+)"))
	local linkdev = state.device or iface
	if type(iface) == "string" and iface:match("^[%w_.-]+$") then
		wan("MTU", first(read("/sys/class/net/" .. iface .. "/mtu")))
	else
		wan("MTU")
	end
	local link = type(linkdev) == "string" and linkdev:match("^[%w_.-]+$") and exec("ethtool " .. shell_quote(linkdev)) or ""
	wan("Physical link speed / duplex", link:match("Link detected:%s*no") and "Link down" or
		(link:match("Speed:%s*(%S+)") and (link:match("Speed:%s*(%S+)") .. " / " .. (link:match("Duplex:%s*(%S+)") or "?"))))
	wan("IPv6 default route", first(exec("ip -6 route show default")) or "None")
	local prefixes = {}
	for _, item in ipairs(state6["ipv6-prefix"] or state["ipv6-prefix"] or {}) do
		if item.address and item.mask then prefixes[#prefixes + 1] = item.address .. "/" .. item.mask end
	end
	wan("Delegated IPv6 prefix", table.concat(prefixes, ", "))

	local dhcp = section("DHCP and Mesh")
	local start, limit = tonumber(lan.start), tonumber(lan.limit)
	local network = require("luci.ip")
	local lan_state = json("ubus call network.interface.lan status")
	local lan_address = (lan_state["ipv4-address"] or {})[1] or {}
	local ip = lan_address.address and lan_address.mask and network.IPv4(lan_address.address .. "/" .. lan_address.mask)
	if ip and start and limit and limit > 0 then
		local base = ip:network()
		dhcp("Dynamic IPv4 pool", base:add(start):string() .. " – " .. base:add(start + limit - 1):string())
	else
		dhcp("DHCP pool offsets (start / count)", start and limit and (start .. " / " .. limit) or nil)
	end
	dhcp("Lease duration", lan.leasetime)
	local leases, reserved = {}, {}
	read_lines("/tmp/dhcp.leases", function(line)
		local expires, raw_mac, ip4, host = line:match("^(%d+)%s+(%S+)%s+(%S+)%s+(%S+)")
		local mac = normalize_mac(raw_mac)
		if mac and (tonumber(expires) == 0 or tonumber(expires) > os.time()) then
			leases[mac] = { ip = ip4, host = host }
		end
	end)
	uci:foreach("dhcp", "host", function(entry)
		for _, mac_group in ipairs(list(entry.mac)) do
			for raw_mac in mac_group:gmatch("[^,%s]+") do
				local mac = normalize_mac(raw_mac)
				if mac and entry.ip then
					reserved[mac] = true
					local lease = leases[mac]
					local value = entry.ip .. " reserved · " .. (lease and (lease.ip .. " leased") or "no current lease")
					if lease and lease.ip ~= entry.ip then value = value .. " (mismatch)" end
					dhcp((entry.name or "Reservation") .. " (" .. mac .. ")", value)
				end
			end
		end
	end)
	for mac, lease in pairs(leases) do
		if not reserved[mac] and lease.host:lower():match("^miwifi") then
			dhcp(lease.host .. " (" .. mac .. ")", lease.ip .. " leased · no reservation")
		end
	end
	dhcp("Mesh uplink type")

	local wifi = section("Active Wi-Fi")
	uci:foreach("wireless", "wifi-iface", function(entry)
		local name = entry.ifname
		if entry.mode ~= "ap" or entry.network ~= "lan" or entry.disabled == "1"
			or not name or not name:match("^[%w.-]+$") or entry[".name"]:match("^backhaul") then return end
		local info = exec("iwinfo " .. shell_quote(name) .. " info")
		local radio = exec("iw dev " .. shell_quote(name) .. " info")
		local channel = radio:match("channel%s+([^\r\n]+)") or info:match("Channel:%s*([^\r\n]+)")
		if not channel then return end
		wifi(name .. " channel / width", channel:match("^(.-), center") or channel)
		wifi(name .. " security", info:match("Encryption:%s*([^\r\n]+)"))
		local assoc = exec("iwinfo " .. shell_quote(name) .. " assoclist")
		local count = 0
		for line in assoc:gmatch("[^\r\n]+") do
			if line:match("^%s*[%x][%x]:[%x][%x]:[%x][%x]:[%x][%x]:[%x][%x]:[%x][%x]%s") then count = count + 1 end
		end
		wifi(name .. " associated clients", assoc ~= "" and tostring(count > 0 and count or tonumber(assoc:match("[Nn]umber of [Ss]tations:%s*(%d+)") or "") or 0) or nil)
	end)

	local admin = section("Admin access and WAN firewall")
	local listeners = { ["22"] = {}, ["80"] = {}, ["443"] = {} }
	local dropbear_ports = { "22" }
	uci:foreach("dropbear", "dropbear", function(entry)
		if entry.Port and entry.Port:match("^%d+$") then
			mark(dropbear_ports, entry.Port)
			listeners[entry.Port] = listeners[entry.Port] or {}
		end
	end)
	for line in exec("netstat -lnt"):gmatch("[^\r\n]+") do
		local bind = line:match("^tcp%d*%s+%d+%s+%d+%s+(%S+)")
		local port = bind and bind:match(":(%d+)$")
		if port and listeners[port] and line:match("%sLISTEN%f[%W]") then mark(listeners[port], bind) end
	end
	local ssh = {}
	for _, port in ipairs(dropbear_ports) do
		for _, bind in ipairs(listeners[port]) do mark(ssh, bind) end
	end
	admin("SSH listener", table.concat(ssh, ", "))
	admin("HTTP listener", table.concat(listeners["80"], ", "))
	admin("HTTPS listener", table.concat(listeners["443"], ", "))
	uci:foreach("firewall", "zone", function(entry)
		if entry.name == "wan" then admin("WAN input policy (configured)", entry.input) end
	end)
	uci:foreach("firewall", "redirect", function(entry)
		if entry.src == "wan" and entry.enabled ~= "0" then
			admin(entry.name or "WAN forwarding rule", (entry.src_dport or "Any") .. " → "
				.. (entry.dest_ip or "local") .. (entry.dest_port and (":" .. entry.dest_port) or ""))
		end
	end)
	return { ok = true, sections = sections }
end

function action_api()
	local http = require("luci.http")
	local sys = require("luci.sys")
	local act = http.formvalue("action") or "status"

	if act == "panel_overview" then
		http.write_json(effective_network(sys, true))
		return
	end

	if act == "status" or act == "panel_system" or act == "panel_settings" then
		write_raw_json(sys.exec(CTL_SH .. " " .. act))
		return
	end

	if act == "toggle_service" then
		local name = http.formvalue("name") or ""
		local mode = http.formvalue("mode") or ""
		if name == "ssh" or name == "telnet" then
			write_raw_json('{"ok":false,"err":"SSH and Telnet are read-only"}')
			return
		end
		if not name:match("^[a-z_]+$") or (mode ~= "on" and mode ~= "off") then
			write_raw_json('{"ok":false,"err":"invalid parameters"}')
			return
		end
		write_raw_json(sys.exec(CTL_SH .. " toggle_service " .. name .. " " .. mode))
		return
	end

	if act == "apply_recommended" or act == "restore_services" then
		write_raw_json(sys.exec(CTL_SH .. " " .. act))
		return
	end

	if act == "set_dns" then
		local preset = http.formvalue("preset") or ""
		if not preset:match("^[a-z0-9]+$") then
			write_raw_json('{"ok":false,"err":"invalid dns preset"}')
			return
		end
		write_raw_json(sys.exec(CTL_SH .. " set_dns " .. preset))
		return
	end

	if act == "toggle_watchdog" then
		local mode = http.formvalue("mode") or ""
		if mode ~= "off" and mode ~= "monitor" and mode ~= "reconnect" then
			write_raw_json('{"ok":false,"err":"invalid watchdog mode"}')
			return
		end
		write_raw_json(sys.exec(CTL_SH .. " toggle_watchdog " .. mode))
		return
	end

	if act == "set_gsheet" then
		local enabled = http.formvalue("enabled") or "0"
		local url = http.formvalue("url") or ""
		local secret = http.formvalue("secret") or ""
		if enabled ~= "0" and enabled ~= "1" then
			write_raw_json('{"ok":false,"err":"invalid enabled flag"}')
			return
		end
		if url ~= "" and not url:match("^https://script%.google%.com/macros/s/[A-Za-z0-9_%-]+/exec$") then
			write_raw_json('{"ok":false,"err":"Invalid Google Apps Script Web App URL"}')
			return
		end
		write_raw_json(sys.exec(CTL_SH .. " set_gsheet " .. enabled .. " " .. shell_quote(url) .. " " .. shell_quote(secret)))
		return
	end

	if act == "test_gsheet" then
		write_raw_json(sys.exec(CTL_SH .. " test_gsheet"))
		return
	end

	if act == "diag" then
		local kind = http.formvalue("kind") or ""
		local target = http.formvalue("target") or ""
		if kind ~= "ping" and kind ~= "public_ip" and kind ~= "dns_test" then
			write_raw_json('{"ok":false,"err":"invalid diag kind"}')
			return
		end
		if target ~= "" and not target:match("^[A-Za-z0-9%.%-]+$") then
			write_raw_json('{"ok":false,"err":"invalid target host"}')
			return
		end
		write_raw_json(sys.exec(CTL_SH .. " diag " .. kind .. " " .. target))
		return
	end

	if act == "set_wifi_country" then
		local cc = http.formvalue("country") or ""
		if cc ~= "CN" and cc ~= "US" and cc ~= "AU" then
			write_raw_json('{"ok":false,"err":"invalid country"}')
			return
		end
		write_raw_json(sys.exec(CTL_SH .. " set_wifi_country " .. cc))
		return
	end

	if act == "toggle_feature" then
		local key = http.formvalue("key") or ""
		local val = http.formvalue("val") or ""
		if not key:match("^[a-z_]+$") or (val ~= "0" and val ~= "1") then
			write_raw_json('{"ok":false,"err":"invalid feature parameters"}')
			return
		end
		write_raw_json(sys.exec(CTL_SH .. " toggle_feature " .. key .. " " .. val))
		return
	end

	if act == "drop_cache" then
		write_raw_json(sys.exec(CTL_SH .. " drop_cache"))
		return
	end

	if act == "clear_watchdog_error" then
		write_raw_json(sys.exec(CTL_SH .. " clear_watchdog_error"))
		return
	end

	if act == "traffic_save" then
		write_raw_json(sys.exec(TRAFFIC_SH .. " save"))
		return
	end

	if act == "traffic_reset" then
		write_raw_json(sys.exec(TRAFFIC_SH .. " reset"))
		return
	end

	if act == "traffic_clear_queue" then
		write_raw_json(sys.exec(TRAFFIC_SH .. " clear_queue"))
		return
	end

	if act == "devices" or act == "device_rename" or act == "device_trust" or act == "device_trust_current" then
		local fs = require("nixio.fs")
		local result
		if act == "devices" then
			result = inventory(http, sys, fs)
		elseif http.getenv("REQUEST_METHOD") == "POST" then
			result = update_device_settings(http, sys, fs, act)
		else
			result = { ok = false, err = "POST required" }
		end
		http.prepare_content("application/json")
		http.write_json(result)
		return
	end

	if act == "device_pause" or act == "device_resume" then
		local mac = normalize_mac(http.formvalue("mac"))
		if http.getenv("REQUEST_METHOD") ~= "POST" or not mac then
			write_raw_json('{"ok":false,"err":"A POST with a valid MAC is required"}')
			return
		end
		if act == "device_pause" then
			local admin = management_mac(http, sys)
			if not admin or mac == admin or not lan_devices(sys, require("nixio.fs"))[mac] then
				write_raw_json('{"ok":false,"err":"Pause is unavailable for this device or management session"}')
				return
			end
			write_raw_json(sys.exec(PAUSE_SH .. " pause " .. shell_quote(mac) .. " " .. shell_quote(admin)))
		else
			write_raw_json(sys.exec(PAUSE_SH .. " resume " .. shell_quote(mac)))
		end
		return
	end

	if act == "wifi_radios" or act == "wifi_scan" then
		local result
		if act == "wifi_radios" then
			result = { ok = true, radios = wifi_radios(sys) }
		elseif http.getenv("REQUEST_METHOD") == "POST" then
			result = scan_wifi(sys, require("nixio.fs"), http.formvalue("iface"))
		else
			result = { ok = false, err = "POST required" }
		end
		http.prepare_content("application/json")
		http.write_json(result)
		return
	end

	if act == "wol" then
		local mac = (http.formvalue("mac") or ""):upper():gsub("%-", ":")
		local ok, msg = send_wol(mac)
		http.prepare_content("application/json")
		http.write_json({ ok = ok, msg = msg })
		return
	end

	if act == "effective_network" then
		http.write_json(effective_network(sys))
		return
	end

	if act == "router_health" then
		local fs = require("nixio.fs")
		local function read_first_num(path)
			local f = io.open(path, "r")
			if not f then return nil end
			local line = f:read("*l")
			f:close()
			return line and tonumber(line:match("(%d+)")) or nil
		end

		local mem_avail, mem_free, mem_buf, mem_cached, sunreclaim
		read_lines("/proc/meminfo", function(line)
			local k, v = line:match("^([%w_]+):%s*(%d+)")
			if not k then return end
			v = tonumber(v)
			if k == "MemAvailable" then mem_avail = v
			elseif k == "MemFree" then mem_free = v
			elseif k == "Buffers" then mem_buf = v
			elseif k == "Cached" then mem_cached = v
			elseif k == "SUnreclaim" then sunreclaim = v
			end
		end)
		local mem_estimated = false
		local mem_source = "MemAvailable"
		if not mem_avail then
			if mem_free and mem_buf and mem_cached then
				mem_avail = mem_free + mem_buf + mem_cached
				mem_estimated = true
				mem_source = "MemFree+Buffers+Cached"
			else
				mem_source = nil
			end
		end

		local ct_count = read_first_num("/proc/sys/net/netfilter/nf_conntrack_count")
			or read_first_num("/proc/sys/net/ipv4/netfilter/ip_conntrack_count")
		local ct_max = read_first_num("/proc/sys/net/netfilter/nf_conntrack_max")
			or read_first_num("/proc/sys/net/ipv4/netfilter/ip_conntrack_max")

		local procs = {}
		local pdir = fs and fs.dir and fs.dir("/proc")
		if pdir then
			for entry in pdir do
				if entry:match("^%d+$") then
					local pname, rss
					read_lines("/proc/" .. entry .. "/status", function(line)
						if not pname then pname = line:match("^Name:%s*(.+)$") end
						if not rss then
							local kb = line:match("^VmRSS:%s*(%d+)")
							if kb then rss = tonumber(kb) end
						end
					end)
					if pname and rss and rss > 0 then
						procs[#procs + 1] = { pid = tonumber(entry), name = pname, rss_kb = rss }
					end
				end
			end
		end
		table.sort(procs, function(a, b)
			if a.rss_kb ~= b.rss_kb then return a.rss_kb > b.rss_kb end
			return a.pid < b.pid
		end)
		local top_procs = {}
		for i = 1, math.min(10, #procs) do
			top_procs[i] = procs[i]
		end

		local now_ts = os.time()
		local uptime_s = monotonic_seconds()
		local last_tick = read_first_num("/tmp/xmir_traffic.last_tick")
		local age_sec = (last_tick and now_ts >= last_tick) and (now_ts - last_tick) or nil
		local cron_state
		if last_tick then
			cron_state = (age_sec and age_sec > 600) and "delayed" or "ok"
		elseif uptime_s and uptime_s < 600 then
			cron_state = "just_booted"
		else
			cron_state = "delayed"
		end

		http.prepare_content("application/json")
		http.write_json({
			ok = true,
			mem_available_kb = mem_avail,
			mem_available_estimated = mem_estimated,
			mem_available_source = mem_source,
			sunreclaim_kb = sunreclaim,
			conntrack_count = ct_count,
			conntrack_max = ct_max,
			top_processes = top_procs,
			cron_traffic = {
				last_tick = last_tick,
				age_sec = age_sec,
				uptime_sec = uptime_s and math.floor(uptime_s) or nil,
				status = cron_state
			}
		})
		return
	end

	write_raw_json('{"ok":false,"err":"unknown action"}')
end
