using System.Text.Json;
using System.Windows;

namespace WolvesvilleStudio;

public partial class MainWindow
{
    private bool recording;
    private bool reviewingRecording;
    private WindowState beforeRecording;
    private string? recordingId;
    private readonly List<RecordedFrame> recordingFrames = [];

    private async Task StartRecordingAsync(bool captureText)
    {
        if (connection is null || busy || recording || running || reviewingRecording)
            return;
        recording = true;
        recordingId = null;
        recordingFrames.Clear();
        beforeRecording = WindowState;
        try
        {
            connection.GrantForeground();
            CloseHelpCard();
            WindowState = WindowState.Minimized;
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
            var started = await connection.SendAsync("CMD_START_RECORD", new { captureText }, timeout.Token);
            if (recording)
                recordingId = started.GetProperty("sessionId").GetString();
        }
        catch (Exception ex)
        {
            RestoreAfterRecording();
            ShowNotice(ex.Message, error: true);
        }
    }

    private async Task StopRecordingAsync()
    {
        if (!recording || connection is null)
            return;
        try
        {
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
            await connection.SendAsync("CMD_STOP_RECORD", new { }, timeout.Token);
        }
        catch (Exception ex)
        {
            RestoreAfterRecording();
            ShowNotice(ex.Message, error: true);
        }
    }

    private async Task HandleRecordingEvent(JsonElement message)
    {
        if (closing || !recording || connection is null)
            return;
        var body = message.GetProperty("body");
        var sessionId = body.GetProperty("sessionId").GetString()!;
        if (recordingId is not null && recordingId != sessionId)
            return;
        recordingId = sessionId;
        if (message.GetProperty("type").GetString() == "EVENT_RECORD_FRAME")
        {
            var frame = RecordedFrame.Read(body);
            if (frame.FrameIndex == recordingFrames.Count + 1)
                recordingFrames.Add(frame);
            return;
        }

        RestoreAfterRecording();
        var reason = body.GetProperty("reason").GetString();
        var notice = reason switch
        {
            "targetLost" => "Đã dừng ghi vì mất cửa sổ đích.",
            "writeError" => "Đã dừng vì không ghi được ảnh. Các ảnh ghi trước đó vẫn có thể xem.",
            "limit" => "Đã dừng khi đạt giới hạn ghi.",
            _ => ""
        };
        var transport = connection;
        try
        {
            if (recordingFrames.Count == 0)
            {
                ShowNotice(notice.Length > 0 ? notice : "Chưa có thao tác nào được ghi. Đợi khung hình đầu rồi thao tác trong cửa sổ đã khóa.");
                return;
            }

            reviewingRecording = true;
            var view = await transport.RequestSnapshotAsync(new ScenarioAdapter.Request([["view", "blocks"]]));
            if (closing || connection != transport)
                return;
            var groups = view.OfKind("blockGroup").Select(row => row.Text("name"));
            var signals = view.OfKind("blockTransmit").Select(row => row.Text("name"));
            var extractor = new RecordingExtractorWindow(transport, sessionId, recordingFrames, groups, signals) { Owner = this };
            extractor.ShowDialog();
            if (extractor.LastComponent is { } component)
            {
                blockSection = component switch { "rule" => "rules", "transmit" or "groupStep" => "groups", _ => "flow" };
                await ShowPage("blocks");
                ShowNotice(component == "rule" ? "Đã tạo luật từ bản ghi. Mở luật để kiểm tra rồi bật khi sẵn sàng."
                    : component == "transmit" ? "Đã tạo tín hiệu nhận diện từ bản ghi."
                    : component == "groupStep" ? "Đã thêm bước từ bản ghi vào nhóm đã chọn."
                    : "Đã thêm bước từ bản ghi vào Luồng phòng.");
            }
            if (notice.Length > 0)
                ShowNotice(notice);
        }
        catch (Exception ex) { ShowNotice(ex.Message, error: true); }
        finally
        {
            try
            {
                using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(4));
                await transport.SendAsync("CMD_DISCARD_RECORD", new { }, timeout.Token);
            }
            catch (Exception ex) { if (!closing) ShowNotice(ex.Message, error: true); }
            reviewingRecording = false;
            recordingFrames.Clear();
        }
    }

    private void RestoreAfterRecording()
    {
        if (!recording)
            return;
        recording = false;
        recordingId = null;
        if (!closing)
        {
            WindowState = beforeRecording;
            Activate();
        }
    }
}
