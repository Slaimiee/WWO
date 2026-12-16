# Bước 1 · Kịch bản JSON và Named Pipe v1

## Trạng thái triển khai

### Ba tab của Studio

| Tab | Các thao tác |
| --- | --- |
| **Kết nối & Thu mẫu** | Khóa HWND, ghi thao tác, quản lý vùng và ảnh. Trình trích xuất có thể tạo riêng một tín hiệu hoặc một bước phòng. |
| **Thiết kế Kịch bản** | Kho linh kiện, bàn làm việc và thuộc tính nhanh. Kéo tín hiệu vào khe của nhóm để thêm Receive. Chọn tên khối lệnh để đưa tham số sang cột phải. |
| **Chạy & Giám sát** | Bắt đầu, tạm ngưng, kết thúc, đèn nhóm/tín hiệu và nhật ký. Bắt đầu kiểm tra vùng và ảnh. Chụp ngay mở lớp khoanh vùng. Sau khi lưu thành công, Studio kiểm tra lại danh sách và chạy khi các mục còn thiếu đã được bổ sung. |

Runtime chỉ tạo cửa sổ cho lớp phủ chụp vùng. `Runtime/WorkerState.ahk` giữ trạng thái trình biên tập trong RAM.

JSON Lines sử dụng `GET_AUTHORING_VIEW` với tên trang và `EDIT_AUTHORING_ITEM` với tên trang, hành động, chỉ số và object trường. Phản hồi `AUTHORING_VIEW` phiên bản 1 chứa `revision`, `runId` và danh sách bản ghi `kind`, `id`, `fields`. Các nhóm trường có tên dùng chung cho các trang. Studio đọc trạng thái phiên và Giám sát từ các trường có tên. Một số điều khiển WPF tạo hàng hiển thị từ bản ghi ngay trong trình biên tập. Kịch bản chạy qua `SYNC_CONFIG`. Studio kiểm tra ACK `SYNCED` có đúng revision trước khi gửi `CMD_START`. `EVENT_GROUP_UPDATE` báo thay đổi trạng thái nhóm cùng các sự kiện tín hiệu và khối.

### Ghi thao tác và trích xuất nhận diện

1. Khóa HWND trong **Điều khiển**, dừng macro nếu đang chạy rồi bấm **Ghi thao tác**. Studio thu nhỏ và engine đưa cửa sổ đã khóa ra trước. Chờ một nhịp trước khi thao tác đầu tiên.
2. Bộ ghi giữ tối đa ba khung hình trong RAM, thu thêm một khung mỗi 150 ms khi cửa sổ đích ở phía trước và nhìn thấy toàn bộ vùng client. Click và kéo dùng khung gần nhất trước lúc nhấn xuống. Phím ghi gồm Enter, Esc, Tab và phím mũi tên.
3. Nhấn **F10** để xem timeline. Chọn khung hình, kéo khoanh vùng hoặc dùng **Tự động đề xuất vùng**. Khi gộp các bước liên tiếp có cùng loại và vị trí gần nhau, Studio giữ ảnh đầu và hiển thị số lần gộp.
4. Chọn **Ảnh PNG**, **OCR** hoặc **Điểm ảnh RGB**. Ảnh PNG cùng tên được lưu thêm vào Variants. **Đọc thử OCR và tạo Regex** đề xuất biểu thức từ dòng đầu tiên đọc được. Với RGB, bấm một điểm để điền X/Y tương đối vùng và mã màu.
5. **Tạo thành phần** thêm bước Set up hoặc cặp Transmit + Rule với Action Click. Vùng nhận diện và điểm bấm được lưu riêng. Khung kéo dùng điểm bắt đầu để xuất Click. Khung phím chỉ dùng xem và thử nhận diện. Luật mới được tạo ở trạng thái tắt để bạn kiểm tra điểm bấm. Bước **Bắt đầu trận** thay bước cũ sau khi xác nhận.

Ảnh tạm nằm trong `Recordings/<sessionId>/` và được dọn khi đóng trình trích xuất bình thường. Nếu tiến trình bị tắt đột ngột, ảnh tạm có thể còn trong thư mục này. Chỉ ảnh được chọn nhập mới nằm trong `Resources`. Mỗi phiên ghi tối đa 120 thao tác hoặc 5 phút.

| Gói | Hướng | Dữ liệu |
| --- | --- | --- |
| `CMD_START_RECORD`, `CMD_STOP_RECORD` | Studio → AHK | Object rỗng. Start trả ID phiên ghi, riêng với ID phiên pipe. |
| `EVENT_RECORD_FRAME` | AHK → Studio | ID phiên ghi, chỉ số ảnh, đường dẫn tương đối, loại thao tác, tọa độ client, tên phím nếu có, thời gian và kích thước client. |
| `EVENT_RECORD_STOPPED` | AHK → Studio | ID phiên ghi, số khung đã ghi và lý do dừng. |
| `TEST_OCR_IMAGE` | Studio → AHK | ID phiên ghi, chỉ số ảnh và vùng. AHK trả các dòng OCR. |
| `IMPORT_RECORD_FRAME` | Studio → AHK | Khung và vùng đã chọn, loại nhận diện, kiểu thành phần và giá trị. Studio lưu snapshot sau khi AHK tạo thành phần. |
| `CMD_DISCARD_RECORD` | Studio → AHK | Dọn ảnh tạm của phiên đang xem. |

### Thiết lập nhanh và chạy ngầm

**Điều khiển → Cài đặt nhanh theo từng bước** mở trang Luồng phòng. **Nạp mẫu chuẩn Wolvesville** tạo năm bước từ Play đến quay về phòng, dùng ảnh PNG kèm dự án và thêm các vùng mẫu còn thiếu. Các vùng đã vẽ, luật, nhóm và Transmit được giữ lại. **Chụp lần lượt** kiểm tra tên vùng và PNG của cấu hình đang bật. Sau khi lưu vùng, wizard mở bước kế tiếp. Dùng Esc rồi mở lại wizard nếu cần đưa game sang màn hình khác. Các mục đã lưu được bỏ qua khi kiểm tra lại.

**+ Tạo tín hiệu từ màn hình** nằm trong Khối macro. Khoanh vùng rồi chọn Ảnh PNG hoặc OCR. Studio tạo tên vùng và Transmit, lưu mẫu PNG hoặc dùng chữ OCR vừa nhận diện làm mẫu khớp, rồi mở Nhóm và tín hiệu.

Vùng được căn theo chiều rộng và chiều cao client hiện tại. Chế độ foreground co giãn bitmap PNG trong RAM khi tìm theo vùng đã vẽ. Giao diện game đổi bố cục theo tỉ lệ màn hình có thể cần chụp lại mẫu. Program Editor có các nhóm màu và dropdown chọn Transmit hoặc vùng gốc cho X/Y.

**Quản lý nhóm → Thiết lập quét** có tùy chọn chạy ngầm. Tùy chọn này cần `Lib/FindText.ahk` có `BindWindow` và `Find`. PNG nền dùng dạng mẫu ảnh gốc của FindText và hiện cần mẫu khớp kích thước. OCR dùng ảnh `PrintWindow` trong RAM. Bước phòng và Click dùng `ControlClick` với `NA Pos`. Swipe và gửi chat vẫn cần chế độ foreground. Cửa sổ thu nhỏ và cửa sổ game không cung cấp ảnh cho PrintWindow có thể không quét được. [Mã nguồn API FindText v2](https://github.com/liuyi91/ahkv2lib-/blob/main/FindText_V2.ahk)

### Luồng lệnh và phản hồi của workspace

```mermaid
flowchart LR
    subgraph ProfileTools["Profiles and recording"]
        Profiles["Profile manager<br/>ScenarioProfiles.cs"]
        Assets["Asset preview<br/>AssetPreview.cs"]
        Recording["Recording workflow<br/>RecordingWorkflow.cs"]
        Profiles -->|Chọn thư mục Resources| Assets
    end
    subgraph Authoring["Studio authoring"]
        Window["Scenario editor<br/>MainWindow.xaml.cs"]
        Workspace["Block workspace<br/>BlockWorkspace.cs"]
        Editor["Program workspace<br/>ProgramWorkspace.cs"]
        Monitor["Run monitor<br/>RunMonitor.cs"]
        Adapter["Scenario adapter<br/>ScenarioAdapter.cs"]
        Expressions["Block expressions<br/>BlockExpressions.cs"] -->|Điều kiện, tọa độ và giá trị| Editor
        Codec["ScenarioPrograms.cs<br/>Mã hóa biểu thức và cây khối"] --> Adapter
        Workspace -->|Lệnh biên tập và TEST_BLOCK| Adapter
        Editor -->|Cây khối và VALIDATE_PROGRAM| Adapter
        Adapter -->|Lệnh và cây JSON| Window
        Window -.->|Sự kiện đã giải mã và trạng thái phiên| Monitor
        Window -.->|Cập nhật trên UI thread| Workspace
        Workspace -.->|Highlight theo ID| Editor
    end
    Assets -->|Thumbnail và danh sách ảnh| Window
    Assets -->|Ảnh xem trước trên thẻ| Workspace
    Recording -->|Tạo vùng, bước hoặc luật từ bản ghi| Window
    Pipe["Pipe server và Job Object<br/>Studio/PipeServerManager.cs"]
    Storage["Hồ sơ JSON và Resources"]
    Window -->|Mở worker và gửi lệnh| Pipe
    Pipe <-->|Nạp và lưu hồ sơ| Storage
    Pipe -.->|Giải mã sự kiện chạy| Adapter
    Pipe -.->|Khung ghi và trạng thái ghi| Recording
    Pipe -->|SYNC_CONFIG, lệnh và heartbeat| Bridge["Studio bridge<br/>Runtime/StudioBridge.ahk"]
    Pipe -->|Tạo pipe trước, rồi khởi chạy| Binary["AutoHotkey v2<br/>Runtime/AutoHotkey64.exe trong bản portable"]
    subgraph AHK["Automation runtime · AutoHotkey"]
        Engine["Điểm khởi chạy<br/>Runtime/wolvesville-studio-engine.ahk"] --> Automation["Scenario engine<br/>Runtime/wolvesville.ahk"]
        Automation -->|Khởi tạo sau khi tạo engine| Bridge
        Bridge -->|Điều phối lệnh chạy| Automation
        Automation -->|Khởi tạo trạng thái trong RAM| Compat["Worker state<br/>Runtime/WorkerState.ahk"]
        Bridge <-->|Đọc và sửa cấu hình| Compat
        Ini["INI cũ<br/>Runtime/Legacy/IniMigration.ahk"] -->|Chỉ nạp trước lần lưu JSON đầu| Compat
        Bridge -->|Mã hóa và đọc JSON Lines| Json["JSON support<br/>wolvesville-json.ahk"]
        Automation --> Setup["Set up và luồng phòng"]
        Automation -->|Quét và xét luật| Rules["Scenario rules<br/>wolvesville-rules.ahk"]
        Rules -->|Quản lý nhóm, pha và hành động| Actions["Game actions<br/>wolvesville-actions.ahk"]
        Actions -->|Phát và nhận tín hiệu| Signals["Signal transmission<br/>wolvesville-transmit.ahk"]
        Rules -->|Đọc chữ trong vùng| OCR["OCR recognition<br/>wolvesville-ocr.ahk"]
        Automation --> Capture["Chụp client và so khớp PNG / RGB"]
        Rules --> Programs["Thực thi block và Expression"]
        Rules --> Capture
        Setup --> Capture
        Automation -->|Bắt gặp Continue| Reports["Ảnh và kết quả trận<br/>Runtime/MatchReports.ahk"]
        Reports --> Capture
        Reports -.->|MATCH_OVERVIEW và MATCH_REPORT_READY| Bridge
    end
    Binary --> Engine
    Signals -.->|Transmit| Bridge
    Programs -.->|Block| Bridge
    Automation -.->|Trạng thái phiên| Bridge
    Bridge -.->|Sự kiện JSON Lines| Pipe
    Reports -->|PNG và manifest| Spool["Hàng đợi báo cáo cục bộ"]
    Pipe -.->|Pha phiên, kết quả và nhắc có ảnh mới| Overview["Tổng quan phiên<br/>Studio/SessionOverview.cs"]
    Overview -->|Tin định kỳ và phiên gián đoạn| Spool
    Spool --> Queue["Gửi và thử lại<br/>Studio/DiscordReportQueue.cs"]
    Queue -->|HTTPS| Discord["Discord Incoming Webhook"]
```

WPF là giao diện chính. Engine AHK chỉ khởi động với phiên pipe do Studio tạo, ẩn biểu tượng khay và thoát nếu mở file AHK riêng. Bridge dùng đối tượng trạng thái trong RAM để tiếp tục hỗ trợ các trình biên tập hiện có. Lớp phủ chọn vùng trên cửa sổ game vẫn mở khi được yêu cầu.

Studio mở Named Pipe trước khi chạy AutoHotkey, kiểm tra PID từ `HELLO` rồi đồng bộ kịch bản. Hồ sơ JSON thuộc WPF. Module INI chỉ đọc khi chuyển hồ sơ lần đầu. Discord nhận HTTP từ hàng đợi WPF, nằm ngoài vòng quét của AHK.

Nhấn **F1** hoặc **? Hướng dẫn** để soi chức năng. Nút **Xem lại hướng dẫn** mở ba bài có vùng đánh dấu. Trong **Khối macro → Nhóm và tín hiệu**, nút **+ Tạo kịch bản mẫu có chú thích** thêm một Transmit OCR, một nhóm nhận, một luật và hai khối Nếu/Log để minh họa. Mẫu chỉ ghi trạng thái.

Lệnh workspace đi qua `ScenarioAdapter`. Khi lưu chương trình, adapter dùng `ScenarioPrograms` để tạo cây `stacks/blocks/inputs` và gửi bằng `SAVE_PROGRAM` hoặc `VALIDATE_PROGRAM` với bản nháp. Runtime dùng cùng bộ biên dịch cây như `SYNC_CONFIG`.

Workspace nhận `EVENT_BLOCK_ACTIVE`, `EVENT_TX_UPDATE` và `EVENT_RUN_STATE`. Sự kiện được lọc theo run ID, revision và số thứ tự. Thẻ luật và thẻ Transmit sáng viền khi hoạt động. Di chuột lên Transmit để xem payload. Program editor dùng chung trạng thái để làm sáng khối đang chạy. Khi tạm ngưng, viền chuyển sang trạng thái mờ. Khi dừng hoặc mất kết nối, workspace xóa trạng thái runtime.

Workspace có khe boolean và tọa độ riêng. Trong nhóm, kéo Transmit vào khe Điều kiện của luật. Trong Program editor, dùng dấu ống ngắm để lấy tọa độ client của điểm Click hoặc hai đầu Swipe. Cả hai đầu Swipe phải nằm trong vùng bấm hợp lệ của luật. Thẻ nhận diện hỗ trợ chọn vùng tại chỗ, có kính lúp và lưu thêm ảnh mẫu khi thẻ dùng PNG.

**Program editor · JSON** hiển thị cây của workspace đang sửa. **Sync → Khối** gửi `VALIDATE_PROGRAM` để AHK xác thực cây, sau đó dựng lại các khối và giữ ID. **Lưu khối** hoặc **Lưu bản nháp** vẫn là bước ghi cấu hình.

`TEST_BLOCK` là lệnh Studio mở rộng, nhận `kind` (step, transmit, condition, action), `row`, `target` cho điều kiện và cây `program` tùy chọn cho Action. Chạy thử yêu cầu macro dừng và đã khóa HWND. Thao tác mặc định xem trước. Tùy chọn thực thi riêng dùng `execute:true` cho Click/Swipe. Cả hai trả ACK `TEST_RESULT` kèm thông báo, gồm văn bản OCR thực đọc khi có dữ liệu. Lỗi nhận diện lúc chạy phát `EVENT_RECOGNITION_DIAGNOSTIC` để thẻ hiện viền đỏ và nguyên nhân. Detail rỗng xóa lỗi cũ.

Trong **Kết nối & Thu mẫu**, chọn một thư mục có kịch bản để đổi hồ sơ hoặc chọn thư mục trống để tạo hồ sơ mới. Gói ZIP mang theo kịch bản, vùng tọa độ, PNG gốc và biến thể. Studio yêu cầu thư mục trống khi nhập và cần khóa lại cửa sổ mỗi lần đổi hồ sơ. Chọn tên ảnh để xem các biến thể và chuyển từng mẫu lỗi vào Thùng rác.

Khi quét PNG, bộ nhận diện thử kích thước theo tỷ lệ vùng đã lưu trước, sau đó thử 0,95×, 1,05×, 0,9×, 1,1×, 0,8× và 1,2× quanh kích thước đó. Các bitmap co giãn được giữ trong RAM với số lượng giới hạn. Quét thường dùng `ImageSearch`. Chạy ngầm dùng `PrintWindow` để lấy vùng client theo HWND và chia sẻ khung hình cho PNG, RGB và OCR. FindText chỉ bắt buộc khi dùng mẫu FindText. Thao tác Click gửi thông điệp chuột trực tiếp tới cửa sổ đích hoặc điều khiển con tại tọa độ bấm. Cửa sổ cần được khôi phục nếu đã thu nhỏ. App đích cần hỗ trợ kết xuất qua `PrintWindow` và nhận click gửi theo HWND.

Studio đang chạy qua `PipeServerManager` và `StudioBridgeTransport` với JSON Lines, heartbeat hai chiều và Windows Job Object. Tệp `Wolvesville.Studio.json` dùng [schema lưu trữ đang triển khai](studio-storage.schema.json), lưu program thành cây stack, block, nhánh và toán hạng. Studio đọc được snapshot `studio-compat-1` cũ và ghi định dạng `studio-compat-2` khi lưu. `SYNC_CONFIG` chuyển cây này qua pipe để AHK kiểm tra và biên dịch vào RAM. `READ_CONFIG` xuất dạng nội bộ của engine để tiếp tục hỗ trợ trình chỉnh sửa hiện có. `GET_AUTHORING_VIEW / EDIT_AUTHORING_ITEM` dùng object JSON có tên trường để truy vấn hoặc sửa cấu hình biên tập. Schema kịch bản v1 bên dưới vẫn là đích cho mô hình tham chiếu chung giữa Studio và runtime.

Lần mở đầu tiên nhập hai INI cũ. Những lần mở sau đọc JSON từ phía WPF. AHK chạy qua Studio không ghi hai INI đó. `StudioSettings.ini` lưu kích thước và trạng thái phóng to cửa sổ. Khi đang chạy hoặc tạm ngưng, mở một workspace đã gắn với luật và dùng **Lưu bản nháp**. Studio xác thực block qua pipe, ghi revision vào đĩa, rồi đồng bộ sau khi dừng. Các màn hình chỉnh sửa khác vẫn dùng trạng thái idle. ID luật và block đã lưu giữ nguyên khi đổi thứ tự. ID của một stack hiện theo ID khối đứng đầu.

Trong Transmit và Điều kiện, Điểm ảnh RGB dùng cú pháp `12,8,#FFAA00,10`. x và y tính từ vùng nhận diện, 10 là dung sai tùy chọn. OCR có thể trả phần khớp của nhóm đặt tên `payload`. Trường **Expression cho payload** nhận cây JSON như `{"type":"MatchField","field":"capture"}` hoặc `{"type":"Literal","value":"Đã tìm thấy"}`. Khi bỏ trống, Transmit gửi văn bản OCR hoặc tọa độ khớp tương đối với client. FindText cần `Lib/FindText.ahk` với API `FindText.Find` và `FindText.BindWindow`. Quét nền PNG, OCR và điểm ảnh dùng khung client chụp từ HWND. Swipe và gửi chat cần cửa sổ ở phía trước. [API của bản port FindText v2](https://github.com/liuyi91/ahkv2lib-/blob/main/FindText_V2.ahk)

## Quyền sở hữu dữ liệu và thời điểm áp dụng

| Thành phần | Trách nhiệm |
| --- | --- |
| **WPF Studio** | Sở hữu bản nháp, kiểm tra và lưu kịch bản JSON. Giữ riêng bản đã lưu và revision đã được AHK xác nhận. |
| **AHK runtime** | Nhận một snapshot JSON hoàn chỉnh qua pipe, kiểm tra, biên dịch và dùng bản bất biến trong RAM. Chỉ đọc PNG trong Resources khi cần nạp mẫu, đồng thời giữ bitmap của phiên trong RAM. |
| **`StudioSettings.ini`** | Kích thước cửa sổ, bố cục giao diện và đường dẫn AHK. HWND là dữ liệu phiên, cần khóa lại sau khi khởi động. |
| **`Wolvesville.scenario.json`** | Vùng, tài nguyên, bước ngoài trận, nhóm, Receive, Transmit, luật, biến, cây khối và tọa độ workspace. |

Studio có thể lưu bản nháp khi runtime đang chạy. `SYNC_CONFIG` chỉ được áp dụng ở trạng thái `idle`, gồm cả thời điểm ngay sau khi dừng. Khi `running` hoặc `paused`, AHK trả `BUSY`. Studio giữ revision mới để đồng bộ sau khi dừng. Nhờ vậy việc sửa khối giữa trận không làm thay đổi hành vi phiên hiện tại. Khi highlight, Studio đối chiếu revision đang hiển thị với revision của phiên chạy.

Studio nên có một bộ ghi tuần tự. Ghi file tạm cùng thư mục, đóng file rồi thay thế file đích. Nếu có nhiều Studio cùng mở một kịch bản, khóa ghi theo đường dẫn chuẩn hóa và kiểm tra revision trên đĩa trước khi thay file. Các thao tác xóa hoặc thay thế PNG đang tham chiếu cũng chờ phiên dừng. Khi triển khai chuyển đổi dữ liệu, nhập hai file INI cũ một lần, đối chiếu báo cáo và giữ nguyên file nguồn để có thể phục hồi. Bước 1 chỉ tạo đặc tả và dữ liệu minh họa.

## Hợp đồng kịch bản

Schema dùng Draft 2020-12. `schemaVersion` là phiên bản cấu trúc và `revision` là phiên bản chỉnh sửa của một `scenarioId`. ID dùng chữ ASCII thường, số, dấu gạch dưới hoặc gạch ngang, bắt đầu bằng chữ. Giữ ID khi đổi tên, đổi vị trí hoặc chỉnh nhãn. ID của tín hiệu gốc là ID của Transmit, luật `Publish` hoặc phần tử `blockSignals`. Tất cả ID khai báo phải duy nhất trong kịch bản, kể cả block con, condition và stack. Các trường tham chiếu chỉ được trỏ tới đối tượng đúng loại. [Đặc tả JSON Schema Draft 2020-12](https://json-schema.org/draft/2020-12)

| Trường | Cách dùng |
| --- | --- |
| `regions`, `playerSlots` | Hình chữ nhật theo pixel vùng client, kích thước cửa sổ khi đo, danh sách ánh xạ số ghế tới vùng bấm và vùng icon/phiếu, nếu đã vẽ. |
| `resources`, `recognizers` | Một resource có 0 hoặc nhiều PNG theo thứ tự thử. Bộ nhận diện tham chiếu resource qua ID. Đường dẫn tương đối từ `Resources`; mẫu trống vẫn lưu được dưới dạng bản nháp. |
| `scan`, `setup` | Tần số, dung sai mặc định, vùng pha/đồng hồ và các bước vào phòng, bắt đầu, sau trận, xác nhận về phòng, phát hiện màn hình chính. Giữ thứ tự các bước theo mảng. |
| `groups`, `transmits`, `blockSignals` | Cây nhóm, cấu hình Receive, tín hiệu do nhận diện hoặc khối phát. |
| `rules` | Luật theo thứ tự ưu tiên trong từng loại. `daySkill` được xét trước luật thường. Giữ AND/OR/XOR, luật chạy trước, loại trừ ô trước, giới hạn đầu trận và hành động cấu hình sẵn. |
| `variables`, `programs`, `blockWorkspace` | Khai báo biến, các cụm khối thực thi, vị trí cụm và bố cục sơ đồ. `blocks`, `body`, `then` và `else` lưu trực tiếp dưới dạng cây. Workspace dùng ID để highlight. |

Kịch bản minh họa dùng `setup: []` để chạy chế độ quan sát và ghi trạng thái. Với setup trống, CMD_START chỉ chấp nhận các luật không gửi thao tác vào cửa sổ. Kịch bản điều khiển phòng cần đúng một bước Start và ít nhất một bước After đang hoạt động.

Biểu thức dùng AST đệ quy. Ví dụ `{"type":"Not","operand":{"type":"SignalActive","signalId":"wolf_seen"}}`. Các nút đọc giá trị biến, trạng thái Transmit, payload, timer và kết quả nhận diện có kiểu rõ ràng. `Phase` trả `night`, `discussion`, `voting` hoặc null. `SecondsRemaining` trả số giây hoặc null. Điều kiện `Phase.seconds` là biểu thức boolean tùy chọn được xét sau khi tên pha khớp. Dùng `Compare(gt, SecondsRemaining, Literal(5))` để kiểm tra còn hơn 5 giây. Phép so sánh thứ tự với null trả false. `SignalPayload` trả payload đang có hoặc null. `MatchField` chỉ hợp lệ trong ngữ cảnh kết quả nhận diện. Trường không có dữ liệu trả null. Dùng Position cho tọa độ và Text cho văn bản trực tiếp từ OCR. Kết quả Expression được bọc trong Value.

### Recognition

| Loại | Đầu vào và kết quả |
| --- | --- |
| `Image` | PNG và dung sai, quét vùng chỉ định hoặc các ô đã khai báo. Một ảnh khớp là đủ trong từng vùng. Ảnh được xét theo thứ tự variants và kết quả giữ kích thước mẫu đã khớp. |
| `Pattern` | Mẫu FindText v2, dung sai nền/tiền cảnh, trả vị trí khớp từ ảnh chụp vùng đã khóa. |
| `PixelColor` | Một điểm tương đối với góc vùng, màu RGB `#RRGGBB` và ngưỡng độ lệch tối đa trên từng kênh. Điểm khớp có hình chữ nhật 1 × 1. |
| `Ocr` | Vùng, biểu thức AHK PCRE và nhóm trích xuất tùy chọn. Trả văn bản khớp hoặc giá trị nhóm khi khai báo nhóm trích xuất. |

`Position` trên pipe dùng tọa độ pixel **tương đối vùng client**, cùng quy chiếu với `regions.rect`. AHK chuyển đổi sang tọa độ thao tác ở thời điểm thực thi. Từ chối kết quả nếu vùng nằm ngoài kích thước client, điểm nằm ngoài vùng hoặc capture trả khung hình lỗi. Việc tích hợp FindText v2, gọi BindWindow và kiểm chứng capture lúc bị che hoặc ngoài màn hình thuộc Bước 3. HWND khóa được truyền trong phiên, cách capture nền còn phụ thuộc backend Windows và cửa sổ đích. Khung hình chỉ xử lý trong RAM. Chỉ ảnh do người dùng chủ động lưu mới ghi ra Resources.

### Transmit và Receive

- **AlwaysTransmit** bật khi điều kiện khớp và tắt khi hết khớp. Cập nhật payload nếu vị trí hoặc văn bản thay đổi.
- **TransmitUntil** chốt lần khớp đầu trong vòng và giữ payload. Tín hiệu ngắt đang bật được ưu tiên, kể cả khi trùng nhịp kích hoạt. Sau khi ngắt thì giữ tắt đến vòng mới.
- **TransmitOnce** giữ tương thích chế độ một xung, phát trên lần khớp đầu trong vòng với `pulseMs`. Khi kết thúc vòng, dừng phiên hoặc mất nhóm chủ quản, dọn tín hiệu đang phát. Vòng mới reset trạng thái chốt.
- **Always Active**, **None** và **Signals** là ba lựa chọn loại trừ nhau. Always Active mở cổng Receive. None đóng cổng. Signals yêu cầu ít nhất một ID và xét AND/OR. Nhóm vẫn phải bật và mọi nhóm cha phải đang hoạt động. Một Transmit độc lập dùng `ownerGroupId: null`.
- **Payload** có dạng null, Position, Text hoặc Value. Value nhận kiểu JSON đã khai báo trong schema. Nhiều ô khớp có thể được biểu diễn bằng `MatchField.seats`, một mảng số đã sắp theo thứ tự ô. Khi tín hiệu tắt, phát payload null. Luật `Publish` giữ dữ liệu mục tiêu đã nhận diện. Khối `Emit` phát một xung runtime và có thể lấy payload từ Expressions.

Trong một tick, nhận diện một lần cho mỗi cặp bộ nhận diện/vùng rồi dùng chung kết quả. Đánh giá ảnh chụp và tín hiệu theo thứ tự phụ thuộc đã biên dịch. Hoạt động thực tế của các khối có thể kéo dài qua nhiều tick. Receive có thể đọc luật Publish hoặc tín hiệu khối đã phát. Kiểm tra chu trình **phụ thuộc tức thời** giữa Receive, nhóm chủ quản, điều kiện nhận diện và tín hiệu. Khối phát được coi là sự kiện ở tick sau khi chạy, với xung có thời hạn. Mặc định một phiên chỉ được thực thi hành động game trên HWND đã khóa và cần kiểm tra lại đích, pha và hạn ngay trước thao tác.

## Named Pipe JSON Lines v1

WPF tạo `NamedPipeServerStream` duplex byte mode trước, AutoHotkey làm client. Một kết nối engine cho một Studio. Tên pipe ngẫu nhiên và chỉ cấp truy cập tài khoản Windows hiện tại. WPF kiểm tra PID của pipe client theo tiến trình đã khởi chạy. AHK kiểm tra PID pipe server theo PID Studio được truyền lúc khởi động. ID phiên là 32 ký tự hex tạo mới cho mỗi kết nối. Dùng một bộ ghi tuần tự ở mỗi đầu để hai gói không xen byte. Đọc theo buffer tới LF, vì một lần đọc có thể chứa nhiều gói hoặc chỉ một phần gói. [Định dạng JSON Lines](https://jsonlines.org/)

- UTF-8 không BOM. Mỗi dòng đúng một object JSON. Bên gửi dùng LF, bên nhận chấp nhận cả CRLF. Newline trong giá trị chuỗi phải escape. Không chấp nhận dòng trống, key lặp, byte UTF-8 lỗi hoặc gói quá 4 MiB trước LF. Chặn độ sâu JSON tối đa 96.
- Envelope luôn có `v`, `type`, `sessionId`, `body`. Yêu cầu Studio có `id`; trả lời có `replyTo`; sự kiện có `seq` tăng dần từ 1 mỗi kết nối và không cần ACK. Schema quy định kiểu gói; từng byte stream có thể chứa cả phản hồi lẫn sự kiện. WPF dispatch dựa vào `type` và `replyTo`, không giả định thứ tự hoàn tất giữa nhiều yêu cầu độc lập.
- Mỗi yêu cầu được trả lời đúng một lần. Một ID không được gửi lại trong phiên. Sau timeout, Studio coi kết quả là chưa xác định, hiển thị lỗi và tái lập phiên khi cần. ACK thực hiện xong trước khi phát sự kiện trực tiếp do yêu cầu gây ra. Sự kiện revision/runId cũ bị bỏ qua.

| Message | Hướng | Body và phản hồi |
| --- | --- | --- |
| `HELLO` | AHK → WPF | `pid`. Mở phiên sau khi xác minh đầu kia. |
| `READY` | WPF → AHK | `heartbeatMs:1000`, `watchdogMs:5000`. Trả ACK READY. |
| `SYNC_CONFIG` | WPF → AHK | `scenario` chứa toàn bộ snapshot. Kiểm tra cấu trúc, tham chiếu và biên dịch trước khi đổi snapshot. Trả ACK SYNCED với ID và revision. Cùng revision và cùng dữ liệu là đồng bộ lại hợp lệ. Cùng revision khác nội dung trả REVISION_CONFLICT, revision thấp hơn trả STALE_REVISION. Muốn đổi scenarioId thì mở phiên mới. |
| `CMD_START` | WPF → AHK | `scenarioId`, `revision` đã ACK. Yêu cầu idle, HWND hợp lệ và tài nguyên cần dùng đã nạp. Trả ACK STATE cùng runId mới. |
| `CMD_PAUSE` | WPF → AHK | `paused:true` để tạm ngưng, `false` để chạy tiếp cùng runId. Trả ACK STATE. |
| `CMD_STOP` | WPF → AHK | Object rỗng. Dừng timer, tác vụ chờ và input, xóa trạng thái phiên. Lặp lệnh khi đã idle vẫn trả ACK STATE. |
| `CMD_LIST_WINDOWS` | WPF → AHK | Object rỗng. Trả ACK WINDOWS với HWND, tiêu đề và tiến trình. |
| `CMD_BIND_WINDOW` | WPF → AHK | `hwnd` dạng chuỗi số thập phân, null để bỏ khóa. Trả ACK BOUND. |
| `CMD_WINDOW_VISIBILITY` | WPF → AHK | `restore`, `offscreen` hoặc `bottom`. Trả ACK WINDOW_VISIBILITY. |
| `HEARTBEAT` / `HEARTBEAT_ACK` | Hai hướng | Hai đầu gửi ping độc lập và trả pong với `replyTo`. Các gói này không phụ thuộc vòng quét game hay UI thread. |
| `EVENT_TX_UPDATE` | AHK → WPF | `revision`, `runId`, `signalId`, `active`, `payload`. Phát khi bật, tắt hoặc payload đổi. |
| `EVENT_SCAN_PROGRESS` | AHK → WPF | `revision`, `runId`, `stage`, `focus`, `finished`, `lastStep`, `items`. `focus` là khóa mục đang quét hoặc chuỗi rỗng. Mỗi mục chứa `kind`, `name`, `state`, `detail`, `group`. Studio giữ kết quả lượt đã hoàn tất khi hiển thị lượt đang quét. |
| `EVENT_BLOCK_ACTIVE` | AHK → WPF | `revision`, `runId`, `programId`, `stackId`, `blockId`, `state` entered/left. Giữ tập highlight theo stack để hỗ trợ nhiều cụm đồng thời. |
| `EVENT_RUN_STATE` | AHK → WPF | Trạng thái và lý do theo runId. Khi paused, làm mờ highlight. Khi idle hoặc mất phiên, xóa highlight và tín hiệu của runId đó. |
| `CONFIGURE_MATCH_REPORTS` | WPF → AHK | `enabled` kiểu boolean. Trả ACK `MATCH_REPORTS_CONFIGURED` cùng giá trị. |
| `EVENT_MATCH_REPORT_READY` | AHK → WPF | `revision`, `runId`, `reportId`. Báo ảnh và manifest của trận đã được ghi xong trong hàng đợi. |
| `ACK` / `ERROR` | AHK → WPF | Phản hồi gắn với request ID. ERROR có `code`, `message`, `path` JSON Pointer tùy chọn. `replyTo:null` dành cho lỗi phiên khi chưa đọc được ID. |

Sau 5 giây kể từ lần nhận ping/pong hợp lệ cuối cùng, hoặc khi pipe đóng hay PID Studio thoát, AHK hủy phiên, dọn timer/input/capture rồi thoát. WPF cũng ngừng gửi lệnh khi hết hạn hoặc mất pipe. Bước 2 nên gắn engine vào Windows Job Object với kill-on-close để có lớp bảo vệ khi script kẹt trong lời gọi blocking. Watchdog phía engine vẫn cần hoạt động kể cả khi Studio không còn phản hồi. Bước 2 và 3 cần thiết kế thực thi để đọc pipe và timeout vẫn tiến triển khi OCR chạy.

Mở lại kết nối tạo engine và sessionId mới. Studio gửi lại cấu hình rồi chờ người dùng khóa HWND và bấm Bắt đầu. Nếu không thể gửi kịp các sự kiện đã xếp hàng, đóng phiên và làm sạch trạng thái UI để tránh hiển thị một phần chuỗi sự kiện.

Worker chỉ được truyền thư mục hàng đợi qua biến môi trường `WOLVESVILLE_REPORTS`. Worker giữ bitmap chụp trước khi bấm Continue rồi ghi `<reportId>/image.png` trước khi công bố `<reportId>/report.json`. Manifest có ID, mốc UTC epoch mili giây `capturedAtUnixMs` và các giá trị có thể là null gồm `lobbyMs`, `matchMs`, `initialRole`, `finalRole`. Studio đọc cả các báo cáo đã lưu từ phiên trước. URL webhook nằm trong Windows Credential Manager và do Studio dùng trực tiếp khi gửi.

## Kiểm tra ngoài JSON Schema và chuyển đổi

Schema kiểm tra hình dạng từng đối tượng. Bộ kiểm tra C# và AHK ở các bước sau cần áp dụng các ràng buộc ngữ nghĩa giống nhau.

1. Kiểm tra ID trùng, kiểu đích tham chiếu, ID ô duy nhất và vùng nằm trong kích thước client.
2. Kiểm tra cây nhóm, chu trình phụ thuộc, thứ tự luật trước/sau, mục tiêu động và điều kiện an toàn của kỹ năng. Luật chỉ chạy khối phải có program. Luật ảnh/đích đang bật phải có dữ liệu vận hành trước CMD_START.
3. Giới hạn 100 khối mỗi chương trình trên toàn cây, lồng khối tối đa 8 mức dưới gốc, lồng expression tối đa 12 mức, phép toán tương thích kiểu và `Break` nằm trong vòng lặp. Không thực thi chuỗi như mã AHK.
4. Kiểm tra vùng/ảnh bắt buộc, đường dẫn chuẩn hóa dưới Resources kể cả sau khi giải quyết reparse point, PID/HWND, kiểu payload biến đổi và không cho ACK snapshot đã lỗi. Các mục chưa hoàn thiện có thể lưu dưới dạng draft nếu cấu trúc hợp lệ.
5. Khi nhập INI, chuyển tên thành ID ổn định, chuyển A/B/C và chuỗi `@` thành AST, ánh xạ `Depth/Branch/X/Y` sang cây và các cụm. Chuyển wildcard theo ô sang playerSlots. Đọc mã Transmit theo setter/runtime cũ vì thứ tự nhãn và hành vi số trong phiên bản hiện tại có thể khác. Báo những mục thiếu đích hoặc mẫu thay vì tự suy ra tọa độ.

Giao thức v1 ở đây bao phủ đồng bộ và thực thi. Lệnh mở overlay vẽ vùng, chụp mẫu, quét thử và luồng tương tác liên quan của Studio cũ cần đặc tả thêm trước khi thay thế giao thức trong các màn hình đó. Khi chuyển đổi, giữ đường thao tác cũ cho các màn hình chưa có lệnh tương ứng.
