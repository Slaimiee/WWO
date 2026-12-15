using System.IO;
using System.Net.Http;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;

namespace WolvesvilleStudio;

public partial class MainWindow
{
    private static string MatchReportDirectory => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Wolvesville Studio", "MatchReports");
    private static readonly HttpClient ReportHttp = new(new SocketsHttpHandler
    {
        AllowAutoRedirect = false,
        UseCookies = false
    }) { Timeout = Timeout.InfiniteTimeSpan };

    private readonly CancellationTokenSource reportLifetime = new();
    private readonly SemaphoreSlim reportWake = new(0, 1);
    private readonly object reportSettingsLock = new();
    private CancellationTokenSource reportDelivery = new();
    private MatchReportSettings reportSettings = new(false, null);
    private string reportSettingsStatus = "";
    private TextBlock? reportStatusView;
    private bool savingReportSettings;

    private void StartReportQueue()
    {
        try { reportSettings = MatchReportSettings.Load(); }
        catch (System.ComponentModel.Win32Exception)
        {
            reportSettingsStatus = "Không đọc được thiết lập báo cáo từ kho thông tin xác thực Windows.";
            AppendMonitorProblem(reportSettingsStatus);
        }
        _ = Task.Run(ReportQueueLoop);
    }

    private void StopReportQueue()
    {
        reportLifetime.Cancel();
        lock (reportSettingsLock)
            reportDelivery.Cancel();
    }

    private async Task ReportQueueLoop()
    {
        var queue = new DiscordReportQueue(MatchReportDirectory, ReportHttp, message =>
        {
            _ = Dispatcher.InvokeAsync(() =>
            {
                if (!closing)
                    AppendMonitorEntry(message, throttle: true);
            });
        });
        var token = reportLifetime.Token;
        while (!token.IsCancellationRequested)
        {
            Uri? webhook;
            CancellationTokenSource pass;
            lock (reportSettingsLock)
            {
                webhook = reportSettings.Enabled ? reportSettings.Webhook : null;
                pass = CancellationTokenSource.CreateLinkedTokenSource(token, reportDelivery.Token);
            }
            using (pass)
            {
                try { await queue.PumpAsync(webhook, pass.Token); }
                catch (OperationCanceledException) when (pass.IsCancellationRequested) { }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                {
                    _ = Dispatcher.InvokeAsync(() =>
                    {
                        if (!closing)
                            AppendMonitorProblem("Không truy cập được thư mục báo cáo Discord đang chờ.");
                    });
                }
            }
            try { await reportWake.WaitAsync(TimeSpan.FromSeconds(5), token); }
            catch (OperationCanceledException) when (token.IsCancellationRequested) { break; }
        }
    }

    private void WakeReportQueue()
    {
        if (reportWake.CurrentCount == 0)
            reportWake.Release();
    }

    private void RenderMatchReportSettings()
    {
        var card = Card("Báo cáo sau trận qua Discord");
        var enabled = new CheckBox
        {
            Content = "Gửi ảnh kết quả có chat, thời gian và vai trò",
            IsChecked = reportSettings.Enabled,
            Margin = new Thickness(0, 2, 0, 8)
        };
        card.Children.Add(enabled);
        var label = Caption();
        label.Text = "URL webhook Discord";
        card.Children.Add(label);
        var url = new PasswordBox { MinHeight = 34, MaxLength = 512, Margin = new Thickness(0, 4, 0, 6) };
        AutomationProperties.SetName(url, label.Text);
        card.Children.Add(url);
        var hint = Caption();
        hint.Text = reportSettings.Webhook is null
            ? "Nhập URL webhook của kênh nhận báo cáo."
            : StoredWebhookHint;
        card.Children.Add(hint);
        var save = BlockButton("Lưu báo cáo Discord", async () =>
        {
            await SaveMatchReportSettings(enabled.IsChecked == true, url);
            if (url.Password.Length == 0 && reportSettings.Webhook is not null)
                hint.Text = StoredWebhookHint;
        });
        save.HorizontalAlignment = HorizontalAlignment.Left;
        card.Children.Add(save);
        reportStatusView = Caption();
        reportStatusView.Text = reportSettingsStatus;
        reportStatusView.TextWrapping = TextWrapping.Wrap;
        card.Children.Add(reportStatusView);
    }

    private const string StoredWebhookHint =
        "Để trống để dùng URL đã lưu trong Windows. URL đang dùng áp dụng cho cả báo cáo chờ gửi.";

    private void SetReportSettingsStatus(string message)
    {
        reportSettingsStatus = message;
        if (reportStatusView is not null)
            reportStatusView.Text = message;
    }

    private async Task SaveMatchReportSettings(bool enabled, PasswordBox url)
    {
        if (savingReportSettings)
            return;
        if (busy || stoppingRun)
        {
            SetReportSettingsStatus("Chờ thao tác Studio hiện tại hoàn tất rồi lưu lại.");
            return;
        }
        var webhook = reportSettings.Webhook;
        if (url.Password.Length > 0 && !MatchReportSettings.TryWebhook(url.Password, out webhook))
        {
            SetReportSettingsStatus("URL không hợp lệ. Dùng đường dẫn HTTPS của webhook Discord.");
            return;
        }
        if (enabled && webhook is null)
        {
            SetReportSettingsStatus("Nhập URL webhook để bật gửi báo cáo.");
            return;
        }

        savingReportSettings = true;
        var next = new MatchReportSettings(enabled, webhook);
        try
        {
            if (webhook is not null)
                next.Save();
            lock (reportSettingsLock)
            {
                if (next != reportSettings)
                {
                    reportDelivery.Cancel();
                    reportDelivery.Dispose();
                    reportDelivery = new CancellationTokenSource();
                }
                reportSettings = next;
            }
            url.Clear();
            WakeReportQueue();
            if (connection is { } worker)
                await ConfigureReports(worker, enabled);
            SetReportSettingsStatus(enabled ? "Đã bật gửi báo cáo sau trận." : "Đã tắt gửi báo cáo sau trận.");
        }
        catch (System.ComponentModel.Win32Exception)
        {
            SetReportSettingsStatus("Không lưu được URL vào kho thông tin xác thực Windows.");
        }
        catch (Exception ex) when (ex is IOException or InvalidOperationException or OperationCanceledException)
        {
            SetReportSettingsStatus("Đã lưu thiết lập. Worker chưa xác nhận, hãy kết nối lại hồ sơ.");
        }
        finally { savingReportSettings = false; }
    }

    private static async Task ConfigureReports(PipeServerManager worker, bool enabled)
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(6));
        var reply = await worker.SendAsync("CONFIGURE_MATCH_REPORTS", new { enabled }, timeout.Token);
        if (!reply.TryGetProperty("enabled", out var value) || value.ValueKind !=
            (enabled ? System.Text.Json.JsonValueKind.True : System.Text.Json.JsonValueKind.False))
            throw new InvalidOperationException("Worker chưa xác nhận cấu hình báo cáo.");
    }
}
