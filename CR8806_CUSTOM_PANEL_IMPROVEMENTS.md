# Đề xuất cải tiến Custom Panel cho Xiaomi CR8806

Mục tiêu là giúp người quản trị biết dịch vụ có thực sự hoạt động, phát hiện khi bảng điều khiển mất dữ liệu và kiểm tra sức khỏe router mà không tăng tải thường xuyên. Phạm vi nghiệm thu là CR8806 với ROM 6.2.33, BusyBox 1.25.1 và lớp LuCI trong RAM.

## Hiện trạng

- Người quản trị đã tắt `igmpproxy` và `smartcontroller`. Kiểm tra SSH sau đó không thấy hai tiến trình. Khi đo, RAM khả dụng khoảng 61 MiB trên tổng 179 MiB. Đây là ảnh chụp tức thời, chưa đủ để định lượng mức RAM tiết kiệm từ việc tắt dịch vụ.
- Các script của panel đang có quyền `0777`, còn `custom.htm` và `custom.lua` có quyền `0666`. Cron định kỳ chạy `traffic_stat.sh` với quyền root.
- `status` trả cờ tổng hợp cho dịch vụ. Ví dụ Telnet từng báo bật dù không có `telnetd` và không thấy cổng TCP 23 lắng nghe.
- Giao diện gọi `status` mỗi 6 giây. Backend đợi một giây để lấy hai mẫu CPU. Lỗi tự làm mới hiện có thể để lại dữ liệu cũ mà người dùng không biết. Hai lời gọi AJAX trên router đã được vá cục bộ với `global: false`.

## 1. Chuẩn hóa quyền tệp

- Trong [trình cài đặt](data/lang_install.sh), sau khi chuyển gói vào thư mục đích, đặt chủ sở hữu `root:root` cho thư mục và các tệp đã biết. Đặt thư mục và ba script `custom_ctl.sh`, `pause_firewall.sh`, `traffic_stat.sh` thành `0755`. Đặt `custom.lua` và `custom.htm` thành `0644`. Kiểm tra tệp bắt buộc trước khi kích hoạt cron và trả lỗi rõ nếu chuẩn hóa quyền thất bại.
- Trong [script dựng lớp RAM](data/lang_patch.sh), đặt quyền `0644` sau khi sao chép view và controller. Xác minh cả khi cập nhật từ bản cũ và khi khởi động lại. Đặt quyền khi cài hoặc dựng lớp RAM để cron không phải sửa mỗi lượt.
- Nghiệm thu bằng `ls -ld`, kiểm tra chủ sở hữu và quyền trên cả bản lưu lẫn bản LuCI, rồi xác nhận Custom Panel và cron 5 phút vẫn hoạt động sau cài mới, cập nhật và reboot.

## 2. Tách cấu hình dịch vụ khỏi trạng thái thực tế

- Trong [backend](data/custom_ui/custom_ctl.sh), giữ trường `services` hiện có. Bổ sung `service_details` theo từng mã dịch vụ với các trường riêng cho cấu hình khởi động, tiến trình và cổng lắng nghe. Dùng `null` hoặc trạng thái rõ ràng nếu phép đo không khả dụng hoặc khái niệm không áp dụng. Với OTA và tác vụ theo lịch, hiển thị lịch đang được bật thay cho trạng thái daemon.
- Dùng danh sách ánh xạ cố định từ mã dịch vụ đến init, UCI, cron, tiến trình và cổng đã xác minh trên ROM. Gộp thu thập danh sách tiến trình và socket thành tối đa một lần mỗi lượt cần chi tiết. Kiểm tra TCP 23 cho Telnet và cổng thực tế của Dropbear cho SSH. Chỉ hiển thị địa chỉ bind và cổng, vì việc tiếp cận từ WAN còn phụ thuộc firewall.
- Trong [giao diện](data/custom_ui/custom.htm), phân biệt “Bật khi khởi động”, “Đang chạy”, “Đang lắng nghe” và “Chưa xác định”. Sau thao tác, đọc lại trạng thái của dịch vụ và hiển thị riêng kết quả lưu cấu hình và trạng thái quan sát được. Cho các daemon khởi động chậm một lần kiểm tra lại có giới hạn.
- Nghiệm thu với Telnet cấu hình bật nhưng cổng đóng, OTA chỉ có cron, và hai dịch vụ đã tắt `igmpproxy` và `smartcontroller`. Có thể dùng mẫu trạng thái giả để thử ca Telnet. Trên router thật, xác nhận panel đọc đúng cấu hình đã lưu và không tự bật lại hai dịch vụ khi nâng cấp.

## 3. Làm mới có kiểm soát và hiện lỗi

- Giữ `global: false` ở hai lời gọi AJAX hiện có. Thay vòng lặp gọi `status` cố định bằng bộ hẹn giờ đặt sau khi yêu cầu trước hoàn thành. Khi có yêu cầu đang chạy, gộp yêu cầu Refresh thủ công thành tối đa một lượt tiếp theo. Giữ lần tải đầu khi mở panel.
- Tạm dừng tự gọi khi `document.hidden` và làm mới ngay khi tab hiện lại. Khi lỗi, giữ mẫu hợp lệ gần nhất, hiện giờ nhận mẫu và nhãn “Dữ liệu cũ”. Có thể tăng khoảng chờ từ 6 lên tối đa 30 giây khi lỗi liên tiếp và đặt lại sau lần thành công. Giữ thông báo lỗi cho Refresh thủ công.
- Nghiệm thu với mạng chậm, mất mạng, phiên hết hạn và chuyển tab. Xác nhận chỉ có một yêu cầu `status` đang chạy, dữ liệu cũ được gắn nhãn, tab ẩn dừng polling và giao diện tự cập nhật lại sau khi kết nối trở lại. Theo dõi số yêu cầu và thời gian phản hồi trước khi cân nhắc thay đổi cách lấy mẫu CPU.

## 4. Thêm mục sức khỏe router

- Thêm tác vụ chỉ đọc qua [API LuCI](data/custom_ui/custom.lua) dùng cùng phiên xác thực với Custom Panel. Trả `MemAvailable`, nguồn của giá trị ước tính nếu ROM thiếu trường này, `SUnreclaim`, số kết nối conntrack hiện tại và giới hạn. Trường không có trên ROM hiển thị “Không có dữ liệu”.
- Chỉ khi người dùng mở mục hoặc bấm cập nhật, lấy tối đa 10 tiến trình theo RSS từ `/proc/[pid]/status`. Hiển thị tên, PID và RSS. RSS có thể tính trùng trang dùng chung. Dùng tên tiến trình thay cho toàn bộ dòng lệnh để tránh lộ thông tin cấu hình.
- Trong [script thống kê](data/custom_ui/traffic_stat.sh), ghi dấu thời gian một lượt thu thập thành công vào tệp RAM bằng đổi tên nguyên tử. Hiển thị “Lần thu thập gần nhất” và đánh dấu trễ sau hơn hai chu kỳ cron. Đọc API không ghi Flash. Một lần đẩy Google Sheets không được dùng thay mốc thu thập.
- Nghiệm thu bằng đối chiếu với `/proc/meminfo`, `/proc/[pid]/status` và `nf_conntrack_count` trên cùng thời điểm. Kiểm tra lúc vừa reboot, khi cron bị trễ và khi trường kernel không tồn tại. Xác nhận tác vụ chi tiết không chạy trong mỗi lượt polling hệ thống.

## Triển khai và hoàn tác

Chia thành các PR theo bốn mục để dễ xem xét và hoàn tác độc lập. Ưu tiên quyền tệp, sau đó trạng thái dịch vụ và làm mới. Dùng bộ cài hiện có để áp dụng trên CR8806 thử nghiệm. Sau mỗi bước, kiểm tra đăng nhập LuCI, SSH, DNS, Wi-Fi, cron và trạng thái hai dịch vụ đã tắt. Để hoàn tác, cài lại gói từ commit đã xác nhận hoạt động rồi kiểm tra lại cấu hình dịch vụ. Giữ bản vá AJAX cục bộ trong gói hoàn tác nếu bản đó chưa chứa nó.

Nếu cần củng cố SSH, thực hiện thành công việc vận hành riêng. Thêm khóa công khai, xác nhận đăng nhập bằng khóa trong phiên thứ hai, sau đó mới đổi chính sách mật khẩu. Thử từ mạng quản trị và kiểm tra truy cập từ các zone WAN và khách theo cấu hình mong muốn. Tránh gộp thay đổi SSH vào đợt nâng cấp Custom Panel.
