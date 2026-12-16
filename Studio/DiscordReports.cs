using System.IO;
using System.Globalization;
using System.Net;
using System.Net.Http;
using System.Text.Json;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Threading;

namespace WolvesvilleStudio;

public partial class MainWindow
{
    private static string DefaultMatchReportDirectory => Path.Combine(PackagedRuntime.DataRoot, "MatchReports");
    private readonly string matchReportDirectory;
    private static readonly HttpClient ReportHttp = new(new SocketsHttpHandler
    {
        AllowAutoRedirect = false,
        ConnectTimeout = TimeSpan.FromSeconds(8),
        UseCookies = false
    }) { Timeout = Timeout.InfiniteTimeSpan };

    private readonly CancellationTokenSource reportLifetime = new();
    private readonly SessionOverviewJournal overview;
    private readonly DispatcherTimer overviewTimer = new() { Interval = TimeSpan.FromSeconds(2) };
    private readonly SemaphoreSlim reportWake = new(0, 1);
    private readonly object reportSettingsLock = new();
    private CancellationTokenSource reportDelivery = new();
    private MatchReportSettings reportSettings = new(false, null);
    private string reportSettingsStatus = "";
    private string reportDeliveryStatus = "";
    private TextBlock? reportStatusView;
    private TextBlock? reportDeliveryView;
    private bool savingReportSettings;
    private bool checkingWebhook;

    private void StartReportQueue()
    {
        try { reportSettings = MatchReportSettings.Load(); }
        catch (System.ComponentModel.Win32Exception)
        {
            reportSettingsStatus = "Không đọc được thiết lập báo cáo từ kho thông tin xác thực Windows.";
            AppendMonitorProblem(reportSettingsStatus);
        }
        TrackOverview(overview.LoadInterval);
        if (reportSettings.Enabled)
            TrackOverview(() => { if (overview.RecoverInterrupted()) WakeReportQueue(); });
        overviewTimer.Tick += (_, _) =>
        {
            if (reportSettings.Enabled)
                TrackOverview(() => { if (overview.Tick()) WakeReportQueue(); });
        };
        overviewTimer.Start();
        _ = Task.Run(ReportQueueLoop);
    }

    private void StopReportQueue()
    {
        overviewTimer.Stop();
        TrackOverview(() => overview.Finish(interrupted: false));
        overview.Dispose();
        reportLifetime.Cancel();
        lock (reportSettingsLock)
            reportDelivery.Cancel();
    }

    private async Task ReportQueueLoop()
    {
        var queue = new DiscordReportQueue(matchReportDirectory, ReportHttp, message =>
        {
            _ = Dispatcher.InvokeAsync(() =>
            {
                if (!closing)
                    SetReportDeliveryStatus(message);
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
                            SetReportDeliveryStatus("Không truy cập được thư mục báo cáo Discord đang chờ.");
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
        var schedule = Card("Tổng quan phiên định kỳ");
        var scheduleLabel = Caption();
        scheduleLabel.Text = "Số phút macro thực chạy giữa hai báo cáo";
        schedule.Children.Add(scheduleLabel);
        var minutes = new TextBox { Text = overview.IntervalMinutes.ToString(CultureInfo.InvariantCulture),
            MaxLength = 10, Width = 108, Margin = new Thickness(0, 0, 8, 4) };
        AutomationProperties.SetName(minutes, scheduleLabel.Text);
        AutomationProperties.SetAutomationId(minutes, "OverviewIntervalMinutes");
        var scheduleActions = new WrapPanel { Margin = new Thickness(0, 6, 0, 0) };
        scheduleActions.Children.Add(minutes);
        var scheduleStatus = Caption();
        scheduleStatus.TextWrapping = TextWrapping.Wrap;
        scheduleActions.Children.Add(BlockButton("Lưu khoảng gửi", () =>
        {
            if (!int.TryParse(minutes.Text, NumberStyles.None, CultureInfo.InvariantCulture, out var interval) || interval <= 0)
            {
                scheduleStatus.Text = "Nhập số phút nguyên lớn hơn 0.";
                minutes.Focus();
            }
            else if (TrackOverview(() => overview.SetInterval(interval)))
                scheduleStatus.Text = $"Đã lưu khoảng gửi {interval:N0} phút.";
            else
                scheduleStatus.Text = "Không lưu được khoảng gửi. Kiểm tra quyền truy cập thư mục báo cáo.";
            return Task.CompletedTask;
        }));
        schedule.Children.Add(scheduleActions);
        schedule.Children.Add(scheduleStatus);
        var outcomeHint = Caption();
        outcomeHint.Text = "Victory và Defeat dùng tiêu đề trước Continue trong vùng result-title hoặc result.";
        outcomeHint.TextWrapping = TextWrapping.Wrap;
        schedule.Children.Add(outcomeHint);

        var card = Card("Kênh nhận báo cáo Discord");
        var enabled = new CheckBox
        {
            Content = "Bật gửi tổng quan phiên và ảnh kết quả có chat",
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
        var actions = new WrapPanel();
        actions.Children.Add(save);
        actions.Children.Add(BlockButton("Kiểm tra webhook", () => CheckReportWebhook(url.Password)));
        card.Children.Add(actions);
        reportStatusView = Caption();
        reportStatusView.Text = reportSettingsStatus;
        reportStatusView.TextWrapping = TextWrapping.Wrap;
        card.Children.Add(reportStatusView);
        reportDeliveryView = Caption();
        reportDeliveryView.Text = reportDeliveryStatus;
        reportDeliveryView.TextWrapping = TextWrapping.Wrap;
        card.Children.Add(reportDeliveryView);
    }

    private bool TrackOverview(Action action)
    {
        try
        {
            action();
            return true;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException)
        {
            SetReportDeliveryStatus("Không truy cập được dữ liệu tổng quan phiên.");
            return false;
        }
    }

    private void ObserveOverview(JsonElement message)
    {
        if (!reportSettings.Enabled)
            return;
        var body = message.GetProperty("body");
        var runId = body.GetProperty("runId").GetString()!;
        if (message.GetProperty("type").GetString() == "EVENT_RUN_STATE")
            TrackOverview(() => overview.ObserveRun(runId, body.GetProperty("state").GetString()!));
        else
            TrackOverview(() => overview.ObserveMatch(runId, body.GetProperty("matchId").GetString()!,
                body.GetProperty("result").GetString()!));
    }

    private const string StoredWebhookHint =
        "Để trống để dùng URL đã lưu trong Windows. URL đang dùng áp dụng cho cả báo cáo chờ gửi.";

    private void SetReportSettingsStatus(string message)
    {
        reportSettingsStatus = message;
        if (reportStatusView is not null)
            reportStatusView.Text = message;
    }

    private void SetReportDeliveryStatus(string message)
    {
        reportDeliveryStatus = message;
        if (reportDeliveryView is not null)
            reportDeliveryView.Text = message;
    }

    private async Task CheckReportWebhook(string input)
    {
        if (checkingWebhook)
            return;
        var webhook = reportSettings.Webhook;
        if ((input.Length > 0 && !MatchReportSettings.TryWebhook(input, out webhook)) || webhook is null)
        {
            SetReportSettingsStatus("Nhập URL webhook Discord hợp lệ để kiểm tra.");
            return;
        }

        checkingWebhook = true;
        SetReportSettingsStatus("Đang kiểm tra kết nối webhook…");
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(reportLifetime.Token);
        timeout.CancelAfter(TimeSpan.FromSeconds(10));
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, webhook);
            request.Headers.UserAgent.ParseAdd(DiscordReportQueue.UserAgent);
            using var response = await ReportHttp.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, timeout.Token);
            SetReportSettingsStatus(response.StatusCode == HttpStatusCode.OK
                ? "Discord đã xác nhận URL webhook. Lượt kiểm tra này không đăng tin."
                : DiscordReportQueue.DescribeStatus(response.StatusCode));
        }
        catch (HttpRequestException error)
        {
            SetReportSettingsStatus(DiscordReportQueue.DescribeNetwork(error));
        }
        catch (OperationCanceledException) when (timeout.IsCancellationRequested)
        {
            if (!closing)
                SetReportSettingsStatus("Hết thời gian chờ khi kiểm tra kết nối tới Discord.");
        }
        finally { checkingWebhook = false; }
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
            if (!enabled)
                TrackOverview(() => overview.Finish(interrupted: false));
            else
            {
                TrackOverview(() => { if (overview.RecoverInterrupted()) WakeReportQueue(); });
                if (workspaceRunId is { Length: > 0 } active && running)
                    TrackOverview(() => overview.ObserveRun(active, workspacePaused ? "paused" : "running"));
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
