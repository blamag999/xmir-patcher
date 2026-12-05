# Xiaomi CR8806 — Tài liệu Hướng dẫn & Tổng hợp Thay đổi

> **Mục tiêu:** Xiaomi CR8806 (`ISPVER 6.0.16` / `ROM 6.2.33`, Qualcomm IPQ5000, Linux 4.4.16, BusyBox v1.25.1).  
> **Cơ chế:** Chạy an toàn qua `mount --bind` trên RAM, **không ghi đè phân vùng Flash hệ thống**.

---

## 1. Hướng dẫn cài đặt & gỡ bỏ

### Cài mới / Cập nhật
1. Chạy `run.bat` (Windows) hoặc `run.sh` (Linux/macOS).
2. Chọn **`1`** nhập IP router (mặc định `192.168.31.1`) → chọn **`2`** mở SSH (nếu chưa có).
3. *(Nếu đang cài bản cũ)* Chọn **`8`** → **`5 - Uninstall EN/RU languages`** để gỡ bản cũ trước.
4. Chọn **`5 - Install EN/RU languages`**.
5. Vào `http://192.168.31.1` → đăng nhập → mở tab **Custom Panel**.

### Gỡ cài đặt & Khôi phục khẩn
- Qua menu: **`8`** → **`5 - Uninstall EN/RU languages`** → **`9 - Reboot device`**.
  - Trình gỡ tự hoàn tác dịch vụ đã sửa và dọn quy tắc **Pause** trước khi xóa backend; nếu bước dọn lỗi, trình gỡ dừng để giữ đường phục hồi.
  - Chỉ xóa `/data/xmir_custom/` sau khi đã gỡ sạch và xác nhận mọi dịch vụ trở lại bình thường.
- Qua SSH (nếu cần khôi phục khẩn):
  - Khôi phục dịch vụ: `/etc/crontabs/patches/custom_ui/custom_ctl.sh restore_services` (hoặc `restore_service telemetry`)
  - Gỡ toàn bộ quy tắc Pause: `/etc/crontabs/patches/custom_ui/pause_firewall.sh uninstall`

---

## 2. Hướng dẫn Google Sheets Cloud Dashboard (0 ghi NAND cho lịch sử)

1. Tạo Google Sheet mới → **Extensions → Apps Script**.
2. Dán [`google_dashboard/Code.gs`](google_dashboard/Code.gs) vào `Code.gs`; tạo file HTML tên `Dashboard` và dán [`google_dashboard/Dashboard.html`](google_dashboard/Dashboard.html).
3. Trong **Project Settings → Script Properties**, thêm 2 khóa bắt buộc (khác nhau, dài ≥ 8 ký tự, không bắt đầu bằng `CHANGE_ME`):
   - `INGEST_TOKEN`: token cho router gửi dữ liệu (`doPost`).
   - `VIEW_TOKEN`: token mở Dashboard (`doGet`).
   - *(Tùy chọn)* `TRAFFIC_TIME_ZONE`: múi giờ IANA chia ngày/tháng. Bộ mới mặc định dùng múi giờ Sheet; bộ đã có lịch sử mặc định giữ múi giờ Apps Script cũ. Nếu lịch sử trước đó dùng múi giờ khác, đặt thuộc tính này trước lần chạy đầu tiên.
4. *(Tùy chọn)* Tạo **Trigger** chạy `pruneOldRawSamples` mỗi ngày lúc 03:00 để chốt `LAST_PRUNED_DATE` và xóa mẫu thô quá 7 ngày.
5. **Deploy → New deployment → Web app** (`Execute as: Me`, `Who has access: Anyone`) → dán URL + `INGEST_TOKEN` vào mục **Google Sheets Cloud Sync** trên Custom Panel → **Save** → **Push Now**. Mở Dashboard tại:
   ```text
   https://script.google.com/macros/s/.../exec?token=VIEW_TOKEN_CUA_BAN
   ```

---

## 3. Tổng hợp các thay đổi đã làm

### A. Danh sách tệp chính
| Tệp | Vị trí trên router / vai trò | Tóm tắt chức năng |
| :--- | :--- | :--- |
| `data/base.en.po`, `data/lang_patch.sh` | `/etc/crontabs/patches/` + RAM overlay | Anh hóa 100% Web UI CR8806 (bọc `<%: ... %>`, nạp `base.en.lmo`, chèn tab Custom Panel). |
| `data/lang_install.sh`, `data/lang_uninstall.sh`, `install_lang.py` | Trình cài đặt / gỡ bỏ | Upload `custom_ui/`, cài cron `traffic_stat.sh`, hoàn tác dịch vụ & dọn firewall khi gỡ. |
| `data/custom_ui/custom.htm`, `custom.lua` | `/usr/lib/lua/luci/{view,controller}/web/` *(RAM)* | Giao diện & LuCI API (`/web/custom`, `/web/custom/api`, `/web/custom/backup`) kế thừa xác thực `stok`. |
| `data/custom_ui/custom_ctl.sh` | `/etc/crontabs/patches/custom_ui/` | Quản lý phần cứng, dịch vụ, DNS, Watchdog, Diagnostics, Wi-Fi country, `XQFeatures` overlay. |
| `data/custom_ui/traffic_stat.sh` | `/etc/crontabs/patches/custom_ui/` | Đếm lưu lượng WAN, đo `wan_speed`/`ping_ms`/`clients_band`, hàng đợi tách pha gửi Google Sheets. |
| `data/custom_ui/pause_firewall.sh` | `/etc/crontabs/patches/custom_ui/` | Áp dụng/hoàn tác quy tắc chặn `LAN → WAN` theo MAC (IPv4 + IPv6) và fw3 include. |
| `google_dashboard/Code.gs`, `Dashboard.html`, `test/migration-coercion.test.js` | Apps Script + Test | Backend & UI biểu đồ Google Sheets (Schema v4, nâng cấp 2 pha từ v1–v3, fail-closed token, test hồi quy). |

### B. Chi tiết thay đổi theo nhóm tính năng
1. **System, Services & Hoàn tác (`custom_ctl.sh`, `custom.lua`, `custom.htm`):**
   - Giám sát CPU, RAM (256 MB + Drop Cache), nhiệt độ SoC, Uptime, Qualcomm NSS/ECM.
   - **Apply Recommended Optimization** tắt 5 nhóm (3 agent TQ `CuInformLoad`/`wolink`/`elink` + ẩn hook WAN `wolink`, OTA, Plugin Center, Game Accel, Telemetry DNS) nhưng **giữ nguyên Xiaomi Home** (`messagingagent.sh`, `xq_info_sync_mqtt`, `api/broker/app.miwifi.com`). Nhóm tùy chọn gồm Telnet, PPPoE Relay, Smart Scene, MIoT Wi-Fi, UPnP, IGMP Proxy, LED, SSH.
   - Hiển thị chi tiết trạng thái dịch vụ (`service_details`: tách riêng cấu hình khởi động `boot`, tiến trình `proc`, địa chỉ/cổng `bind` và lịch `cron`), cùng bản vá `global: false` cho AJAX để tránh xung đột với `g.js.htm` mặc định.
   - Tự sao lưu cấu hình dịch vụ gốc vào `/data/xmir_custom/service-backup` trước lần sửa đầu tiên để **Restore Service Settings** hoàn tác chính xác.
2. **DNS, Watchdog, Diagnostics & Backup (`custom_ctl.sh`, `custom.lua`):**
   - **Quick DNS:** `ISP Default`, `AdGuard (94.140.14.14)`, `Cloudflare`, `Google`, `Quad9`; tự dọn `/tmp/dnsmasq.d/xmir_dns.conf` và hoàn tác nếu `dnsmasq restart` lỗi.
   - **WAN Watchdog:** 3 chế độ (`OFF` / `Monitor Only` / `Auto-Reconnect`), kiểm tra đường đi qua `ip route get` + `ICMP` + `HTTPS`, bỏ qua AP/Mesh/WAN tắt tay, khóa `halted` kèm nút **Clear Error**.
   - **Diagnostics & Backup:** `Ping`, `Test DNS Block` (5 nhãn trung lập), `Check Public IP / CGNAT` (`api.ipify.org`); tải `.tar.gz` (`/etc/config` + `/data/xmir_custom`, loại `gsheet.conf`, `Cache-Control: no-store`).
3. **LAN Devices & Wi-Fi Channel Advisor (`custom.lua`, `custom.htm`):**
   - Bảng **LAN Devices** gộp DHCP lease + ARP + IPv4 `REACHABLE`, hỗ trợ Alias (`/data/xmir_custom/aliases.conf`), Trust từng máy hoặc **Trust All Current** (`/data/xmir_custom/trusted_macs.conf`), gắn nhãn `NEW` / `Private / Local MAC`, tra OUI từ ROM trong RAM, và Wake-on-LAN (`nixio`).
   - **Wi-Fi Channel Advisor:** Quét `iwinfo` theo xác nhận với `timeout -t` (tương thích BusyBox v1.25.1), khóa quét tự thu hồi sau 60s, ưu tiên kênh 5 GHz không DFS.
4. **Network Metrics & Google Sheets Schema v4 (`traffic_stat.sh`, `Code.gs`, `Dashboard.html`):**
   - Thêm `wan_speed` (ưu tiên `swconfig dev switch1`, dự phòng `ethtool`), `ping_ms` (`1.1.1.1` → `94.140.14.14`) và `clients_band` (`2.4G / 5G / Wired / Unknown` từ `iwinfo` + `brctl showmacs` + `ip neigh` gồm `REACHABLE`/`DELAY`/`PROBE`/`STALE` còn trong bridge).
   - Hàng đợi RAM tách pha (`INFLIGHT_FILE`), gộp ngày khi vượt 576 dòng, không ghi `FLASH_DB` khi bật Cloud.
   - `Code.gs` hỗ trợ nâng cấp 2 pha từ v1–v3 lên v4 (chấp nhận ép kiểu `Date`/`Number` của Sheets), cache múi giờ Sheet, bảo toàn `TRAFFIC_TIME_ZONE` cho dữ liệu cũ và sửa tổng theo ngày gốc đã lưu khi router gửi lại mẫu (`retry`).
5. **Pause / Resume Internet theo thiết bị (`pause_firewall.sh`, `custom.lua`, `custom.htm`, `custom_ctl.sh`, `traffic_stat.sh`):**
   - Tạo chain `XMIR_DEV_PAUSE` nhảy từ `FORWARD -i <lan> -o <wan>` cho cả `iptables` và `ip6tables` (chặn WAN mới, giữ nguyên LAN; luồng đã tăng tốc NSS/ECM có thể tiếp tục).
   - Chặn tự Pause chính thiết bị quản trị hoặc phiên không xác minh được MAC (hỗ trợ cả IPv6 link-local có `%zone`).
   - Tương thích ROM: tự dò cờ `-w` riêng cho IPv4/IPv6, hỗ trợ tên WAN wildcard (`pppoe+`), hỗ trợ `NETMODE` rỗng/`router`/`controller`/`whc_cap`, dùng khóa `flock -n` trong RAM và hoàn tác nếu một họ địa chỉ lỗi.
   - Khi thiếu đường IPv6/sai mode vẫn cho phép **Resume** từng máy (dọn rule đang chạy, giữ các máy còn lại để áp lại khi đủ điều kiện). Khi `fw3 reload` gặp khóa bận, xếp hàng qua `PENDING`/`APPLYING`/`VERIFIED`, thử lại nền (`deferred`) + cron `traffic_stat.sh tick` dự phòng, hiển thị rõ `Pause saved` / `Pause pending` / `Pause applied`.

---

## 4. Checklist kiểm tra & nghiệm thu trên CR8806 thật

- [ ] **Kiểm chứng ngoại tuyến hiện tại:** `node --test google_dashboard/test/migration-coercion.test.js` (**3/3 pass**) và `sh -n` trên toàn bộ script đạt.
- [ ] **Cài đặt & Anh hóa:** Giao diện tiếng Anh đầy đủ, tab **Custom Panel** hoạt động bình thường; sau khi test xong, thử **Uninstall** qua menu và reboot xác nhận router về nguyên trạng.
- [ ] **Services & Xiaomi Home:** Chạy **Apply Recommended Optimization** → kiểm tra Xiaomi Home qua 4G/5G vẫn điều khiển được; reboot xác nhận agent TQ/OTA/Game Accel vẫn tắt; thử **Restore Service Settings** đối chiếu lại trạng thái gốc.
- [ ] **LAN Devices & Wi-Fi Advisor:** Kiểm tra thiết bị IP tĩnh, điện thoại dùng Private MAC, **Rename** / **Trust All Current** giữ qua reboot, Wake-on-LAN, và quét Wi-Fi không làm treo kết nối.
- [ ] **Network Metrics & Google Sheets:** Đối chiếu `wan_speed` (100 Mbps / 1 Gbps / mất link), `ping_ms`, `clients_band` (có dây + 2.4/5 GHz); test nâng cấp bản sao Sheet v3 → v4, `Push Now` và `Dashboard.html`.
- [ ] **Pause / Resume Internet:** Thử từ phiên quản trị IPv4 và IPv6; xác nhận nút Pause bị khóa với chính máy đang quản trị; Pause máy đích → xác nhận chặn WAN mới, giữ LAN, máy khác dùng mạng bình thường, quan sát tác động lên video đang chạy (NSS/ECM); thử `fw3 reload`, reboot, `Resume` (kể cả khi tắt IPv6 WAN) và gỡ panel.

## 5. IP cố định DHCP

Mở **Advanced → Thiết bị trong mạng → IP cố định** rồi mở dòng thiết bị. Nút 🔒 gợi ý IPv4 hiện tại, ✎ sửa IPv4 đã đặt, và × bỏ đặt chỗ sau khi xác nhận. Thiết bị đã đặt chỗ vẫn có mặt khi ngoại tuyến. IP thấy gần nhất có thể khác IP đã đặt khi thiết bị chưa gia hạn DHCP. Kết nối lại hoặc gia hạn DHCP ở thiết bị để nhận địa chỉ mới. IP tự cấu hình trên máy khác có thể chưa xuất hiện trong lease, neighbor hoặc ARP.

Panel ghép theo MAC và dùng `config host` trong `/etc/config/dhcp`. Các mục dùng chung nhiều MAC, DUID, hostid hoặc tag được giữ để quản lý bằng công cụ đã tạo chúng. Với mục có thuộc tính bổ sung như leasetime, panel cho sửa riêng IPv4 nếu ánh xạ đơn giản và giữ chức năng xóa toàn bộ mục ở công cụ gốc. Cài lại hoặc gỡ panel giữ cấu hình DHCP. Mỗi thao tác thành công cần một lần ghi cấu hình bền vững. UCI có thể chuẩn hóa định dạng và bỏ chú thích khi ghi lại.

### Bằng chứng từ ROM 6.2.33

- SquashFS của ROM CR8806 đi kèm repository xác nhận OpenWrt 18.06-SNAPSHOT, ARM Cortex-A7, dnsmasq 2.80 và metadata Xiaomi ghi Linux 4.4.16. Đối chiếu kernel đang chạy bằng `uname -r` khi nghiệm thu.
- `/etc/init.d/dnsmasq` đưa mục `host` vào `dhcp-host=`, đặt dấu `set:lan` trên dải IPv4 stock và tạo lại tệp cấu hình qua procd khi reload. Mặc định lease là `/tmp/dhcp.leases`; panel đọc vị trí từ UCI và xác nhận nó khớp cấu hình đang chạy trước khi ghi. Phạm vi ghi hiện tại yêu cầu một tiến trình dnsmasq đang phục vụ DHCP LAN. Các nguồn host riêng không đọc được hoặc dùng `dhcp-hostsfile` / `dhcp-hostsdir` làm thao tác ghi dừng an toàn.
- Trang Xiaomi `dhcp_ip_mac.htm` gọi `macbind_info`, `mac_bind` và `mac_unbind`. Controller trong ROM là bytecode Xiaomi. Cần xác nhận qua GUI gốc và reboot xem các thao tác Xiaomi có chia sẻ hoặc ghi đè đặt chỗ UCI hay không.
- Giao dịch khóa các request của panel, kiểm tra UCI chưa commit và so sánh bản cấu hình hiện hành trước khi thay tệp nguyên tử. Các trình ghi ngoài panel có thể không cùng khóa. Khi phát hiện xung đột trong rollback, panel giữ `/etc/.xmir-dhcp.*/original` để kiểm tra qua SSH.
- Không sửa tham số DNS trong UCI. Reload dnsmasq theo ROM vẫn làm mới tiến trình, vì vậy cần xác nhận thời gian gián đoạn và trạng thái AdGuard Home/DNS Failover trong cấu hình thực tế.

### Cập nhật từ Windows qua SSH

Dùng [Update-CR8806-Dhcp.ps1](scripts/Update-CR8806-Dhcp.ps1) khi router đã cài và mở được Custom Panel. Lưu tệp vào Downloads, mở **PowerShell trên máy tính** và chạy nguyên lệnh dưới đây. Thay địa chỉ IP nếu router dùng IP khác.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\Downloads\Update-CR8806-Dhcp.ps1" -RouterIp 192.168.31.1
```

- Dấu nhắc `PS C:\...>` là PowerShell. Dấu nhắc `root@XiaoQiang:~#` là shell trên router. Dấu nhắc `>>>` là Python. Gõ `exit` ở shell router hoặc `exit()` ở Python để trở lại PowerShell nếu đã mở các phiên này từ PowerShell. Cú pháp `<<'PY'` thuộc Bash.
- Máy tính cần Python 3 qua `py -3`, Windows OpenSSH Client qua `ssh.exe` và kết nối đến GitHub. Script tải theo SHA commit cố định và kiểm tra SHA-256 trên máy tính trước khi truyền qua SSH. Router dùng `tar` để nhận tệp.
- CR8806 có thể chỉ cung cấp khóa máy chủ `ssh-rsa`. Script bật `HostKeyAlgorithms=+ssh-rsa` cho riêng lần kết nối. Nếu được hỏi xác nhận khóa máy chủ, đối chiếu fingerprint router đã xác minh. Giữ nguyên kiểm tra khóa máy chủ và không xóa known_hosts để bỏ qua cảnh báo khóa thay đổi.
- Ba dòng `OK` chỉ xác nhận tệp tải về. Chờ dòng `Da cap nhat Custom Panel.` rồi tải lại trang quản trị và mở **Advanced → Thiết bị trong mạng**. Script in đường dẫn bản sao lưu dưới `/data/cr8806-panel-backup.*`.
- Nếu panel báo “Không đọc được IP cố định DHCP” trong khi `uci show dhcp` thành công, kiểm tra phiên bản module. Commit `6cef96757fea08633542ecda2bb66adbed7110c8` tải gói UCI trước và dùng bộ lọc `host`. Danh sách hợp lệ có thể rỗng.
- Khi bàn giao lệnh, ghi rõ shell, nơi chạy, điều kiện tiên quyết, SHA commit, dấu hiệu thành công và phần đã kiểm thử. Với máy Windows, cung cấp một tệp PowerShell hoặc một khối PowerShell hoàn chỉnh. Khi lỗi, giữ lại dòng lỗi đầu tiên và thông báo cuối cùng để phân biệt lỗi tải tệp, bắt tay SSH, xác thực và ghi tệp trên router.

### Kiểm tra bằng SSH trên CR8806

Dùng thiết bị thử riêng. Trước khi cập nhật panel theo mục 1, mở SSH và tạo mốc so sánh có quyền root:

```sh
umask 077
check=/data/xmir-dhcp-uat
mkdir -p "$check" || exit 1
[ ! -e "$check/dhcp.before" ] || { echo "Already has a DHCP baseline: $check"; exit 1; }
[ -z "$(uci changes dhcp)" ] || { echo 'Resolve pending DHCP changes first'; exit 1; }
cp -p /etc/config/dhcp "$check/dhcp.before" || exit 1
uci export dhcp > "$check/uci.before"
find /etc/config -type f ! -name dhcp -exec sha256sum {} \; | sort > "$check/config.before"
uname -r
uci -c /usr/share/xiaoqiang get xiaoqiang_version.version.ROM
ubus call network.interface.lan status
mount | grep -E 'overlay|/usr/lib/lua/luci'
pidof dnsmasq
ps w | grep -E '[d]nsmasq|[A]dGuardHome|[t]x3-dns'
[ ! -x /etc/init.d/tx3-dns ] || /etc/init.d/tx3-dns status
nslookup example.org
```

Cài nhánh thử qua mục 1. Mở panel và lần lượt đặt IP hiện tại, thay bằng IP LAN trống, gia hạn ở máy thử, ngắt kết nối và kiểm tra mục ngoại tuyến. Đặt và bỏ một mục qua giao diện Xiaomi gốc để đối chiếu hai giao diện. Kiểm tra client DHCP động, website qua AdGuard Home và chuyển trạng thái DNS Failover theo quy trình extension. Chụp số liệu trước/sau và kiểm tra thêm trên màn hình hẹp. Sau mỗi mốc, chạy khối sau. Giữ một mục thử qua reboot, cập nhật panel, gỡ panel và reboot lại, rồi chạy lại khối lệnh.

```sh
check=/data/xmir-dhcp-uat
uci changes dhcp
uci show dhcp | grep -E '=host$|\.(mac|ip|leasefile|resolvfile)='
ip -4 neigh show
cat /proc/net/arp
for pid in $(pidof dnsmasq); do
    tr '\000' '\n' < "/proc/$pid/cmdline"
done
for generated in /var/etc/dnsmasq.conf.*; do
    [ -f "$generated" ] || continue
    /usr/sbin/dnsmasq --test -C "$generated" || break
    grep -E '^(dhcp-host|dhcp-range|dhcp-leasefile|resolv-file)=' "$generated"
    leasefile=$(sed -n 's/^dhcp-leasefile=//p' "$generated" | head -n 1)
    [ -z "$leasefile" ] || cat "$leasefile"
done
uci export dhcp > "$check/uci.after"
diff -u "$check/uci.before" "$check/uci.after"
find /etc/config -type f ! -name dhcp -exec sha256sum {} \; | sort > "$check/config.after"
diff -u "$check/config.before" "$check/config.after"
ps w | grep -E '[d]nsmasq|[A]dGuardHome|[t]x3-dns'
[ ! -x /etc/init.d/tx3-dns ] || /etc/init.d/tx3-dns status
nslookup example.org
```

Để hoàn tác bản panel, gỡ bản thử và cài từ commit baseline theo mục 1. Để bỏ mục thử DHCP, dùng nút × trước khi gỡ panel. Nếu cần phục hồi toàn bộ cấu hình DHCP đã sao lưu, so sánh trước để giữ các thay đổi hợp lệ phát sinh sau lúc lấy mốc, rồi dùng khối dưới đây trong phiên quản trị có đường SSH dự phòng. Khi panel báo khôi phục thất bại, kiểm tra thêm `/etc/.xmir-dhcp.*/original` và chỉ dọn thư mục giao dịch sau khi đã xác nhận cấu hình và dịch vụ.

```sh
check=/data/xmir-dhcp-uat
diff -u "$check/dhcp.before" /etc/config/dhcp
# Chạy phần sau khi đã xác nhận muốn khôi phục toàn bộ tệp DHCP.
[ -s "$check/dhcp.before" ] || exit 1
[ -z "$(uci changes dhcp)" ] || exit 1
tmp=$(mktemp /etc/.xmir-dhcp-restore.XXXXXX) || exit 1
cp -p "$check/dhcp.before" "$tmp" && mv -f "$tmp" /etc/config/dhcp &&
    /etc/init.d/dnsmasq reload && pidof dnsmasq && nslookup example.org
```

Kiểm thử phát triển từ gốc repository bằng `lua tests/dhcp-reservation.lua` hoặc `texlua tests/dhcp-reservation.lua`.
