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

Các ca ASSET dùng bản sao hồ sơ Wolvesville.Studio.json và PNG trong Resources, dựng thành màn hình giả lập tại tọa độ gốc. Chúng chạy riêng vì phụ thuộc vào hồ sơ cục bộ hiện có.

    dotnet run --project tests/DesktopBaseline --no-build -- --asset-fixtures-only
    dotnet run --project tests/DesktopBaseline --no-build -- ASSET

Hai ca ASSET-END kiểm tra cả trường hợp có và thiếu ảnh tiêu đề kết quả. ASSET-WOLF và ASSET-COUPLE kiểm tra dòng chat thực nhận sau Enter. ASSET-ROLE-CARD kiểm tra tín hiệu thẻ vai xuất hiện trước đồng hồ trận và nhóm Sói khi thẻ đã đóng. ASSET-VOTE kiểm tra bấm ô có tay xám, phát hiện tay hồng và giữ dừng kể cả khi dấu hồng biến mất. ASSET-VOTE-HAND che chữ số trên hình. Có thể đặt biến môi trường WOLVESVILLE_TEST_VOTE_IMAGE tới ảnh fixture 1917 × 1140 có thanh tiêu đề để chạy thêm ASSET-VOTE-SCREENSHOT. Ca đó chỉ dùng các vùng handvote* từ ảnh. Hồ sơ phải đã chuyển sang hand-icon bằng scripts/Enable-HandIconVoting.ps1.

TX-03-modes kiểm tra Always, Until, Once, nhóm AND/OR và vòng reset giữa hai trận. TX-04-timer đối chiếu payload khi số giây thay đổi, khi OCR mất chữ và khi pha xuất hiện lại. PIPE-02-watchdog giữ tiến trình host và pipe tồn tại nhưng dừng trả lời heartbeat. Chạy ca này riêng với đối số PIPE-02-watchdog. CAP-02-plain xác minh vùng nền trơn cùng màu không bị nhận nhầm thành nút ở 75%.

IDE-01-preview kiểm vùng và màu pixel trả về qua pipe. Quét thử xác nhận khớp trước khi fixture ghi nhận thao tác. Lần gửi thử với execute mới được phép bấm. TX-03-modes cũng đối chiếu luật chờ với tên tín hiệu còn thiếu.

AUTHOR-01-roundtrip mở các trang và trình chỉnh sửa qua Named Pipe. Ca này nạp hồ sơ cũ studio-compat-1, lưu bước và nhánh chương trình, sau đó đối chiếu cây biểu thức cùng ảnh mẫu sau vòng xuất/nhập ZIP. Ca thử cũng xác minh các trường của phản hồi, ID khi đổi thứ tự và yêu cầu Start bị từ chối khi revision trên đĩa đã thay đổi.

LEGACY-01 mở một hồ sơ thử chỉ có INI, kiểm bước và tần số quét đã chuyển sang JSON rồi sửa INI cũ để xác nhận lần khởi động sau chỉ dùng JSON.

    dotnet run --project tests/DesktopBaseline --no-build -- AUTHOR-01-roundtrip
    dotnet run --project tests/DesktopBaseline --no-build -- LEGACY-01

REPORT-QUEUE dùng một máy chủ HTTP tại địa chỉ loopback. Ca thử kiểm multipart, Retry-After, khởi động lại hàng đợi, chống gửi trùng, xác nhận không chắc chắn và thời hạn lưu ảnh 24 giờ. Ca lỗi DNS xác nhận cả hàng đợi ngừng thử gửi trong thời gian chờ và gửi tiếp khi kết nối phục hồi. REPORT-01-match và REPORT-02-mid-match dùng cửa sổ giả lập bị che. Bộ thử kiểm PNG trước Continue, vai thay đổi và mốc thời gian thiếu khi vào giữa trận. REPORT-01-match giữ yêu cầu gửi ở trạng thái đang chờ và xác nhận worker vẫn bấm Play again, OK và nhận diện pha trận tiếp theo.

REPORT-QUEUE cũng kiểm tin tổng quan dạng chữ, khoảng gửi mặc định, thời gian tạm ngưng, đổi khoảng trong phiên và phục hồi phiên gián đoạn. Hai ca desktop nhận diện Victory và Defeat từ vùng tiêu đề trên ảnh trước Continue và kiểm kết quả có cùng mã với lượt vào trận.

    dotnet run --project tests/DesktopBaseline --no-build -- REPORT-QUEUE
    dotnet run --project tests/DesktopBaseline --no-build -- REPORT-01-match
    dotnet run --project tests/DesktopBaseline --no-build -- REPORT-02-mid-match
