# WWO

## Chạy trên Windows x64

Bản portable nằm ở `artifacts/portable/WolvesvilleStudio.exe` sau khi đóng gói. Mở file này trực tiếp. Gói chứa .NET Desktop và AutoHotkey v2. Lần chạy đầu giải nén worker vào `%LOCALAPPDATA%\Wolvesville Studio\RuntimeCache` và tạo hồ sơ ở `%LOCALAPPDATA%\Wolvesville Studio\Profile`. Có thể đặt `WOLVESVILLE_DATA_DIR` để chọn thư mục dữ liệu khác. Bản portable mở hồ sơ mới. Để chuyển hồ sơ đã có, dùng **Xuất hồ sơ** trên bản cũ rồi **Nhập hồ sơ** trên bản portable.

Đóng gói từ source trên máy có .NET SDK:

    pwsh -File scripts/Publish-StudioPortable.ps1

Script kiểm SHA-256 của ZIP AutoHotkey và đưa binary, giấy phép cùng mã nguồn tương ứng vào gói. [AutoHotkey v2.0.34](https://github.com/AutoHotkey/AutoHotkey/releases/tag/v2.0.34) · [Đóng gói .NET single-file](https://learn.microsoft.com/en-us/dotnet/core/deploying/single-file/overview)

Khi phát triển từ source, mở `Wolvesville-Studio.cmd`. C# nằm ở `Studio/`, worker AHK nằm ở `Runtime/`. Khi chọn hồ sơ INI cũ trong Studio, lần mở đầu tạo `Wolvesville.Studio.json` trong thư mục đó và giữ INI gốc. Các lần sau ưu tiên JSON.

## Tài liệu kỹ thuật

- [Bước 1 · Kịch bản JSON và giao thức Named Pipe](docs/config-and-pipe-v1.md)
- [JSON Schema kịch bản](docs/scenario.schema.json) và [JSON Schema gói tin](docs/pipe.schema.json)
- [Kịch bản ví dụ](docs/scenario.example.json) và [phiên giao tiếp mẫu](docs/pipe.example.jsonl)
- [Schema của tệp Studio đang lưu](docs/studio-storage.schema.json)
