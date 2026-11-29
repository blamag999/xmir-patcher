# Cải tiến Custom Panel cho CR8806

## Prompt giao việc

> Trong blamag999/xmir-patcher, triển khai 4 mục trong CR8806_CUSTOM_PANEL_IMPROVEMENTS.md trên nhánh docs/cr8806-custom-panel-improvements. Chỉ mở phần spec và đoạn mã cần cho từng mục. Giữ tương thích CR8806 và trạng thái tắt igmpproxy/smartcontroller. Kiểm tra theo từng tiêu chí. Báo tối đa 5 dòng về thay đổi, kiểm tra và phần chưa xác minh, kèm link commit/PR nếu có.

## Cách làm

Mở từng mục và các đoạn mã liên quan. Dùng `rg -n` để tìm điểm sửa, giới hạn log ở kết quả và lỗi cần xử lý. Tái sử dụng mã hiện có, giữ diff trong phạm vi và tránh chép lại đặc tả trong báo cáo. Môi trường nghiệm thu là ROM 6.2.33, BusyBox 1.25.1 và LuCI trong RAM.

### 1. Quyền tệp

- Trong [lang_install.sh](data/lang_install.sh), đặt thư mục và tệp thuộc `root:root`. Đặt thư mục và ba script thành `0755`, tệp HTML và Lua thành `0644`. Kiểm tra các tệp bắt buộc và báo lỗi quyền trước khi đăng ký cron. Trong [lang_patch.sh](data/lang_patch.sh), áp quyền `0644` cho view và controller sau khi chép vào RAM.
- **Đạt khi** cài mới, nâng cấp và reboot đều cho quyền đúng. Panel và cron 5 phút vẫn chạy.

### 2. Trạng thái dịch vụ

- Trong [custom_ctl.sh](data/custom_ui/custom_ctl.sh), giữ `services` và thêm `service_details`. Tách cấu hình khởi động, tiến trình, địa chỉ/cổng bind và lịch cron. Dùng ánh xạ cố định, gom phép đọc tiến trình/socket và biểu diễn trường chưa xác định bằng `null`.
- Trong [custom.htm](data/custom_ui/custom.htm), hiển thị từng trạng thái, đọc lại sau thao tác và cho daemon khởi động chậm một lần kiểm tra lại. Hiển thị địa chỉ bind như thông tin cục bộ.
- **Đạt khi** phân biệt Telnet được cấu hình nhưng TCP 23 đóng, OTA chỉ có cron và `igmpproxy`/`smartcontroller` đã tắt. Xác nhận hai cấu hình tắt được giữ sau nâng cấp và reboot.

### 3. Làm mới

- Trong [custom.htm](data/custom_ui/custom.htm), đưa bản vá `global: false` của hai lệnh AJAX vào repo. Gọi `status` khi mở panel, rồi lên lịch lượt kế tiếp sau khi lượt hiện tại kết thúc. Gộp Refresh chờ thành tối đa một lượt. Tạm dừng polling khi tab ẩn và tải ngay khi quay lại.
- Khi lỗi, giữ mẫu hợp lệ, hiện giờ cập nhật và nhãn “Dữ liệu cũ”. Tăng khoảng chờ từ 6 giây lên tối đa 30 giây nếu lỗi lặp lại. Refresh thủ công vẫn báo lỗi.
- **Đạt khi** mạng chậm chỉ có một yêu cầu `status` đang chạy. Mất mạng hoặc hết phiên làm hiện nhãn dữ liệu cũ. Tab ẩn ngừng polling và kết nối phục hồi thì panel tự cập nhật.

### 4. Sức khỏe router

- Thêm tác vụ chỉ đọc qua [custom.lua](data/custom_ui/custom.lua) với xác thực LuCI hiện có. Hiển thị RAM khả dụng (ghi nguồn nếu ước tính), `SUnreclaim`, conntrack hiện tại/giới hạn và tối đa 10 tiến trình theo RSS. Chỉ thu thập chi tiết lúc mở mục hoặc bấm cập nhật. Trả tên, PID và RSS. Trường thiếu hiển thị “Không có dữ liệu”.
- Trong [traffic_stat.sh](data/custom_ui/traffic_stat.sh), cập nhật mốc thu thập thành công bằng đổi tên tệp nguyên tử trong RAM. Báo trễ sau hơn hai chu kỳ cron. Mốc thu thập độc lập với lần đẩy Google Sheets.
- **Đạt khi** số liệu khớp `/proc`, mục cron xử lý đúng lúc vừa reboot hoặc bị trễ, và API chi tiết không chạy theo polling thường kỳ hay ghi Flash.

## Triển khai

Ưu tiên mục 1 → 4. Kiểm tra LuCI, SSH, DNS, Wi-Fi và cron trên CR8806 thử nghiệm. Giữ gói từ commit tốt để hoàn tác, gồm bản vá AJAX đang dùng. Nếu cần đổi SSH sang xác thực khóa, xử lý riêng và xác nhận đăng nhập bằng khóa trong phiên thứ hai trước khi tắt mật khẩu.
