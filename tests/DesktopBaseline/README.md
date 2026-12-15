# Bộ kiểm thử hồi quy Wolvesville Studio

Bộ kiểm thử dùng cửa sổ WinForms giả lập và các lớp kết nối, adapter, chuyển đổi kịch bản của Studio. Worker là AutoHotkey v2 của dự án. Mỗi lượt tạo hồ sơ và PNG riêng trong thư mục tạm rồi đối chiếu thao tác ghi tại cửa sổ giả lập với sự kiện của worker. Chạy trên phiên Windows có desktop tương tác, với .NET 10 và AutoHotkey v2.

    dotnet build tests/DesktopBaseline/DesktopBaseline.csproj --nologo
    dotnet run --project tests/DesktopBaseline --no-build -- --fixtures-only
    dotnet run --project tests/DesktopBaseline --no-build
    dotnet run --project tests/DesktopBaseline --no-build -- TX-01

Tham số ca cho phép chạy một ca hoặc nhóm ca. Chẳng hạn, LP-01 chạy năm vị trí bắt đầu khác nhau. Chế độ --fixtures-only chỉ tạo ảnh và thử chuyển đổi hồ sơ qua lớp lưu trữ của Studio. Thực thi với cửa sổ và worker cần quyền khởi chạy tiến trình Windows từ terminal hiện tại. Có thể chỉ rõ bản AutoHotkey bằng biến môi trường WOLVESVILLE_AHK.

Chạy tuần tự trong desktop tương tác. Các ca chạy thường cần cửa sổ giả lập ở tiền cảnh trong vài giây. Các ca chạy nền tự tạo một cửa sổ đen để che fixture. Ca PIPE-01-crash chỉ đóng đột ngột tiến trình host kiểm thử, rồi đo thời gian thoát của đúng PID worker do host đó tạo.

Kết quả PASS, FAIL và BLOCKED xuất ra terminal. Lượt có lỗi trả mã thoát 1. Dòng Artifacts cho biết thư mục lưu hồ sơ, ảnh mẫu và trace.jsonl theo từng ca, chứa thời gian tương đối, thao tác thật của fixture, yêu cầu điều khiển và sự kiện pipe nhận được. Báo cáo của ca đóng đột ngột có thêm result.json.

Bộ này kiểm tra đường lưu/nạp hồ sơ, điều khiển và nhận sự kiện dùng chung với WPF. Các nút và cách trình bày của giao diện WPF vẫn cần bài kiểm thử trực tiếp ở Bước 4. Hình dùng trong các ca là mẫu vẽ tổng hợp. Độ chính xác trên ảnh chụp game thực tế cần được xác nhận riêng.
