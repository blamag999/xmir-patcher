# Xiaomi CR8806 — Tài liệu Việt hóa/Anh hóa 100% & Custom Control Panel

> **Phiên bản firmware đối chiếu:** Xiaomi CR8806 (`ISPVER 6.0.16` / `ROM 6.2.33`, Qualcomm IPQ5000, Linux 4.4.16)  
> **Commit triển khai:** `d9ce979` trên nhánh `main` (`blamag999/xmir-patcher`)

---

## 1. Tổng quan các thay đổi

Bản cập nhật này giải quyết 2 mục tiêu chính trên firmware gốc Xiaomi CR8806 mà **không ghi đè phân vùng Flash hệ thống** (chạy an toàn qua cơ chế `mount --bind` trên RAM):

1. **Chuyển giao diện Web sang tiếng Anh gần như 100%:**
   - Bổ sung toàn bộ chuỗi i18n còn thiếu của CR8806 vào `data/base.en.po`.
   - Bọc thẻ dịch `<%: ... %>` cho các chuỗi tiếng Trung bị viết cứng (hardcode) trong các trang `.htm` chính qua `data/lang_patch.sh`.
2. **Tích hợp trang quản lý mới (`Custom Panel`) ngay trên Web UI:**
   - Giám sát phần cứng theo thời gian thực (CPU, RAM, Nhiệt độ, Uptime, Qualcomm NSS Offload).
   - Thống kê lưu lượng WAN Up/Down theo Ngày và Tháng (GB), cơ chế chống mòn chip nhớ Flash.
   - Bảng công tắc bật/tắt dịch vụ thừa, telemetry & nhà mạng TQ (vẫn giữ nguyên kết nối **Xiaomi Home** từ xa).
   - Bộ công cụ mạng mở rộng: Đổi DNS nhanh, Adblock DNS Lite, Wake-on-LAN, Đổi vùng công suất Wi-Fi, Mở khóa cờ ẩn `XQFeatures`.

---

## 2. Chi tiết các tệp đã chỉnh sửa & thêm mới

### A. Tệp mới trong `data/custom_ui/`

| Tệp | Đường dẫn trên Router | Chức năng |
| :--- | :--- | :--- |
| `data/custom_ui/custom.htm` | `/usr/lib/lua/luci/view/web/custom.htm` *(RAM)* | Giao diện trang **Custom Panel** (4 thẻ chức năng, tự cập nhật mỗi 6 giây). |
| `data/custom_ui/custom.lua` | `/usr/lib/lua/luci/controller/web/custom.lua` *(RAM)* | LuCI controller cho `/web/custom` và API `/web/custom/api`, kế thừa xác thực admin `stok`, lọc tham số theo allowlist và tích hợp **Wake-on-LAN** trực tiếp bằng thư viện `nixio.so`. |
| `data/custom_ui/custom_ctl.sh` | `/etc/crontabs/patches/custom_ui/custom_ctl.sh` | Backend xử lý thông số CPU/RAM/nhiệt độ/NSS, bật/tắt dịch vụ, đổi DNS, Adblock Lite, Wi-Fi country, và nạp RAM overlay cho `XQFeatures.lua`. |
| `data/custom_ui/traffic_stat.sh` | `/etc/crontabs/patches/custom_ui/traffic_stat.sh` | Script đếm lưu lượng WAN chạy cron mỗi 5 phút. Đếm trên RAM (`/tmp/xmir_traffic.db`), xử lý tràn bộ đếm 32-bit/reboot và chỉ đồng bộ xuống `/data/xmir_custom/traffic.db` mỗi 6 giờ. |

### B. Tệp đã cập nhật trong `xmir-patcher`

| Tệp | Nội dung thay đổi |
| :--- | :--- |
| `data/base.en.po` | Sửa lỗi thiếu `msgstr ""` (dòng 43) và bổ sung **239 mục dịch** (105 múi giờ UTC, 97 chuỗi i18n riêng của CR8806 và các chuỗi hardcode). Tổng sau biên dịch `base.en.lmo`: **2.068 mục** (khớp **1.287/1.287** chuỗi trên CR8806). |
| `install_lang.py` | Tự động upload toàn bộ tệp trong `data/custom_ui/` lên `/tmp/custom_ui/` khi chạy mục cài ngôn ngữ. |
| `data/lang_install.sh` | Sao lưu `header.htm`, cài `custom_ui` vào `/etc/crontabs/patches/custom_ui/`, cấp quyền thực thi và đăng ký cron `*/5 * * * * .../traffic_stat.sh tick`. |
| `data/lang_patch.sh` | Chạy `sed` bọc `<%: ... %>` cho 15 tệp `.htm` bị hardcode tiếng Trung; nạp `custom.lua` & `custom.htm`; chèn tab **Custom Panel** vào `header.htm`; gọi `custom_ctl.sh apply_boot` để khôi phục cấu hình sau mỗi lần reboot. |
| `data/lang_uninstall.sh` | Gỡ sạch `custom.lua`, `custom.htm`, khôi phục `header.htm`, xóa cron `traffic_stat.sh`, xóa `/etc/dnsmasq.d/xmir_*.conf`, gỡ `mount --bind` của `/usr/lib/lua/xiaoqiang` và tải lại `dnsmasq`/`luci`. |

---

## 3. Các chức năng trên trang `Custom Panel`

### 3.1. System & Hardware Overview
- **CPU Load (%) & Load Average** (1p / 5p / 15p) từ `/proc/stat` và `/proc/loadavg`.
- **Memory (RAM):** Đã dùng / Tổng 256MB / Cache & Buffer từ `/proc/meminfo` + nút **Drop RAM Cache** (`sync && echo 3 > /proc/sys/vm/drop_caches`).
- **SoC Temperature (°C):** Đọc từ `/sys/class/thermal/thermal_zone*/temp`.
- **System Uptime** và trạng thái tăng tốc phần cứng **Qualcomm NSS / ECM Offload**.

### 3.2. WAN Traffic Monitor (GB)
- Tự động nhận diện cổng WAN đang hoạt động qua `ubus call network.interface.wan status` (`pppoe-wan` / `eth0`).
- Hiển thị tốc độ Up/Down tức thời, tổng lưu lượng **Hôm nay (GB)**, **Tháng hiện tại (GB)** và **Lịch sử 12 tháng gần nhất**.
- Bảo vệ NAND Flash: chỉ ghi xuống `/data/xmir_custom/traffic.db` mỗi **6 giờ** hoặc khi nhấn nút **Save to Flash**.

### 3.3. Privacy, Security & Service Manager
- **Xiaomi Home Remote Access (Được bảo vệ):** Giữ nguyên `messagingagent.sh`, `xq_info_sync_mqtt` và các tên miền `api.miwifi.com`, `broker.miwifi.com`, `app.miwifi.com`.
- **Nút tối ưu 1 chạm (`Apply Recommended Optimization`):** Tắt toàn bộ **Nhóm A** bên dưới:

| Nhóm | Công tắc | Thành phần tác động | Khuyến nghị |
| :---: | :--- | :--- | :---: |
| **A** | `Xiaomi Telemetry & Log` | `milog` + chặn `log.miwifi.com`, `s.miwifi.com`, `tracking.miui.com`, `data.mistat.xiaomi.com` + tắt cloud URL check | **TẮT** |
| **A** | `China ISP Agents` | `CuInformLoad` (China Mobile DPI), `wolink` (Unicom), `elink` (Telecom) | **TẮT** |
| **A** | `Auto OTA Updates` | `otapred`, `cron_fixup` và lịch cron `otapredownload` lúc 3–5h sáng | **TẮT** |
| **A** | `Plugin Center chroot` | `plugincenter` & `plugin_start_script.sh` | **TẮT** |
| **A** | `Mobile Game Accel` | `mobile_accel` & lịch cron 3 phút/lần `mobile_accel.sh` | **TẮT** |
| **A** | `Telnet Daemon` | `telnet` | **TẮT** |
| **A** | `PPPoE Relay Server` | `pppoe-server` | **TẮT** |
| **B** | `Smart Scene Cron` | `smartcontroller` & lịch cron 1 phút/lần `startscene_crontab.lua` | Tùy nhu cầu |
| **B** | `Hidden MIoT Wi-Fi` | Mạng ẩn `wl13` (`192.168.32.1` / `miot`) | Tùy nhu cầu |
| **B** | `UPnP (miniupnpd)` | `miniupnpd` | Tùy nhu cầu |
| **B** | `IGMP Proxy (IPTV)` | `igmpproxy` | Tùy nhu cầu |
| **B** | `Front Status LED` | `xqled` & `/sys/class/leds/*/brightness` | Tùy nhu cầu |
| **B** | `SSH Server (Dropbear)` | `dropbear` | Giữ BẬT khi thao tác |

### 3.4. Network & Extra Tools
- **Quick DNS Switcher:** Chuyển nhanh giữa `ISP Default`, `Cloudflare (1.1.1.1)`, `Google (8.8.8.8)`, `Quad9 (9.9.9.9)` qua `/etc/dnsmasq.d/xmir_dns.conf`.
- **Adblock DNS Lite:** Tải danh sách chặn quảng cáo gọn nhẹ từ `adaway.org` (giới hạn tối đa **15.000 domain** để an toàn cho 256MB RAM), tự kiểm tra RAM trống (`> 45MB`), không chặn tên miền Xiaomi Home và tự rollback nếu `dnsmasq --test` lỗi.
- **Wake-on-LAN:** Liệt kê thiết bị LAN từ `/tmp/dhcp.leases` để đánh thức 1 chạm hoặc nhập MAC thủ công, gửi gói UDP Magic Packet trực tiếp bằng `nixio`.
- **Wi-Fi Region / TX Power Boost:** Chuyển nhanh mã vùng Wi-Fi `CN` / `US` / `AU`.
- **Hidden `XQFeatures` Overlay:** Bật/tắt `HTTPS Web UI`, `Download Logs`, `Wi-Fi 6 TWT`, `MU-MIMO Switch` bằng lớp bọc Lua trên RAM (nạp lại bytecode gốc `XQFeatures.orig.lua`, không làm mất cấu hình mặc định của CR8806).

---

## 4. Hướng dẫn cài đặt & gỡ bỏ

### Cài đặt mới / Cập nhật
1. Tải repo mới nhất và chạy `run.bat` (Windows) hoặc `run.sh` (Linux/macOS).
2. Chọn **`1`** nhập IP router (mặc định `192.168.31.1`) → chọn **`2`** để mở SSH (nếu chưa có SSH vĩnh viễn).
3. *(Nếu trước đó đã cài gói ngôn ngữ cũ)* Chọn **`8`** → **`5 - Uninstall EN/RU languages`** để gỡ bản cũ trước.
4. Chọn **`5 - Install EN/RU languages`**.
5. Mở trình duyệt vào `http://192.168.31.1` → đăng nhập → chọn tab **Custom Panel**.

### Gỡ bỏ hoàn toàn (quay về nguyên bản)
- Chạy `run.bat` / `run.sh` → chọn **`8`** → **`5 - Uninstall EN/RU languages`**, sau đó chọn **`9 - Reboot device`**.
- Toàn bộ cấu hình dữ liệu lưu riêng nằm tại `/data/xmir_custom/` (có thể xóa thủ công qua SSH bằng `rm -rf /data/xmir_custom` nếu không muốn giữ lịch sử lưu lượng).
