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
local DEVICE_LOCK = "/tmp/xmir-device-settings.lock"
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

	local lan_status = sys.exec("ubus call network.interface.lan status 2>/dev/null") or ""
	local lan = lan_status:match('"l3_device"%s*:%s*"([^"]+)"')
		or lan_status:match('"device"%s*:%s*"([^"]+)"')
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

	-- Mark stations currently associated to Wi-Fi interfaces bridged into LAN
	if fs and fs.dir then
		local iter = fs.dir("/sys/class/net/" .. lan .. "/brif")
		if iter then
			for port in iter do
				if port:match("^[A-Za-z0-9._%-]+$") then
					local assoc = sys.exec("iwinfo " .. shell_quote(port) .. " assoclist 2>/dev/null") or ""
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

local function inventory(sys, fs)
	local aliases = read_device_settings(ALIASES_FILE, true, fs)
	local trusted = read_device_settings(TRUSTED_FILE, false, fs)
	if not aliases or not trusted then return { ok = false, err = "Cannot read saved device settings" } end
	local results, prefixes = {}, {}
	for mac, device in pairs(lan_devices(sys, fs)) do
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
	return { ok = true, devices = results }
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

	if not fs.mkdir(DEVICE_LOCK, "0700") then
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
	fs.rmdir(DEVICE_LOCK)
	if not ok then return { ok = false, err = "Cannot update device settings" } end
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

function action_api()
	local http = require("luci.http")
	local sys = require("luci.sys")
	local act = http.formvalue("action") or "status"

	if act == "status" then
		write_raw_json(sys.exec(CTL_SH .. " status"))
		return
	end

	if act == "toggle_service" then
		local name = http.formvalue("name") or ""
		local mode = http.formvalue("mode") or ""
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
			result = inventory(sys, fs)
		elseif http.getenv("REQUEST_METHOD") == "POST" then
			result = update_device_settings(http, sys, fs, act)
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

	write_raw_json('{"ok":false,"err":"unknown action"}')
end
