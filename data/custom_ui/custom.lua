module("luci.controller.web.custom", package.seeall)

local CTL_SH = "/etc/crontabs/patches/custom_ui/custom_ctl.sh"
local TRAFFIC_SH = "/etc/crontabs/patches/custom_ui/traffic_stat.sh"

function index()
	local page = entry({"web", "custom"}, template("web/custom"), "Custom Panel", 90)
	page.leaf = false

	local api = entry({"web", "custom", "api"}, call("action_api"), "", 91)
	api.leaf = true
end

local function write_raw_json(str)
	luci.http.prepare_content("application/json")
	if str and #str > 0 then
		luci.http.write(str)
	else
		luci.http.write('{"ok":false,"err":"empty response"}')
	end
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

	if act == "toggle_adblock" then
		local mode = http.formvalue("mode") or ""
		if mode ~= "on" and mode ~= "off" and mode ~= "update" then
			write_raw_json('{"ok":false,"err":"invalid adblock mode"}')
			return
		end
		write_raw_json(sys.exec(CTL_SH .. " toggle_adblock " .. mode))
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

	if act == "traffic_save" then
		write_raw_json(sys.exec(TRAFFIC_SH .. " save"))
		return
	end

	if act == "traffic_reset" then
		write_raw_json(sys.exec(TRAFFIC_SH .. " reset"))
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
