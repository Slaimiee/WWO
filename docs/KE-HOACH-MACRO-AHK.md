# Kế hoạch phát triển Wolvesville Studio

Ngày 15/12/2026 · Đã kiểm thử Bước 1–5

## Hiện trạng

| Phần | Đã có trong mã | Cần xác nhận hoặc hoàn thiện |
| --- | --- | --- |
| Studio WPF | Ba tab chính, khóa cửa sổ, thư viện vùng và biến thể ảnh, hồ sơ ZIP, ghi hình và trích xuất, trình ghép khối, biểu thức, chạy thử và giám sát. | Kiểm thử lại các thao tác chỉnh sửa, vòng lưu và nạp, cùng trải nghiệm xem tiến độ ở cửa sổ nhỏ. |
| Điều phối AHK v2 | `wolvesville.ahk` điều phối `setup`, `rules`, `transmit`, `program` và `actions`. Có nhánh phục hồi luồng, ưu tiên đầu ra trận và xếp hàng công việc trong trận. | Kiểm tra lúc mở giữa luồng, tự chuyển màn hình và khi OCR chậm. Chạy thử riêng và chạy thật cần cùng cách giải thích điều kiện nhận, đồng thời có chế độ xem trước riêng. |
| Nhận diện | `ScreenBitmap`, nhận diện PNG và biến thể, lấy màu pixel, OCR, timer và nhận diện phiếu. Có đường chụp nền qua `PrintWindow` và chụp hiện qua `BitBlt`. | Đo độ trễ và độ chính xác ở các kích thước client, khi bị che, đổi DPI và với ảnh cũ. Đối chiếu mẫu số ở bảng gỗ với số phiếu trên icon bàn tay trước khi điều chỉnh luật đọc phiếu. |
| Giao tiếp | `PipeServerManager.cs` và `StudioBridge.ahk` dùng Named Pipe, JSON Lines, đồng bộ cấu hình theo revision, heartbeat và sự kiện giám sát. WPF có Windows Job Object để quản lý tiến trình con. | `GET_AUTHORING_VIEW` và `EDIT_AUTHORING_ITEM` vẫn trao đổi `sections` dạng hàng. `ProgramWorkspace`, `BlockWorkspace` và `RunMonitor` còn gắn vào `MainWindow` qua partial class. |
| Dữ liệu | Có schema riêng cho lưu trữ Studio, kịch bản runtime và thông điệp pipe. Hồ sơ có JSON, thư viện `Resources` và biến thể. | Kiểm tra tương thích hồ sơ cũ, tính toàn vẹn tham chiếu đổi tên/xóa, và phân vai sở hữu dữ liệu giữa hai tiến trình. |

Build `dotnet build Studio/WolvesvilleStudio.csproj --no-restore --nologo -o Studio/bin/AuditCheck` thành công với 0 cảnh báo và 0 lỗi. AutoHotkey v2 báo `Illegal System DLL Relocation` trong sandbox, nhưng khởi chạy được ở phiên Windows ngoài sandbox. Bước 1 đo trên cửa sổ giả lập. Kiểm thử với game trực tiếp vẫn đang chờ. Cây làm việc có các thay đổi AHK, WPF và ảnh mẫu từ trước khi rà soát.

## Các bước theo ưu tiên

### Step 1 — P0 · Kiểm thử hồi quy bằng cửa sổ giả lập

Tạo bộ kiểm thử cục bộ và tách dữ liệu thử khỏi hồ sơ đang dùng. Dùng ảnh hoặc nút tương đương Play, Custom, Create, Start, Continue, Play again và OK. Ghi lại độ trễ quét, nhận diện, chuyển pha và dừng trong chế độ thường lẫn nền. Lưu kết quả trước khi chỉnh scheduler.

- Chạy được ca khởi động giữa luồng, tự về phòng, đổi pha, kết thúc và dừng giữa lúc quét.
- Mỗi ca ghi thứ tự sự kiện, thao tác xác nhận và số đo độ trễ. Bộ dữ liệu kiểm thử không cần kết nối game hoặc Discord.
- Đưa các ca nhận vai, Voting và tiếp tục sau timer mất chữ vào baseline để bảo vệ các nhánh đã chạy tốt.

Ma trận chạy trên cửa sổ giả lập, với hồ sơ và ảnh thử riêng. Ghi kết quả hiện tại kể cả khi sai để Bước 2–3 có ca tái hiện cụ thể.

| Ca | Thiết lập và thao tác | Kết quả cần đối chiếu |
| --- | --- | --- |
| LP-01 | Khởi chạy lần lượt ở Play, màn hình cài phòng, Start và màn hình kết quả. | Mỗi lần tìm được bước hợp lệ tại màn hình hiện tại và không yêu cầu thực hiện bước đã qua. |
| LP-02 | Đưa thủ công từ màn hình kết quả về phòng, giữ tín hiệu End Game ở trạng thái cũ trong lượt đầu. | Studio tìm lại dấu hiệu phòng và không phát thao tác trên giao diện cũ. |
| LP-03 | Ẩn Start tạm thời trong lúc tải, sau đó khôi phục nút hoặc hiện giao diện trận. | Chỉ xác nhận trận ở nhánh có dấu hiệu in-game. |
| TX-01 | Bật và tắt tín hiệu Start trong khi nút Start vẫn hiện. Thay đổi Receive của nhóm cha và con. | Chỉ bước đủ điều kiện được thực hiện. Chạy thử ghi rõ Receive nào được dùng và lý do bị chặn. |
| GAME-01 | Phát lần lượt Discussion, Voting, mất OCR một lượt và Continue khi luật trong trận còn trong hàng đợi. | Phân biệt đúng pha, không phát hành động Discussion trong Voting, hủy việc còn chờ khi xác nhận kết quả. |
| GAME-02 | Đặt số trên icon bàn tay, bảng gỗ và nhãn người chơi ở các slot khác nhau. | Ghi giá trị nhận được của từng slot và nguồn đọc, nhờ đó tách lỗi chọn vùng khỏi lỗi OCR hoặc luật. |
| PIPE-01 | Bấm Dừng khi OCR đang xử lý, sau đó lặp lại bằng cách đóng Studio trong lúc quét. | Ghi thời gian hoàn tất dừng, trạng thái Studio và PID worker trước/sau. |
| CAP-01 | Chạy cùng màn hình ở hai kích thước client, rồi dùng một cửa sổ khác che mục tiêu khi bật chạy nền. | Ghi cơ chế chụp và từng mục khớp hoặc trượt để phân biệt lỗi kích thước, lỗi ảnh và lỗi chụp nền. |

Với mỗi ca, lưu trạng thái đầu, trạng thái màn hình thực tế, tên hoặc ID bước, kết quả Receive, thao tác đã phát, và mốc thời gian sự kiện tương ứng. Tách riêng số đo ở lượt khởi động và các lượt sau vì bộ nhớ đệm có thể làm thay đổi thời gian nhận diện.

Lấy trạng thái phiên và mốc dừng từ `EVENT_RUN_STATE`, kết quả Receive từ `EVENT_GROUP_UPDATE` và `EVENT_TX_UPDATE`, chi tiết quét từ `EVENT_SCAN_PROGRESS` và lỗi nhận diện từ `EVENT_RECOGNITION_DIAGNOSTIC`. Ghi thao tác thật từ cửa sổ giả lập để kiểm tra độc lập với thông báo của Studio. Đối chiếu tĩnh xác nhận `EVENT_SCAN_PROGRESS` có bên gửi và nhận, nhưng còn thiếu định nghĩa trong `docs/pipe.schema.json`. Cập nhật hợp đồng sự kiện trong Bước 4 để bộ kiểm thử có thể xác thực cả thông điệp tiến độ.

Kết quả thực thi ngày 15/12/2026 với AutoHotkey v2 và đường Named Pipe của Studio. Bộ kiểm thử build với 0 lỗi và 0 cảnh báo, tạo được 16 hồ sơ thử. Trong 17 ca thực thi, 13 ca đạt và 4 ca tái hiện hành vi chưa đạt. [Lệnh chạy và cách đọc trace](../tests/DesktopBaseline/README.md)

| Ca | Kết quả baseline |
| --- | --- |
| LP-01, LP-02 | Đạt cả năm điểm bắt đầu và ca chuyển thủ công tới OK rồi về Start. |
| LP-03 | Lỗi tái hiện ở hai lượt. Ở lượt cuối, worker báo Trong trận 450 ms sau cú bấm Start, trong khi fixture chỉ chuyển từ Loading sang Discussion ở mốc 1.328 ms sau cú bấm. |
| TX-01 | Đạt. Khi cờ nhận diện tắt, fixture không nhận cú bấm. Khi bật cờ, ghi được sự kiện Start-ready và cú bấm Start. |
| GAME-01, GAME-02 | Thứ tự Discussion, Voting và Continue đạt với fixture. Luật đọc số vùng bảng đã bấm slot 2. Nhánh nhận diện số trên icon bàn tay tổng hợp không bấm slot 1 trong 10 giây. Cần thêm mẫu thật để kết luận độ chính xác trong game. |
| PIPE-01 | Dừng ở ca đang quét xác nhận idle sau 63 ms. Worker thoát trong 32 ms kể từ lúc yêu cầu đóng đột ngột host kiểm thử. Đây là số đo của lượt cuối trên máy này. |
| CAP-01 | PNG tham chiếu 100% khớp ở chế độ thường và khi bị che ở chế độ nền. Hai ca thu client còn 75% đều hết thời gian chờ ở nút Custom. |

Ưu tiên Bước 2 cho xác nhận vào trận khi nút Start biến mất tạm thời. Bước 3 cần đánh giá lại việc co giãn mẫu PNG và nhận diện phiếu trên icon bàn tay. Các ca đỏ được giữ trong suite để kiểm tra lại sau khi sửa runtime.

### Step 2 — P0 · Sửa điều phối luồng phòng và vòng đời trận

`FindMatchExit()` chỉ ưu tiên bước Sau trận đầu tiên khi bước đó không gắn nhóm hay Receive. `ConfirmStarted()` chấp nhận hai lần không thấy Start làm dấu hiệu chuyển. `Candidates()` thu hẹp danh sách lúc đang ở Sau trận hoặc xác minh phòng, và đường phục hồi chạy sau lần tìm thông thường. Đây là các điểm cụ thể cần tái hiện khi màn hình thực tế đi trước hoặc quay lại so với `step` đang lưu.

- Chọn mục tiêu dựa trên bằng chứng màn hình và Receive hiện hành. Có thể bắt đầu từ giữa hoặc cuối, hoặc tự quay về luồng trước mà không kẹt ở một bước cũ.
- Khi đã xác nhận kết quả, hủy việc trong trận trước khi thực hiện Continue. Xác nhận vào trận bằng một dấu hiệu in-game thật, đồng thời vẫn nhận được trận bắt đầu bằng tay.
- Giữ ranh giới nhóm/Receive, thứ tự ứng viên cấu hình và một thao tác xác nhận mỗi lần chuyển. So sánh đầu ra chạy thật và chạy thử cho cùng điều kiện.

Kết quả Bước 2 trên cửa sổ giả lập dùng AutoHotkey và Named Pipe thật. Cả bảy ca ASSET đạt với vùng và PNG sao từ hồ sơ. Baseline trước sửa đã tái hiện End Game tắt, không gửi chat số và vote nhầm vào ô mình. Sau sửa, Continue được bấm sau khoảng 1,7–1,8 giây tính từ lệnh chạy khi fixture đã mở ở màn hình kết quả. Hai ca có và thiếu ảnh tiêu đề đều đi qua Play again và OK.

Các ca luồng phòng xác nhận mở được từ Play, Custom, Create, Start hoặc màn kết quả. Ca quay về phòng bằng tay tìm lại Start. Ca Loading giữ nguyên trạng thái chờ tới khi có tín hiệu vào trận. Thẻ vai Sói đọc được trước đồng hồ được giữ sang trận. Luật theo ảnh tên hồng báo đúng ô của mình và dùng ảnh vai cùng ô.

Luật Chat dùng ô nhập `chat-input`. Nếu ô couple có icon Sói, gửi số ô couple. Nếu mình là Sói và có Sói khác, gửi số ô của mình rồi từng số ô Sói khác, mỗi số kết thúc bằng Enter. Ở Voting, dùng phiếu bàn tay đọc được hoặc dùng icon Sói có `vote.png` tại vùng tương ứng. Ca thử có Sói ở ô 2 nhưng thiếu `vote.png` đã bỏ qua ô 2 và bấm ô 3. Chưa đo các ca này trên trận Wolvesville thật.

### Step 3 — P0 · Làm vững tín hiệu, nhận diện và dừng phiên

Tái hiện vai và Voting bị bỏ qua khi OCR bận, điểm giao giữa `RefreshSignals`, Receive và hàng đợi hành động, và các lần dừng khi worker đang quét. Đo độ trễ mỗi giai đoạn từ chụp đến OCR, quyết định và thao tác trước khi chỉnh lịch quét. Dùng chung ảnh/đọc OCR khi hợp lệ và ưu tiên lệnh dừng cùng các nhận diện chuyển màn hình.

- Kiểm tra `AlwaysTransmit`, `TransmitUntil`, `TransmitOnce`, nhóm cha/con, `AND/OR`, giá trị timer thay đổi và mất OCR tạm thời. Sự kiện cũ không được kích hoạt nhầm việc cho trận sau.
- Với ảnh thử, xác nhận đúng slot và số phiếu, nhận dạng được vai và chỉ chạy hành động Discussion trong pha đủ điều kiện.
- `Stop` trả trạng thái rõ ràng khi quét chậm hoặc mất pipe. Kiểm tra thoát Studio và xác nhận worker đã dừng. Báo độ trễ trước và sau thay đổi bằng cùng bộ dữ liệu.

Bước 3 giữ các Receive trong trận khi mất OCR ngắn hạn, tạm chờ thao tác trong trận và vẫn kiểm tra dấu hiệu quay về phòng. Các ca thử xác nhận payload từ 27 xuống 12 giây, mất chữ rồi nhận lại ở pha Voting. Nhánh tín hiệu kiểm tra Always/Until/Once, nhóm AND/OR và việc khởi tạo lại tín hiệu ở trận sau.

Watchdog được kiểm tra với máy chủ Named Pipe còn sống nhưng không trả lời. Bản trước thay đổi giữ worker sống hết thời gian chờ thử nghiệm. Bản sau thoát khoảng 4,15 giây sau heartbeat đầu tiên không được xác nhận. Cùng ca yêu cầu Dừng khi đang quét, event idle đến sau 63 ms ở baseline và 30 ms ở lượt kiểm tra Bước 3. Đây là số đo từng lượt trên fixture, không phải giới hạn độ trễ chung.

Ca PNG trong cửa sổ bị che ở tỷ lệ 75% trước đây hết 10 giây mà không bấm được Custom. Sau khi thêm phép so khớp riêng cho mẫu nút đã thu phóng, một lượt ghi nhận cú bấm đầu tiên sau 2,35 giây kể từ lệnh chạy. Vùng trơn cùng màu không bị bấm nhầm trong ca đối chứng. Các số đo này là thời gian từ lệnh hoặc sự kiện đầu vào đến thao tác quan sát được. Chưa có số đo tách riêng chụp, OCR và xử lý native.

### Step 4 — P1 · Cải thiện giám sát và trải nghiệm thiết kế

Hiển thị nhất quán tín hiệu đang lấy mẫu, tín hiệu đang phát, mục đủ điều kiện, mục đang chờ và lý do chờ. Ưu tiên dùng dữ liệu `EVENT_SCAN_PROGRESS` và snapshot đang có. Giữ ba tab chính, dropdown vùng/ảnh, preview và các công cụ sửa hiện hữu.

- Người dùng có thể lần từ một luật hay bước đang chờ đến đúng nhóm, tín hiệu hoặc vùng gây chờ.
- Đổi tab trong khi chạy vẫn giữ trạng thái và nhật ký. Cảnh báo nhận diện dễ thấy hơn thông báo trạng thái lặp.
- Xem vùng và chạy thử nhận diện ngay tại mục đang chỉnh. Giao diện phân biệt rõ xem trước với chế độ sẽ bấm hoặc gửi phím.

Bước 4 thêm mục **Luật trong trận**. Lý do chờ nêu nhóm cha, tên tín hiệu hoặc vùng nhận diện khi có dữ liệu. Khung thuộc tính có **Xem vùng đã vẽ**, **Quét thử · chỉ xem** và nút bấm thử riêng. Ảnh xem vùng đi qua Named Pipe dưới dạng điểm ảnh, giới hạn 440 × 250 để hiển thị tại chỗ. Đã bổ sung EVENT_SCAN_PROGRESS và phản hồi ảnh xem vùng vào schema.

Theo yêu cầu cập nhật Voting, cấu hình cục bộ dùng hand-icon trên handvote*. Một ảnh client dùng chung cho các ô. Bộ nhận diện đối chiếu màu tay áo từ other_vote.png và vote.png, cùng đường viền và màu bàn tay. Số trên ngón tay đứng ngoài quyết định. Đã thấy dấu hồng thì chốt dừng bấm cho pha Voting hiện tại. Các lượt tìm ảnh vai chạy theo lát thời gian để nhường CPU cho thao tác vote.

Toàn bộ tám ca ảnh mẫu, ca xem vùng/quét thử và ca luật chờ tín hiệu đều đạt. Trong lượt đo, ca ảnh mẫu đi từ hiển thị Voting đến cú bấm sau 1,08–1,93 giây. Ca có vùng cắt từ ảnh người dùng gửi bấm đúng ô 1 sau 5,10 giây, gồm cả thời gian xác nhận pha và các kiểm tra của runtime. Chưa chạy trên trận thật. Hồ sơ dùng script riêng và có bản sao trước khi sửa. [Hướng dẫn kiểm thử](../tests/DesktopBaseline/README.md)

### Step 5 — P2 · Thu gọn ranh giới dữ liệu WPF và AHK

Chuyển từng phần authoring từ `sections` dạng hàng sang DTO có ID ổn định. Giữ `ScenarioAdapter` làm đường kiểm tra và chuyển đổi JSON sang runtime. Chia phần dựng giao diện và trạng thái giám sát khỏi lớp cửa sổ khi có bài kiểm thử tương đương.

- Hồ sơ trước thay đổi vẫn mở được và vòng nhập/xuất giữ đúng vùng, ảnh, biến thể, tham chiếu và liên kết block.
- Một revision chỉ được chạy sau khi worker xác nhận đã nhận. Đổi hồ sơ hoặc dừng phiên không để snapshot cũ đè lên trạng thái mới.
- Chuyển từng màn hình để đối chiếu được chương trình, dữ liệu lưu, chạy thử và giám sát trước khi gỡ đường giao tiếp cũ của màn hình đó.

Đã chuyển phản hồi của các trang thiết kế và Giám sát sang AUTHORING_VIEW phiên bản 1. Mỗi bản ghi có ID và trường đặt tên. Luật và khối giữ ID lưu trong hồ sơ. Các mục chưa có ID lưu riêng dùng khóa theo dữ liệu cấu hình để vẫn nhận ra khi đổi thứ tự. Bộ dựng bảng WPF tạo hàng hiển thị cục bộ từ những bản ghi này.

AUTHOR-01-roundtrip đã đọc hồ sơ studio-compat-1, mở các màn hình, sửa bước và chương trình lồng nhau, kiểm ID và tọa độ, rồi xuất/nhập ZIP có ảnh gốc, biến thể và mẫu chữ số. Ca thử xác nhận worker ở trạng thái chờ khi revision hồ sơ trên đĩa thay đổi trước Start. Bản trước refactor lỗi khi mở trực tiếp trang Transmit. Bản mới đã qua trang này cùng các màn hình còn lại.

### Step 6 — P1 · Báo cáo sau trận qua Discord webhook

Phụ thuộc Bước 1–3 vì báo cáo dùng mốc vào phòng, vào trận và phát hiện kết quả. Incoming Webhook có thể gửi nội dung và PNG trong cùng một tin nhắn. Studio sẽ chụp **toàn bộ vùng client Wolvesville, gồm chat**, trước khi bấm Continue. Ảnh chỉ lấy từ cửa sổ đã khóa. [Discord Execute Webhook](https://docs.discord.com/developers/resources/webhook#execute-webhook)

| Dữ liệu | Quyết định đã chốt |
| --- | --- |
| Chờ phòng | Từ lúc phòng hiện ra đến lúc xác nhận trận bắt đầu. Thời gian chuyển cảnh sau Create Game, Continue hoặc Play again đứng ngoài khoảng này. |
| Trong trận | Từ lúc nhận diện đã vào trận đến lúc chụp màn hình kết quả trước Continue. |
| Vai trò | Ghi một vai nếu giữ nguyên. Khi nhận diện được có đổi vai, ghi vai lúc bắt đầu và vai cuối trận. Mốc hoặc vai nào thiếu ghi **Không xác định**. |
| Gửi thất bại | Macro tiếp tục về phòng ngay. Studio lưu hàng đợi để thử lại cả sau khi mở ứng dụng lần sau. |
| Lưu ảnh | Giữ ảnh chưa gửi trên máy tối đa 24 giờ. Xóa ảnh cục bộ ngay sau khi Discord xác nhận đã nhận. |

AHK phát sự kiện kết quả theo ID trận. WPF nhận hoặc lưu ảnh vào hàng đợi bền vững và gửi HTTP ở tác vụ riêng. Chỉ bước lấy ảnh cần đứng trước Continue. Nếu chụp thất bại, ghi lỗi và tiếp tục luồng phòng để người dùng có thể thấy nguyên nhân. Lưu URL trong kho thông tin xác thực cục bộ của Windows, bật/tắt trong Studio, và để URL nằm ngoài hồ sơ xuất, log và Named Pipe. Với HTTP 429, dùng `Retry-After`. Với lỗi bất định sau khi upload, hiển thị trạng thái rõ ràng vì retry có thể tạo thêm tin nhắn khi Discord đã nhận nhưng kết nối chưa trả xác nhận. [Discord Rate Limits](https://docs.discord.com/developers/topics/rate-limits)

- Một trận bình thường tạo một báo cáo gồm PNG và ba thông số đã chốt. Quét lại cùng màn hình kết quả không tạo thêm việc gửi cho cùng ID trận.
- Mất mạng không giữ nút Continue. Sau khi mở lại Studio, hàng đợi thử lại và dọn ảnh theo chính sách 24 giờ. Kiểm tra bằng máy chủ HTTP giả lập trước khi thử với webhook thật.
- Hồ sơ mẫu bao phủ vào giữa trận, đổi vai, dữ liệu thiếu và chụp khi cửa sổ bị che. Ảnh thử phải đúng cửa sổ đã khóa và log không chứa URL đầy đủ.

Trong **Chạy & Giám sát → Báo cáo sau trận qua Discord**, nhập URL webhook, bật chế độ gửi rồi lưu. Tùy chọn mặc định tắt. URL đã lưu nằm trong Windows Credential Manager. URL đang dùng cũng áp dụng cho các báo cáo còn chờ. Báo cáo được gửi từ Studio trong khi worker tiếp tục điều khiển game. Khi kênh hoặc mạng lỗi, hàng đợi cục bộ sẽ thử lại và dọn ảnh sau 24 giờ.

Worker dùng vùng OCR `own-role` hoặc `self-role` nếu hồ sơ có vùng này. Khi OCR không đọc được, worker dùng biểu tượng ở ô của mình hoặc tín hiệu vai có sẵn cho Sói, Mục sư và Xạ thủ. Trường vai hoặc mốc thời gian nào thiếu dữ liệu sẽ hiện **Không xác định**, kể cả khi mở macro giữa trận.

Bản WPF build đạt. `REPORT-01-match` và `REPORT-02-mid-match` xác nhận worker chụp đúng cửa sổ giả lập ngay cả khi bị che. Ảnh toàn client vẫn chứa nút Continue trước cú bấm. Hai ca cũng kiểm mốc vào phòng và vào trận, đổi vai Priest → Gunner, dữ liệu thiếu khi bắt đầu giữa trận và một báo cáo cho mỗi kết quả. `REPORT-QUEUE` đạt trên máy chủ HTTP loopback, gồm kiểm URL, gửi multipart, giới hạn HTTP 429, tiếp tục sau khi mở lại, giữ ảnh khi chưa xác nhận và dọn ảnh sau 24 giờ. Chưa gửi thử tới Discord thật.

Chạy lại các ca dùng hồ sơ và Resources hiện tại sau Bước 6. Cả hai ca nhận diện kết quả, luật Sói và chat, thẻ vai, couple, Voting bằng mẫu và Voting bằng ảnh người dùng gửi đều đạt trên cửa sổ giả lập.

<a id="step-7"></a>

### Step 7 — P1 · Báo cáo tổng quan phiên macro qua Discord

Đã chốt ngày 2026-12-16. Studio xếp hàng báo cáo tổng quan dạng chữ cho phiên hiện tại sau mỗi **N phút macro thực chạy**. N mặc định là **30 phút**. Trong **Báo cáo → Tổng quan phiên định kỳ**, người dùng có thể nhập và lưu một số nguyên dương. Mỗi lần đổi N, Studio tính mốc tiếp theo từ lúc lưu cài đặt. Báo cáo ảnh sau trận tiếp tục theo luồng hiện có. Bắt đầu phiên mới đặt lại bộ đếm. Khi worker xác nhận **Kết thúc**, lịch định kỳ của phiên dừng.

| Chỉ số | Cách tính đã chốt |
| --- | --- |
| Thời gian | Hiện cả thời gian macro thực chạy, thời gian tạm ngưng và tổng thời gian phiên theo `HH:mm:ss`. Thời gian thực chạy gồm chờ phòng, trong trận và chuyển màn hình. Tổng thời gian phiên bằng thời gian thực chạy cộng thời gian tạm ngưng. |
| Tổng số trận đã tham gia | Tăng một lần cho mỗi trận worker xác nhận đã vào, kể cả khi bắt đầu macro giữa trận. Nếu dừng giữa trận, trận đó vẫn được tính. Nút Start, màn hình phòng và màn hình kết quả của trận đã kết thúc đứng ngoài mốc xác nhận vào trận. |
| Victory và Defeat | Đọc tiêu đề kết quả của chính người chơi trước Continue. Ưu tiên mẫu ảnh theo vùng đã cấu hình và dùng OCR tiêu đề khi cần. Một trận chỉ được ghi một kết quả. Nếu tiêu đề chưa xác định hoặc phiên dừng giữa trận, chỉ tăng tổng trận đã tham gia. |
| Chưa rõ kết quả | Tổng trận đã tham gia trừ Victory và Defeat. Bao gồm trận đang diễn ra tại thời điểm xuất báo cáo. |
| Tỷ lệ thắng | Victory chia cho tổng Victory và Defeat. Hiện **Chưa đủ dữ liệu** nếu cả hai bằng 0. |

1. **Ghi nhận theo phiên và trận.** Dùng trạng thái phiên từ `EVENT_RUN_STATE`, mốc xác nhận vào trận và mã riêng cho từng trận. Dùng đồng hồ đơn điệu để tính thời lượng. Ghi nhận kết quả từ vùng tiêu đề trước Continue với thời gian quét giới hạn. Nếu ảnh báo cáo chụp lỗi, số liệu đã nhận diện được vẫn dùng cho tổng kết. Lưu mốc và số liệu cục bộ khi có thay đổi để khôi phục phiên bị gián đoạn.
2. **Gửi báo cáo định kỳ và khôi phục phiên gián đoạn.** Xếp hàng một bản chụp số liệu theo mã phiên và mốc gửi. Bộ hẹn giờ dừng khi macro tạm ngưng và tiếp tục đếm khi chạy lại. Nếu Studio hoặc worker thoát đột ngột, lần mở Studio tiếp theo xếp hàng một tổng kết **Phiên gián đoạn** theo số liệu gần nhất đã lưu. Dùng lại hàng đợi Discord, chính sách thử lại và biên nhận hiện có. Quét màn hình và bấm Continue tiếp tục trong lúc gửi. Mỗi lần gửi lại dùng số liệu của thời điểm tạo tin.
3. **Kiểm thử trước khi gửi thật.** Xác nhận mặc định 30 phút, lưu khoảng tùy chỉnh, đổi khoảng giữa phiên và tạm ngưng. Dựng phiên có một Victory, một Defeat và một trận chưa rõ kết quả. Kỳ vọng tổng 3 trận, Victory 1, Defeat 1, chưa rõ 1 và tỷ lệ thắng 50%. Kiểm phiên có 0 trận đã rõ kết quả, màn hình kết quả xuất hiện lặp, Studio mở lại sau gián đoạn và mất mạng lúc bấm Continue. Dùng máy chủ HTTP giả lập để đối chiếu số liệu từng tin, dữ liệu giữ nguyên khi thử lại và biên nhận chặn gửi lại sau khi đã xác nhận.

Tính năng đã triển khai trong mục **Báo cáo** của Studio. Tên vùng kết quả ưu tiên `result-title` và dùng `result` đã có khi hồ sơ thiếu vùng riêng. Có thể dùng mẫu `victory.png`, `defeat.png` hoặc chữ đúng trên tiêu đề. Hàng đợi hỗ trợ cả ảnh sau trận và tin tổng quan dạng chữ.

### Kiểm chứng độ trễ và giao diện Studio

Trace trước khi sửa cho thấy lượt đầu dò tên hồng mất khoảng 3,2 giây. Sau khi chia việc dò tên theo lượt, cả tám ca dùng Resources đạt. Mười hai lần chạy trên ảnh Voting do người dùng cung cấp đều bấm đúng ô sau 1.006–1.721 ms kể từ khi màn hình chuyển sang Voting. Lượt quét dài nhất đo được trong loạt đó là 953 ms. Đây là số đo trên cửa sổ giả lập.

**Chạy & Giám sát** hiển thị thời gian lượt quét và cảnh báo khi vượt 2 giây. Tab **Tiến độ quét** cho xem số đo chụp nền, OCR pha, tín hiệu, dò nút sau trận, xét luật, quét ô Voting và gửi thao tác. Giao diện chính có sidebar thu gọn. Kịch bản có bốn mục Luồng phòng, Nhóm, Tín hiệu và Luật. Giám sát có Trực tiếp, Tiến độ quét và Nhật ký. Discord nằm trên trang Báo cáo riêng.

## Điều kiện duyệt

Bước 1 đã được duyệt. Bước 2–3 dùng số đo của Bước 1 để xác định phạm vi sửa. Bước 4 và Bước 6 thực hiện sau khi tín hiệu và mốc trạng thái đã ổn định. Bước 5 triển khai theo từng màn hình, sau khi có hồi quy nhập/xuất và giám sát. Mọi bước ưu tiên thay đổi nhỏ và kiểm lại các hành vi đã chạy tốt.

Bước 7 đã triển khai và có kiểm thử AHK với cửa sổ giả lập, kiểm thử WPF trên hồ sơ tạm và kiểm thử hàng đợi qua máy chủ HTTP cục bộ.

## Lệnh ECC sau khi duyệt

`ecc:plan-orchestrate` ánh xạ 7 bước thành 6 lệnh có phạm vi và 1 bước cần chạy thủ công. Chạy từng bước khi đã đạt tiêu chí của các bước phụ thuộc.

| Bước | Nhóm công việc | Lệnh |
| --- | --- | --- |
| 1 | Kiểm thử | BLOCKED — `/test-coverage` không nhận phạm vi bước. Thực hiện bộ ca theo mô tả bước 1. Dạng lệnh thủ công của ECC là `/test-coverage`. |
| 2 | Sửa lỗi | `/orch-fix-defect` |
| 3 | Sửa lỗi | `/orch-fix-defect` |
| 4 | Thay đổi tính năng | `/orch-change-feature` |
| 5 | Tái cấu trúc | `/orch-refine-code` |
| 6 | Tính năng mới | `/orch-add-feature` |
| 7 | Tính năng mới | `/orch-add-feature` |

```text
/orch-fix-defect "[Plan: docs/KE-HOACH-MACRO-AHK.md#step-2] Sửa vòng đời luồng phòng để hành động theo màn hình đã xác nhận và Receive đang bật. Acceptance: Bắt đầu từ giữa hoặc cuối luồng và tự về phòng đều nhận ra đúng bước. Continue hủy việc trong trận. Start chỉ chuyển khi nhận diện được giao diện trong trận."
/orch-fix-defect "[Plan: docs/KE-HOACH-MACRO-AHK.md#step-3] Sửa tắc nghẽn giữa OCR, nhóm Receive và hàng đợi hành động, ưu tiên lệnh dừng. Acceptance: Các chế độ Transmit và timer đúng trong ca hồi quy. Xác nhận slot phiếu và luật Discussion trên dữ liệu thử. Ghi số đo độ trễ và kết quả lúc dừng khi worker bận."
/orch-change-feature "[Plan: docs/KE-HOACH-MACRO-AHK.md#step-4] Làm rõ tiến độ quét và lý do từng luật hoặc bước chờ ngay trong ba tab hiện tại. Acceptance: Chỉ được đúng nhóm, tín hiệu hoặc vùng gây chờ. Trạng thái và log tồn tại khi đổi tab. Nút chạy thử phân biệt xem trước và thao tác thật."
/orch-refine-code "[Plan: docs/KE-HOACH-MACRO-AHK.md#step-5] Chuyển từng màn hình authoring sang DTO có ID ổn định qua ScenarioAdapter. Acceptance: Hồ sơ cũ mở được và nhập xuất đúng tham chiếu. Worker xác nhận revision trước khi chạy. Đối chiếu từng màn hình trước khi gỡ đường truyền cũ."
/orch-add-feature "[Plan: docs/KE-HOACH-MACRO-AHK.md#step-6] Thêm báo cáo Discord bằng PNG toàn cửa sổ game gồm chat trước Continue, thời gian chờ, trong trận và vai. Acceptance: Một trận tạo một việc gửi. Continue chạy khi mất mạng, hàng đợi mở lại vẫn thử trong 24 giờ và xóa ảnh khi gửi xong. URL nằm trong kho thông tin xác thực cục bộ."
/orch-add-feature "[Plan: docs/KE-HOACH-MACRO-AHK.md#step-7] Thêm báo cáo tổng quan Discord mỗi N phút macro thực chạy, mặc định 30 và chỉnh được trong Studio. Báo cáo gồm ba mốc thời gian, tổng trận, Victory, Defeat, chưa rõ kết quả và tỷ lệ thắng. Acceptance: Đếm mỗi trận một lần, khôi phục tổng kết phiên gián đoạn và thử lại gửi nền bằng số liệu đã chụp."
```
