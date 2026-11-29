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
- **Nút tối ưu 1 chạm (`Apply Recommended Optimization`):** Tắt toàn bộ **Nhóm A** bên dưới. Xem cách hoàn tác ở mục 5.

| Nhóm | Công tắc | Thành phần tác động | Khuyến nghị |
| :---: | :--- | :--- | :---: |
| **A** | `Xiaomi Telemetry & Log` | Chặn `log.miwifi.com`, `s.miwifi.com`, `tracking.miui.com`, `data.mistat.xiaomi.com` | **TẮT** |
| **A** | `China ISP Agents` | `CuInformLoad` (China Mobile DPI), `wolink` (Unicom), `elink` (Telecom) | **TẮT** |
| **A** | `Auto OTA Updates` | `otapred`, `cron_fixup` và lịch cron `otapredownload` lúc 3–5h sáng | **TẮT** |
| **A** | `Plugin Center chroot` | `plugincenter` & `plugin_start_script.sh` | **TẮT** |
| **A** | `Mobile Game Accel` | `mobile_accel` & lịch cron 3 phút/lần `mobile_accel.sh` | **TẮT** |
| **B** | `Telnet Daemon` | `telnet` | **TẮT** |
| **B** | `PPPoE Relay Server` | `pppoe-server` | **TẮT** |
| **B** | `Smart Scene Cron` | `smartcontroller` & lịch cron 1 phút/lần `startscene_crontab.lua` | Tùy nhu cầu |
| **B** | `Hidden MIoT Wi-Fi` | Mạng ẩn `wl13` (`192.168.32.1` / `miot`) | Tùy nhu cầu |
| **B** | `UPnP (miniupnpd)` | `miniupnpd` | Tùy nhu cầu |
| **B** | `IGMP Proxy (IPTV)` | `igmpproxy` | Tùy nhu cầu |
| **B** | `Front Status LED` | `xqled` & `/sys/class/leds/*/brightness` | Tùy nhu cầu |
| **B** | `SSH Server (Dropbear)` | `dropbear` | Giữ BẬT khi thao tác |

### 3.4. Network & Extra Tools
- **Quick DNS Switcher:** Chuyển nhanh giữa `ISP Default`, `AdGuard (94.140.14.14)`, `Cloudflare (1.1.1.1)`, `Google (8.8.8.8)`, `Quad9 (9.9.9.9)` qua `/etc/dnsmasq.d/xmir_dns.conf` (tự động dọn bản sao runtime `/tmp/dnsmasq.d/xmir_dns.conf` khi quay về `ISP Default`).
- **WAN Watchdog (Auto-Reconnect):** Cron 5 phút/lần ping kiểm tra `1.1.1.1` và `94.140.14.14`; nếu mất mạng 3 lần liên tiếp (~15 phút) sẽ tự kết nối lại cổng WAN (`ubus call network.interface.wan down/up`), có cooldown 60 phút và ghi nhật ký sự kiện gần nhất.
- **Quick Network Diagnostics:** 1 chạm chạy **Ping Host**, **Test DNS Block** (kiểm tra AdGuard DNS chặn `doubleclick.net` hoặc tên miền tùy chọn) và **Check Public IP / CGNAT** (đối chiếu WAN IP của router với Public IP).
- **Download Config Backup (`.tar.gz`):** Nút tải trực tiếp file nén sao lưu `/etc/config` và `/data/xmir_custom` về máy tính qua endpoint `/web/custom/backup`.
- **Wake-on-LAN:** Dùng nút **Wake** trong bảng **LAN Devices** hoặc **Wake by MAC** để gửi gói UDP Magic Packet bằng `nixio`. Xem mục 8.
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

### Gỡ gói ngôn ngữ và Custom Panel
- Chạy `run.bat` / `run.sh` → chọn **`8`** → **`5 - Uninstall EN/RU languages`**, sau đó chọn **`9 - Reboot device`**.
- Chỉ dọn dữ liệu tại `/data/xmir_custom/` sau khi gỡ thành công và xác nhận các dịch vụ đã trở về trạng thái mong muốn. Thư mục này chứa cả bản lưu để hoàn tác và lịch sử lưu lượng.

## 5. Cấu hình giảm kết nối nền và hoàn tác

Trên CR8806 ROM `6.2.33`, **Apply Recommended Optimization** tắt ba agent nhà mạng (CuInformLoad, wolink, elink), Plugin Center, Mobile Game Accel và OTA tự động. Cấu hình chặn bốn tên miền telemetry nêu ở mục 3.3 qua DNS của router. Công tắc telemetry hiện chỉ quản lý quy tắc DNS, giữ nguyên cơ chế bảo vệ URL và hook đồng bộ log của firmware. Thiết bị dùng DNS riêng có thể không chịu bộ lọc này.

- **Agent nhà mạng:** Tắt có thể ảnh hưởng đến cấp cấu hình hoặc hỗ trợ của nhà mạng. Panel tạm ẩn hook WAN của wolink để kết nối lại WAN không tự khởi động agent. Hoàn tác trả hook về chỗ cũ.
- **Plugin Center và Game Accel:** Tắt làm mất chức năng của plugin và tăng tốc trò chơi tương ứng. Bật lại cho phép các tác vụ nền chạy. Nếu Game Accel còn phiên hoạt động, panel báo chưa áp dụng mục này. Hãy để phiên kết thúc rồi thử lại.
- **OTA:** Tắt ngăn tải bản cập nhật tự động. Vào trang cập nhật để kiểm tra bản vá thủ công. Bật lại có thể cho phép tải firmware nền.
- **Xiaomi Home:** Kiểm tra xem trạng thái và gửi lệnh qua 4G/5G sau khi áp dụng và sau khi reboot. Giữ Smart Scene và MIoT nếu dùng tự động hóa hoặc ghép nối.
- **Tùy chọn riêng:** Telnet bật sẽ mở truy cập không mã hóa. Tắt PPPoE Relay có thể ngắt máy khách dùng relay. Tắt Smart Scene có thể làm ngừng lịch tự động hóa. Tắt MIoT Wi-Fi có thể ngắt thiết bị IoT. UPnP bật cho phép thiết bị LAN mở cổng vào. Tắt IGMP Proxy có thể ngắt IPTV. Tắt LED làm mất đèn báo lỗi. Tắt SSH làm mất đường phục hồi qua terminal, vì vậy hãy kiểm tra trước rằng bạn còn truy cập Web UI qua LAN.

Dùng **Restore Service Settings** để khôi phục cấu hình dịch vụ đã lưu trước lần sửa đầu tiên. Việc gỡ panel cũng thử khôi phục trước khi xóa backend. Khi hoàn tác lỗi, bản lưu được giữ lại để thử lại. Qua SSH có thể chạy:

```sh
/etc/crontabs/patches/custom_ui/custom_ctl.sh restore_services
```

Để chỉ hoàn tác bộ lọc telemetry, chạy lệnh trên với `restore_service telemetry` thay cho `restore_services`. Bản lưu nằm ở `/data/xmir_custom/service-backup`. Nếu bản cũ đã đổi cấu hình trước khi có bản lưu, mốc khôi phục là trạng thái ở lần sửa đầu tiên bằng bản mới. Nên giữ SSH hoặc Web UI qua Ethernet trong lần áp dụng đầu tiên. Đổi vùng Wi-Fi và các cờ tính năng có thể ảnh hưởng khả năng vào Web UI, nên kiểm tra từng tùy chọn qua kết nối có dây.

## 6. Nhật ký thay đổi và kiểm chứng

### 29/11/2026 — Gói giảm kết nối nền và hoàn tác

Mốc đối chiếu là tài liệu gốc ở commit `2329680` và ảnh firmware gốc ở commit `20df8b5`. Phạm vi kiểm tra là CR8806 ROM `6.2.33`, ISPVER `6.0.16`.

| Tệp | Thay đổi |
| :--- | :--- |
| [`custom_ctl.sh`](data/custom_ui/custom_ctl.sh) | Giới hạn cấu hình khuyến nghị ở năm nhóm trong mục 5. Lưu cấu hình dịch vụ trước lần đổi đầu tiên, đánh dấu các dòng cron do panel tạm tắt và quản lý hook WAN của wolink. Khi bỏ chặn telemetry, dọn cả tệp nguồn và bản sao đang dùng của dnsmasq. Trả tên mục cần kiểm tra nếu áp dụng hoặc hoàn tác thất bại. |
| [`custom.htm`](data/custom_ui/custom.htm) và [`custom.lua`](data/custom_ui/custom.lua) | Thêm nút **Restore Service Settings**, đưa Telnet và PPPoE Relay vào nhóm tùy chọn, bổ sung tác dụng và rủi ro của từng công tắc. |
| [`lang_uninstall.sh`](data/lang_uninstall.sh) và [`install_lang.py`](install_lang.py) | Thử hoàn tác cấu hình dịch vụ trước khi gỡ. Nếu bước này lỗi, giữ backend và bản lưu để thử lại. Trình cài đặt báo lỗi khi script trên router trả mã thoát khác 0. |

**Đã kiểm chứng ngoại tuyến.** Ảnh gốc khớp SHA-256. Kiểm tra cú pháp shell, JavaScript và Python đạt. Mô phỏng đạt các trường hợp một dịch vụ lỗi giữa chừng, áp dụng lặp lại, khôi phục OTA và cron, trả lại hook WAN, gỡ quy tắc telemetry khỏi cấu hình DNS đang dùng và hoàn tác lặp lại.

**Cần nghiệm thu trên CR8806 thật**

- [ ] Trước khi áp dụng, xác nhận có thể vào Web UI qua Ethernet và lưu trạng thái dịch vụ hiện tại để đối chiếu.
- [ ] Sau khi áp dụng, kiểm tra Xiaomi Home xem được trạng thái và gửi lệnh qua 4G/5G.
- [ ] Sau khi kết nối lại WAN và khởi động lại, xác nhận ba agent vẫn tắt, lịch OTA và Game Accel vẫn bị vô hiệu hóa, DNS thông thường vẫn hoạt động.
- [ ] Thử **Restore Service Settings** hoặc lệnh SSH ở mục 5. Đối chiếu cấu hình dịch vụ, cron, hook WAN và DNS với trạng thái trước khi áp dụng.
- [ ] Thử gỡ qua menu sau khi xác nhận hoàn tác thành công. Kiểm tra Xiaomi Home và đường quản trị LAN sau khi khởi động lại.

### 29/11/2026 — Tối ưu cho AdGuard DNS, bổ sung Watchdog, Chẩn đoán mạng & Sao lưu cấu hình

- Merge toàn bộ commit `8efb8cc` từ nhánh `review/cr8806-service-profile` vào `main`.
- Vá `do_set_dns()` trong `custom_ctl.sh`: dọn cả bản sao runtime trong `/tmp/dnsmasq.d/` (và `conf-dir` đang dùng) khi quay về `ISP Default`; bổ sung kiểm tra `[ -e "$WOLINK_HOOK" ]` vào `st_isp` trong `do_status()`.
- Bỏ **Adblock DNS Lite** (tiết kiệm RAM khi đã dùng AdGuard DNS); thêm nút **AdGuard (`94.140.14.14`)** vào Quick DNS Switcher.
- Bổ sung 3 tiện ích nhẹ mới: **WAN Watchdog (Auto-Reconnect)**, **Quick Network Diagnostics** (`Ping`, `Test DNS Block`, `Check Public IP / CGNAT`) và **Download Config Backup (`.tar.gz`)**.
- Cập nhật `lang_uninstall.sh` để xóa luôn lịch cron `watchdog_tick` khi gỡ cài đặt.

### 29/11/2026 — Vá 5 điểm P1/P2 & Tích hợp Google Sheets Cloud Dashboard (0 ghi NAND)

- **P1 Watchdog:** Nâng cấp lên 3 chế độ (`OFF` / `Monitor Only` / `Auto-Reconnect`), thêm khóa chống chạy đè (`/tmp/xmir_watchdog.lock`), bỏ qua ở chế độ AP/Mesh và khi WAN bị tắt thủ công, kết hợp phép thử **ICMP + HTTPS**, kiểm tra mã thoát `down/up` và cho phép 1 lần thử lại chỉ với `up` nếu `up` lỗi thay vì khóa 60 phút.
- **P1 Backup:** Dùng tệp tạm riêng với `umask 077`, kiểm tra mã thoát `tar`, stream theo khối 4KB, đặt `Cache-Control: no-store` và hiển thị cảnh báo tệp có chứa mật khẩu Wi-Fi/WAN.
- **P2 Diagnostics:** Trả trạng thái `[OK]`/`[FAIL]` theo mã thoát thật, phân biệt CGNAT (`100.64.0.0/10`) với Private IP (`10/8`, `172.16/12`, `192.168/16`), ghi rõ dùng `api.ipify.org`.
- **P2 DNS & Nâng cấp:** Dọn tệp Adblock Lite cũ trong `lang_install.sh`, kiểm tra mã thoát `dnsmasq restart` kèm kiểm tra mềm phân giải DNS.
- **Google Sheets Cloud Sync + HTML Dashboard:** Thêm đồng bộ 30 phút/lô (lấy mẫu 5 phút trên RAM, 48 request HTTPS/ngày, **không cần OAuth**, **0 ghi NAND cho lịch sử**) và cung cấp sẵn [`google_dashboard/Code.gs`](google_dashboard/Code.gs) + [`google_dashboard/Dashboard.html`](google_dashboard/Dashboard.html).

---

## 7. Hướng dẫn cài đặt Google Sheets + Apps Script HTML Dashboard (3 bước)

1. Tạo một file **Google Sheets** trống mới → chọn menu **Extensions → Apps Script**.
2. Dán nội dung [`google_dashboard/Code.gs`](google_dashboard/Code.gs) vào `Code.gs`. Bấm dấu `+` bên mục Files → chọn **HTML** → đặt tên `Dashboard` → dán nội dung [`google_dashboard/Dashboard.html`](google_dashboard/Dashboard.html).
   - Vào **Project Settings (biểu tượng bánh răng) → Script Properties**, thêm **2 thuộc tính bắt buộc, khác nhau, dài ≥ 8 ký tự và không bắt đầu bằng `CHANGE_ME`** *(cơ chế fail-closed sẽ từ chối cả `GET` và `POST` nếu chưa đặt đúng)*:
     - `INGEST_TOKEN`: mã bí mật dùng riêng cho router gửi số liệu.
     - `VIEW_TOKEN`: mã bí mật dùng riêng để mở trang Dashboard.
     - `TRAFFIC_TIME_ZONE` lưu múi giờ dùng để chia ngày và tháng. Khi khởi tạo bộ dữ liệu mới, mặc định dùng múi giờ của Sheet. Khi cập nhật bộ dữ liệu đã có lịch sử, mặc định giữ múi giờ Apps Script mà các bản trước `95a0de8` dùng. Nếu đã dùng một múi giờ khác để tổng hợp, đặt giá trị IANA đúng với lịch sử trước lần chạy đầu tiên (ví dụ `Asia/Ho_Chi_Minh`). Đổi múi giờ tổng hợp của bộ dữ liệu đang có cần xử lý lịch sử và mốc dọn cùng nhau.
   - *(Tùy chọn)* Vào mục **Triggers** (biểu tượng đồng hồ) → thêm trigger chạy hàm `pruneOldRawSamples` mỗi ngày lúc 03:00 để tự tổng hợp, chốt `LAST_PRUNED_DATE` trước rồi xóa theo dải dòng các mẫu thô quá 7 ngày.
3. Bấm **Deploy → New deployment → Web app**:
   - **Execute as:** `Me`
   - **Who has access:** `Anyone`
   - Bấm **Deploy** → copy URL dạng `https://script.google.com/macros/s/.../exec`.
4. Vào **Custom Panel** trên CR8806 → mục **Google Sheets Cloud Sync** → dán URL + nhập `INGEST_TOKEN` → bật công tắc → bấm **Save** → bấm **Push Now** để kiểm tra.
5. Mở Dashboard từ điện thoại hoặc máy tính bất kỳ lúc nào qua đường dẫn (dùng `VIEW_TOKEN` độc lập, có thể đổi bất cứ lúc nào không cần sửa router):
   ```text
   https://script.google.com/macros/s/.../exec?token=VIEW_TOKEN_CUA_BAN
   ```

### 29/11/2026 — Chốt 4 tiêu chí nghiệm thu (Idempotent Sheets, Split-phase Queue, Watchdog `ip route get` & Halted, DNS Rollback)

- **Sheets (`Code.gs` + `Dashboard.html`):** Lưu `INGEST_TOKEN`/`VIEW_TOKEN` độc lập trong Script Properties; tính lại tổng `DailySummary` từ `RawSamples` và `MonthlySummary` từ `DailySummary` trước khi trả `ok:true` + `acked_ids`/`late_ids`; quản lý mốc chốt liên tục `LAST_PRUNED_DATE`; Dashboard sắp xếp theo `ts`, chèn điểm `null` (`spanGaps: false`) khi khoảng cách `> 15 phút` hoặc đổi `boot_id`/giảm `uptime`, đếm riêng số lần reboot & khoảng thiếu mẫu.
- **Router Queue (`traffic_stat.sh`):** Khóa tách pha (chụp lô vào `INFLIGHT_FILE` dưới khóa → gửi HTTPS ngoài khóa → xóa đúng `acked_ids`/`late_ids` dưới khóa); giữ nguyên lô `INFLIGHT_FILE` khi timeout/lỗi; chỉ gộp theo ngày các mẫu chưa gửi trong `QUEUE_FILE` khi vượt 576 dòng; bỏ fallback `br-lan`; chặn ghi `FLASH_DB` ở cả `Save` và `Reset` trong chế độ Cloud + tách nút **Clear Queue** riêng.
- **Watchdog, Backup & DNS (`custom_ctl.sh`, `custom.lua`, `custom.htm`):** Xác minh đường đi qua `ip route get 1.1.1.1` khớp `l3_device` (không xác minh được thì chỉ theo dõi); chỉ gọi `up` nếu chính Watchdog đã hạ WAN; khóa trạng thái `halted` + nút **Clear Error** (không tự reconnect ngay); `mktemp` + loại `gsheet.conf` khỏi Backup; sao lưu & kiểm tra kết quả hoàn tác khi `dnsmasq` restart lỗi; nhãn DNS test trung lập.

### 29/11/2026 — Hoàn thiện nâng cấp Schema v3 2 pha, Token Fail-Closed, Thế hệ mẫu (`gen=3`), Dọn mẫu an toàn & 5 nhãn DNS

- **Token Fail-Closed (`Code.gs`):** Từ chối cả `doGet` và `doPost` nếu thiếu `INGEST_TOKEN` / `VIEW_TOKEN` trong Script Properties, còn tiền tố `CHANGE_ME`, ngắn hơn 8 ký tự hoặc hai token trùng nhau.
- **Nâng cấp Schema v1 (12 cột) & v2 (15 cột) → v3 (16 cột) an toàn 2 pha (`MIGRATION_STATE`):** Tạo tab tạm, kiểm chứng số dòng / tập `sample_id` / tổng byte UP & DOWN, lưu `src_id`/`tmp_id`/`pending_baselines`/`pending_last_pruned`/`pending_verified_days` và phục hồi chính xác dù bị ngắt ở pha `copying`, giữa hai lệnh đổi tên hay trước khi xóa trạng thái.
- **Phân loại ngày theo mốc 7 ngày toán học & Mã thế hệ mẫu (`gen=3`):** Chỉ tự tính lại từ mẫu thô cho ngày có đầu ngày `> migrationTs - 7×86400` và thỏa đồng thời `raw_rx >= daily_rx`, `raw_tx >= daily_tx`. Các ngày còn lại giữ `BASELINE_DAYS` + gắn cờ đối soát trên Dashboard; trên ngày baseline chỉ cộng mẫu mới mang `gen >= 3`, còn mẫu cũ chưa xác minh (kể cả đồng hồ chạy nhanh) được lưu lọc trùng vào tab `UnverifiedSamples` và trả `unverified_ids` sau khi `flush()`.
- **Dọn mẫu re-entrant & Gộp hàng đợi 15 cột:** `pruneOldRawSamples()` chốt `LAST_PRUNED_DATE` sau `flush()` trước khi xóa các dải dòng từ dưới lên. Sửa `compact_queue_locked()` giữ đủ 15 cột TSV (`wan_ip`, `iface`, `compacted=1`, `gen`) và bỏ điểm `compacted=1` khỏi biểu đồ phần cứng trên Dashboard.
- **Watchdog 2 IP tĩnh & 5 nhãn DNS:** Đối chiếu `ip route get` cho cả `1.1.1.1` và `94.140.14.14`; phân tích phần câu trả lời sau `Name:` với 5 nhãn trung lập (`RESOLVED`, `ZERO-IP`, `MIXED`, `NXDOMAIN`, `DNS ERROR / UNKNOWN`).


## 8. Quản lý thiết bị LAN và cảnh báo thiết bị mới

Bảng **LAN Devices** gộp DHCP lease với ARP hoàn chỉnh trên giao diện LAN. Thiết bị IP tĩnh xuất hiện sau khi router đã thấy lưu lượng của thiết bị. Trạng thái **Active** dựa trên mục IPv4 `REACHABLE` trong bảng láng giềng của LAN. **Seen recently** cho biết thiết bị còn trong bộ nhớ đệm. Việc thiếu trạng thái **Active** không xác nhận thiết bị đã tắt.

- Tên hiển thị ưu tiên **alias của Custom Panel → tên tùy chỉnh từ danh sách Xiaomi → DHCP hostname → hãng từ OUI**. Với MAC quản trị cục bộ, panel hiện **Private / Local MAC** và bỏ tra hãng. Trường hợp không có tên hoặc hãng sẽ hiện **Unknown device**.
- **Rename** lưu alias theo MAC. Để trống khi đổi tên sẽ xóa alias và dùng lại tên từ các nguồn phía dưới.
- **NEW** hiện khi một MAC đang hoạt động chưa được tin cậy. Dùng **Trust** cho một thiết bị hoặc xem trước danh sách bằng **Trust All Current** rồi xác nhận. Thiết bị đã rời trạng thái **Active** sau khi xem trước sẽ khiến thao tác hàng loạt yêu cầu chọn lại. Điện thoại đổi Private MAC có thể xuất hiện như thiết bị mới.
- **Wake** và **Wake by MAC** giữ chức năng Wake-on-LAN. Cảnh báo và thao tác **Trust** phục vụ nhận diện trên bảng.

Bảng chỉ đọc các nguồn trạng thái sẵn có, không quét chủ động. Tệp hãng trích từ ROM nằm trong RAM. Alias và danh sách tin cậy được lưu trong `/data/xmir_custom/aliases.conf` và `/data/xmir_custom/trusted_macs.conf` khi người dùng thay đổi giá trị. Hai tệp giữ qua reboot và nằm trong bản sao cấu hình.

**Nghiệm thu trên CR8806 thật:** kiểm tra tên Xiaomi, thiết bị IP tĩnh, điện thoại dùng Private MAC, luồng xem trước và xác nhận **Trust All Current**, giữ alias/trust sau reboot và Wake-on-LAN trên một thiết bị có hỗ trợ.

## 9. Wi-Fi Channel Advisor

Chọn giao diện trong **Wi-Fi Channel Advisor** và bấm **Scan Wi-Fi Channels**. Panel chỉ quét sau khi xác nhận, hiển thị kênh hiện tại và gợi ý dựa trên kênh mà driver cho phép, độ rộng kênh và tín hiệu các mạng lân cận. Khi dữ liệu độ rộng thiếu, kết quả được đánh dấu là ước lượng. Với 5 GHz, kênh không DFS được ưu tiên nếu cả nhóm kênh phù hợp đều được phép. Gợi ý không tự đổi cấu hình Wi-Fi.

**Nghiệm thu trên CR8806 thật:** đo mất gói và độ trễ trong lúc quét khi radio đang phục vụ thiết bị, xác nhận các kênh và nhóm kênh hợp lệ theo vùng, rồi thử quét thất bại để kiểm tra thông báo và khả năng quét lại.

## 10. Dashboard mạng và nâng cấp RawSamples v4

Khi bật Google Sheets Sync, router lấy mẫu mỗi 5 phút và giữ lịch gửi lô 30 phút. Bản dashboard có thêm tốc độ liên kết WAN, ping và số thiết bị theo kiểu kết nối. Dữ liệu lịch sử Cloud vẫn được xếp hàng trong RAM trước khi gửi.

| Trường | Nguồn và cách đọc |
| --- | --- |
| `wan_speed` | `swconfig dev switch1 port … get link` theo `misc.sw_reg.sw_wan_port` của ROM gốc, rồi dùng `ethtool` trên giao diện WAN tĩnh khi dữ liệu switch không đủ, kể cả khi PPPoE chạy bên trên. Hiện Mbps khi driver báo tốc độ, **Down** khi báo mất link và **Unknown** nếu không xác định được thiết bị hoặc tốc độ. WAN chuyển cổng động cần xác minh ánh xạ cổng riêng trên router. |
| `ping_ms` | Thử một gói tới `1.1.1.1`, rồi `94.140.14.14` nếu lượt đầu thất bại. Khi thiếu kết quả, biểu đồ chừa khoảng trống. |
| `clients_band` | Đếm theo MAC từ danh sách liên kết Wi-Fi và láng giềng LAN. Mục có dây cần đối chiếu bảng bridge với cổng Ethernet LAN cấu hình. MAC có bằng chứng mâu thuẫn hoặc chưa xác minh được kiểu kết nối được tính vào **Unknown**. |

Cập nhật cả `Code.gs` và `Dashboard.html` trong bản triển khai Apps Script. Sheet v4 thêm ba cột cuối vào `RawSamples`. Khi chuyển từ v3, tab cũ được giữ làm backup, còn các trường gốc, `post_mig`, baseline, mốc dọn và `UnverifiedSamples` được giữ. Router cũ vẫn gửi được vào Sheet v4 với ba trường mới để trống. Hàng đợi 15 cột được bổ sung ba trường trống mà giữ nguyên ID và số byte. Dòng gộp chỉ dùng cho tổng lưu lượng.

**Nghiệm thu trên CR8806 thật:** đối chiếu Mbps với một đầu cắm 100 Mbps và một đầu cắm 1 Gbps, kiểm tra mất link, thử ping hết thời gian chờ, rồi đối chiếu phân loại một máy có dây và hai thiết bị ở hai băng tần Wi-Fi. Trên bản sao Google Sheet, đối chiếu tổng UP/DOWN và cờ baseline trước và sau nâng cấp, rồi gửi lại một lô cũ.

## 11. Pause / Resume Internet theo thiết bị

Trong **LAN Devices**, **Pause Internet** áp dụng quy tắc từ LAN ra WAN cho MAC đã chọn trên cả IPv4 và IPv6. Router xác minh MAC của phiên quản trị từ địa chỉ kết nối và bảng láng giềng LAN. Nút Pause bị vô hiệu hóa cho phiên chưa xác minh được, cho chính thiết bị đang quản trị và cho cấu hình ngoài chế độ router được hỗ trợ. **Resume** vẫn khả dụng cho thiết bị đã lưu kể cả khi nó ngắt kết nối. Khi thiếu đường chuyển tiếp IPv6 hoặc đổi chế độ router, panel dọn các quy tắc Pause đang chạy trước khi lưu thay đổi Resume. Các mục Pause còn lại sẽ được áp lại khi firewall xác nhận đủ hai đường chuyển tiếp. Khi firewall reload gặp khóa bận, yêu cầu được giữ trong RAM. Panel thử lại trong nền và dùng lượt cron thống kê kế tiếp làm dự phòng. **Pause pending** cho biết đang chờ áp lại, còn **Pause applied** cho biết hai họ quy tắc đã được xác nhận ở lần áp dụng gần nhất.

Helper dò tùy chọn chờ khóa của từng công cụ xtables, dùng khóa `flock` trong RAM và kiểm tra điểm gắn quy tắc trong các chain fw3 đang chạy trước khi lưu `/data/xmir_custom/paused_macs.conf`. Lỗi ở một họ địa chỉ kích hoạt hoàn tác. Khi lưu lần đầu, panel đăng ký một firewall include để áp lại danh sách sau khi nạp lại firewall. Trình gỡ panel dọn các quy tắc của tính năng, include và danh sách Pause. Nếu dọn thất bại, trình gỡ dừng để giữ đường phục hồi.

**Luồng đã được tăng tốc NSS/ECM có thể tiếp tục.** Nút Pause áp dụng quy tắc cho kết nối WAN mới. Nếu cần khôi phục toàn bộ thiết bị đang Pause từ phiên SSH nội bộ, chạy lệnh dọn riêng của tính năng:

```sh
/etc/crontabs/patches/custom_ui/pause_firewall.sh uninstall
```

**Nghiệm thu trên CR8806 thật:** thử từ phiên quản trị IPv4 và IPv6, kiểm tra chặn WAN và giữ truy cập LAN trên thiết bị đích, xác nhận thiết bị khác vẫn dùng mạng, đo tác động lên video đang chạy, rồi thử firewall reload, reboot, Resume và gỡ panel. Mô phỏng ngoại tuyến đã bao phủ lỗi áp dụng IPv6, hai dạng tùy chọn `-w` và trường hợp công cụ thiếu tùy chọn này, WAN wildcard, Resume khi mất đường IPv6, quản trị IPv6 link-local có zone và tiến trình giữ khóa bị ngắt.

### Checklist tương thích ROM CR8806 6.2.33

- Khi dùng `nixio.fs.mkdir` hoặc `nixio.fs.chmod`, truyền chuỗi octal như `"0700"` và `"0600"`. Kiểm tra cả thư mục dữ liệu, tệp tạm và khóa. Áp dụng cùng quy tắc khi cập nhật nhánh Pause / Resume.
- Đối chiếu công cụ với binary thực tế trong ROM. BusyBox v1.25.1 dùng `timeout -t SECONDS ...`. Trước khi sửa Pause / Resume, kiểm tra trực tiếp cờ và khả năng của `iptables`, `ip6tables`, `conntrack` và cơ chế ECM trên router.
- Mô phỏng Google Sheets với ô ngày trả về `Date` và chuỗi số như `42.0` trả về `Number`. Xác nhận `sample_id`, `post_mig`, UP/DOWN và ngày vẫn đúng. Chạy ca so sánh chuẩn hóa bằng `node --test google_dashboard/test/migration-coercion.test.js`.
- Kiểm tra phân nhóm thiết bị với `REACHABLE`, `DELAY`, `PROBE` và `STALE`. Chỉ tính hàng xóm `STALE` nếu MAC vẫn có trong bảng bridge. Kiểm tra khóa quét quá 60 giây được thu hồi và khóa mới vẫn chặn quét đồng thời.

## 12. Tóm tắt thay đổi trên firmware & Checklist kiểm tra nhanh

| Nhóm | Tệp trên router | Thay đổi chính |
| :--- | :--- | :--- |
| **LAN Devices** | `custom.lua`, `custom.htm` | Gộp DHCP + ARP + IPv4 `REACHABLE`, nhãn `NEW`/Alias/Trust, OUI từ ROM, Wake-on-LAN. |
| **Wi-Fi Advisor** | `custom.lua`, `custom.htm` | Quét `iwinfo` theo xác nhận, khóa quét thu hồi sau 60s, ưu tiên kênh 5 GHz không DFS. |
| **Network Metrics & v4** | `traffic_stat.sh`, `Code.gs`, `Dashboard.html` | Thêm `wan_speed` (`swconfig switch1` → `ethtool`), `ping_ms`, `clients_band`; Schema v4, giữ `TRAFFIC_TIME_ZONE`, sửa tổng theo ngày gốc khi retry. |
| **Device Pause / Resume** | `pause_firewall.sh`, `custom.lua`, `custom.htm`, `custom_ctl.sh`, `traffic_stat.sh`, `lang_uninstall.sh` | Chặn `LAN → WAN` theo MAC (`XMIR_DEV_PAUSE`, IPv4+IPv6), bảo vệ phiên quản trị, dò `-w` tự động, `flock -n`, hoàn tác khi lỗi, thử lại nền (`PENDING`/`APPLYING`/`VERIFIED`) + cron dự phòng, dọn sạch khi gỡ panel. |

**Checklist kiểm tra nhanh trên CR8806 thật:**
1. **Sau cài đặt:** Mở `Custom Panel` qua IPv4/IPv6; xác nhận bảng `LAN Devices`, `Trust`/`Rename`/`Wake`, quét `Wi-Fi Channel Advisor` không làm treo giao diện.
2. **Chỉ số mạng & Sheets:** Kiểm tra `wan_speed` (đúng 100/1000 Mbps hoặc `down`), `ping_ms`, `clients_band`, và đối chiếu bản sao Sheet sau khi nâng cấp v3 → v4 + `Push Now`.
3. **Pause / Resume:** Thử Pause 1 máy (không phải máy đang quản trị) → xác nhận mất WAN mới, còn LAN, máy khác bình thường; thử `fw3 reload`, reboot, `Resume` (kể cả khi tắt IPv6 WAN), rồi thử `Uninstall` qua menu.
4. **Khôi phục khẩn qua SSH (nếu cần):** `/etc/crontabs/patches/custom_ui/pause_firewall.sh uninstall`

