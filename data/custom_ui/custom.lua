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

	if act == "wol" then
		local mac = (http.formvalue("mac") or ""):upper():gsub("%-", ":")
		local ok, msg = send_wol(mac)
		http.prepare_content("application/json")
		http.write_json({ ok = ok, msg = msg })
		return
	end

	write_raw_json('{"ok":false,"err":"unknown action"}')
end
