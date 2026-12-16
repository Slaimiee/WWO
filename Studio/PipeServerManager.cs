using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Win32.SafeHandles;

namespace WolvesvilleStudio;

internal sealed class PipeServerManager : IDisposable
{
    private const int MaxFrame = 4 * 1024 * 1024;
    private static readonly JsonSerializerOptions JsonOptions = new() { MaxDepth = 96 };
    private readonly Process engine;
    private readonly NamedPipeServerStream pipe;
    private readonly SafeFileHandle job;
    private readonly string session;
    private readonly string scenarioPath;
    private JsonElement savedConfig;
    private int revision;
    private bool capturePending;
    private bool paused;
    private bool draftPending;
    private readonly HashSet<string> pendingPrograms = new(StringComparer.Ordinal);
    private readonly CancellationTokenSource lifetime = new();
    private readonly SemaphoreSlim writer = new(1);
    private readonly SemaphoreSlim authoringGate = new(1);
    private readonly ConcurrentDictionary<string, TaskCompletionSource<JsonElement>> pending = new();
    private readonly TaskCompletionSource<int> hello = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private int disposed;

    public event Action<JsonElement>? EventReceived;
    public event Action? Disconnected;
    public string ProfileDirectory => Path.GetDirectoryName(scenarioPath)!;
    public string ResourceDirectory => Path.Combine(ProfileDirectory, "Resources");

    private PipeServerManager(Process engine, NamedPipeServerStream pipe, SafeFileHandle job, string session, string directory)
    {
        this.engine = engine;
        this.pipe = pipe;
        this.job = job;
        this.session = session;
        scenarioPath = Path.Combine(directory, "Wolvesville.Studio.json");
    }

    public static async Task<PipeServerManager> StartAsync(string? profileDirectory = null, string? reportDirectory = null)
    {
        var directory = FindProjectRoot() ?? throw new IOException("Không tìm thấy worker trong thư mục Runtime.");
        var profile = profileDirectory ?? DefaultProfilePath(directory);
        Directory.CreateDirectory(profile);

        var session = Guid.NewGuid().ToString("N");
        var name = $"WolvesvilleStudio-{session}";
        var start = new ProcessStartInfo(FindAutoHotkey(directory)) { WorkingDirectory = directory, UseShellExecute = false };
        start.ArgumentList.Add("/ErrorStdOut");
        start.ArgumentList.Add(EngineScript(directory));
        start.ArgumentList.Add(name);
        start.ArgumentList.Add(Environment.ProcessId.ToString());
        var migrateLegacy = !File.Exists(Path.Combine(profile, ScenarioProfileArchive.ProfileFile))
            && (HasLegacyProfile(profile) || (profileDirectory is null && HasLegacyProfile(Path.Combine(directory, "Runtime", "Legacy"))));
        start.Environment["WOLVESVILLE_STUDIO_JSON"] = migrateLegacy ? "0" : "1";
        start.Environment["WOLVESVILLE_LEGACY_DEFAULTS"] = profileDirectory is null ? "1" : "0";
        start.Environment["WOLVESVILLE_RESOURCES"] = Path.Combine(profile, "Resources");
        start.Environment["WOLVESVILLE_PROFILE"] = profile;
        start.Environment.Remove("WOLVESVILLE_REPORTS");
        if (reportDirectory is not null)
            start.Environment["WOLVESVILLE_REPORTS"] = Path.GetFullPath(reportDirectory);

        var server = new NamedPipeServerStream(name, PipeDirection.InOut, 1, PipeTransmissionMode.Byte,
            PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
        SafeFileHandle? job = null;
        Process? process = null;
        PipeServerManager? connection = null;
        try
        {
            job = CreateKillJob();
            process = Process.Start(start) ?? throw new IOException("Không thể khởi chạy AutoHotkey.");
            if (!AssignProcessToJobObject(job, process.SafeHandle))
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
            await server.WaitForConnectionAsync(timeout.Token).ConfigureAwait(false);
            if (!GetNamedPipeClientProcessId(server.SafePipeHandle, out var pid) || pid != process.Id)
                throw new IOException("Tiến trình kết nối Named Pipe không hợp lệ.");
            connection = new PipeServerManager(process, server, job, session, profile);
            _ = Task.Run(connection.ReadAsync);
            if (await connection.hello.Task.WaitAsync(timeout.Token).ConfigureAwait(false) != process.Id)
                throw new IOException("PID gói HELLO không hợp lệ.");
            await connection.SendAsync("READY", new { heartbeatMs = 1000, watchdogMs = 5000 }, timeout.Token).ConfigureAwait(false);
            _ = Task.Run(connection.RunHeartbeatAsync);
            await connection.LoadConfigAsync(timeout.Token).ConfigureAwait(false);
            return connection;
        }
        catch
        {
            if (connection is not null)
                connection.Dispose();
            else
            {
                job?.Dispose();
                if (process is not null)
                {
                    try { if (!process.HasExited) process.Kill(); }
                    catch (InvalidOperationException) { }
                    process.Dispose();
                }
                server.Dispose();
            }
            throw;
        }
    }

    public void GrantForeground() => AllowSetForegroundWindow(engine.Id);

    public async Task<ScenarioAdapter.AuthoringView> RequestSnapshotAsync(ScenarioAdapter.Request request)
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
        await authoringGate.WaitAsync(timeout.Token).ConfigureAwait(false);
        try { return await RequestSnapshotCoreAsync(request, timeout.Token).ConfigureAwait(false); }
        finally { authoringGate.Release(); }
    }

    private async Task<ScenarioAdapter.AuthoringView> RequestSnapshotCoreAsync(
        ScenarioAdapter.Request request, CancellationToken token)
    {
        var rows = request.Rows;
        var command = rows[0];
        if (command is ["deleteSample", var file, var number])
        {
            await SendAsync("DELETE_IMAGE_SAMPLE", new { file, number = int.Parse(number, System.Globalization.CultureInfo.InvariantCulture) }, token);
            return await RequestViewAsync([["view", "control"]], token);
        }
        if (command[0] == "draft")
        {
            var validated = await SendAsync("VALIDATE_PROGRAM", new { program = request.Program!.Value }, token);
            var scenario = JsonNode.Parse(savedConfig.GetRawText())!.AsObject();
            var rule = scenario["rules"]!.AsArray().OfType<JsonObject>()
                .SingleOrDefault(item => item["id"]?.GetValue<string>() == command[1])
                ?? throw new InvalidOperationException("Luật đã thay đổi. Mở lại workspace trước khi lưu.");
            rule["program"] = JsonNode.Parse(validated.GetProperty("program").GetRawText());
            await PersistConfigAsync(JsonSerializer.SerializeToElement(scenario), token);
            draftPending = true;
            pendingPrograms.Add(command[1]);
            return WithDraft(await RequestViewAsync([["do", "program", "inspect", "0"]], token));
        }
        if (draftPending && command[0] == "do" && command[1] != "control")
        {
            var current = await RequestViewAsync([["state"]], token);
            if (current.State is { Status: "idle", Capturing: false })
                await ApplyDraftAsync(token);
        }
        if (command.Length == 4 && command[0] == "do" && command[1] == "control")
        {
            if (command[2] == "stop")
                await SendAsync("CMD_STOP", new { }, token);
            else if (command[2] == "pause")
                await SendAsync("CMD_PAUSE", new { paused = !paused }, token);
            else if (command[2] == "start")
            {
                if (!draftPending)
                    await SaveConfigAsync(token);
                var appliedRevision = await SyncConfigAsync(token);
                using var guard = AcquireProfileGuard();
                await VerifyProfileRevisionAsync(token);
                draftPending = false;
                pendingPrograms.Clear();
                await SendAsync("CMD_START", new { revision = appliedRevision }, token);
            }
            if (command[2] is "stop" or "pause" or "start")
                rows = [["view", "control"]];
        }
        var reply = command is ["do", "program", "save", var target]
            ? ScenarioAdapter.DecodeAuthoringView(await SendAsync("SAVE_PROGRAM", new { target = int.Parse(target, System.Globalization.CultureInfo.InvariantCulture),
                program = request.Program!.Value }, token))
            : await RequestViewAsync(rows, token);
        var state = reply.State;
        paused = state.Status == "paused";
        var capturing = state.Capturing;
        if (draftPending && state.Status == "idle" && !capturing)
        {
            await ApplyDraftAsync(token);
            if (command[0] == "view")
                reply = await RequestViewAsync(rows, token);
        }
        else if (!draftPending && state.Status == "idle"
            && ((command[0] == "do" && command[1] != "control" && !capturing) || (capturePending && !capturing)))
            await SaveConfigAsync(token);
        capturePending = capturing;
        return draftPending ? WithDraft(reply) : reply;
    }

    private async Task ApplyDraftAsync(CancellationToken token)
    {
        await SyncConfigAsync(token);
        draftPending = false;
        pendingPrograms.Clear();
    }

    private Task<int> SyncConfigAsync(CancellationToken token)
    {
        var stored = ScenarioPrograms.ToStorage(JsonNode.Parse(savedConfig.GetRawText())!.AsObject());
        return SendSnapshotAsync(stored, token);
    }

    private async Task<int> SendSnapshotAsync(object scenario, CancellationToken token)
    {
        var expectedRevision = revision;
        var acknowledged = await SendAsync("SYNC_CONFIG", new { revision = expectedRevision, scenario }, token).ConfigureAwait(false);
        if (acknowledged.GetProperty("type").GetString() != "SYNCED"
            || acknowledged.GetProperty("apply").GetString() != "immediate"
            || acknowledged.GetProperty("revision").GetInt32() != expectedRevision)
            throw new IOException("AutoHotkey chưa xác nhận đúng phiên bản kịch bản.");
        return expectedRevision;
    }

    private ScenarioAdapter.AuthoringView WithDraft(ScenarioAdapter.AuthoringView reply)
    {
        var selected = reply.OfKind("program").FirstOrDefault();
        var ruleId = selected?.Text("ruleId") ?? "";
        if (!pendingPrograms.Contains(ruleId))
            return reply;
        var rule = savedConfig.GetProperty("rules").EnumerateArray()
            .Single(item => item.GetProperty("id").GetString() == ruleId);
        var records = reply.Records.Where(item => item.Kind != "instruction").Select(item => item.Kind == "page"
            ? ScenarioAdapter.MakeRecord(item.Kind, item.Id, new { page = item.Text("page"),
                status = "Đã lưu bản nháp. Macro hiện tại vẫn chạy theo cấu hình đã nạp." })
            : item).ToList();
        if (!rule.TryGetProperty("program", out var program))
            return reply with { Records = records };
        foreach (var block in program.EnumerateArray())
        {
            string Field(string key) => block.TryGetProperty(key, out var field) ? field.ToString() : "";
            records.Add(ScenarioAdapter.MakeRecord("instruction", Field("id"), new
            {
                depth = Field("depth"), branch = Field("branch"), kind = Field("kind"), a = Field("a"),
                b = Field("b"), c = Field("c"), x = Field("x"), y = Field("y"), blockId = Field("id")
            }));
        }
        return reply with { Records = records };
    }

    private async Task LoadConfigAsync(CancellationToken token)
    {
        if (File.Exists(scenarioPath))
        {
            using var doc = JsonDocument.Parse(await File.ReadAllBytesAsync(scenarioPath, token).ConfigureAwait(false));
            revision = doc.RootElement.GetProperty("revision").GetInt32();
            var stored = JsonNode.Parse(doc.RootElement.GetProperty("scenario").GetRawText())!.AsObject();
            savedConfig = JsonSerializer.SerializeToElement(ScenarioPrograms.ToRuntime(stored));
        }
        else
            await SaveConfigAsync(token).ConfigureAwait(false);
        // Older snapshots need the engine to assign missing legacy IDs before we can send a tree.
        if (savedConfig.GetProperty("rules").EnumerateArray().All(rule => rule.TryGetProperty("id", out _)
            && (!rule.TryGetProperty("program", out var blocks) || blocks.EnumerateArray().All(block => block.TryGetProperty("id", out _)))))
            await SyncConfigAsync(token).ConfigureAwait(false);
        else
            await SendSnapshotAsync(savedConfig, token).ConfigureAwait(false);
        await SaveConfigAsync(token).ConfigureAwait(false);
    }

    private async Task SaveConfigAsync(CancellationToken token)
    {
        var exported = await SendAsync("READ_CONFIG", new { }, token).ConfigureAwait(false);
        await PersistConfigAsync(exported.GetProperty("config"), token).ConfigureAwait(false);
    }

    private async Task PersistConfigAsync(JsonElement config, CancellationToken token)
    {
        using var guard = AcquireProfileGuard();
        await VerifyProfileRevisionAsync(token).ConfigureAwait(false);
        if (savedConfig.ValueKind != JsonValueKind.Undefined && JsonElement.DeepEquals(config, savedConfig))
            return;
        var next = checked(revision + 1);
        var temporary = scenarioPath + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            var stored = ScenarioPrograms.ToStorage(JsonNode.Parse(config.GetRawText())!.AsObject());
            await File.WriteAllBytesAsync(temporary, JsonSerializer.SerializeToUtf8Bytes(new { revision = next, scenario = stored },
                new JsonSerializerOptions { WriteIndented = true, MaxDepth = 96 }), token).ConfigureAwait(false);
            File.Move(temporary, scenarioPath, overwrite: true);
            revision = next;
            savedConfig = config.Clone();
        }
        finally { File.Delete(temporary); }
    }

    private FileStream AcquireProfileGuard() =>
        new(scenarioPath + ".lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);

    private async Task VerifyProfileRevisionAsync(CancellationToken token)
    {
        if (!File.Exists(scenarioPath) && revision == 0)
            return;
        if (!File.Exists(scenarioPath))
            throw new IOException("Tệp kịch bản đã được chuyển hoặc xóa. Mở lại Studio trước khi chạy.");
        using var current = JsonDocument.Parse(await File.ReadAllBytesAsync(scenarioPath, token).ConfigureAwait(false));
        if (current.RootElement.GetProperty("revision").GetInt32() != revision)
            throw new IOException("Kịch bản đã được sửa trong một Studio khác. Mở lại Studio để nạp phiên bản mới.");
    }

    private async Task<ScenarioAdapter.AuthoringView> RequestViewAsync(string[][] rows, CancellationToken token)
    {
        var command = rows[0];
        if (command[0] is "state" or "view")
            return ScenarioAdapter.DecodeAuthoringView(await SendAsync("GET_AUTHORING_VIEW", new { page = command[0] == "state" ? "state" : command[1] }, token));
        var fields = rows.Skip(1).Where(row => row[0] != "target" || command[1] != "blocks")
            .ToDictionary(row => row[0], row => row[1]);
        var target = command[1] == "blocks" && rows.Length > 1 ? rows[1][1] : "";
        return ScenarioAdapter.DecodeAuthoringView(await SendAsync("EDIT_AUTHORING_ITEM", new { page = command[1], action = command[2],
            index = int.Parse(command[3], System.Globalization.CultureInfo.InvariantCulture), target, fields }, token));
    }

    public async Task<JsonElement> SendAsync(string type, object body, CancellationToken cancellationToken)
    {
        var id = Guid.NewGuid().ToString("N");
        var result = new TaskCompletionSource<JsonElement>(TaskCreationOptions.RunContinuationsAsynchronously);
        pending[id] = result;
        try
        {
            await WriteAsync(new { v = 1, type, sessionId = session, id, body }, cancellationToken)
                .WaitAsync(cancellationToken).ConfigureAwait(false);
            return await result.Task.WaitAsync(cancellationToken).ConfigureAwait(false);
        }
        finally { pending.TryRemove(id, out _); }
    }

    private async Task WriteAsync(object message, CancellationToken cancellationToken)
    {
        var json = JsonSerializer.SerializeToUtf8Bytes(message, JsonOptions);
        if (json.Length > MaxFrame)
            throw new IOException("Gói Named Pipe vượt 4 MiB.");
        var frame = new byte[json.Length + 1];
        json.CopyTo(frame, 0);
        frame[^1] = (byte)'\n';
        await writer.WaitAsync(cancellationToken).ConfigureAwait(false);
        try { await pipe.WriteAsync(frame, lifetime.Token).ConfigureAwait(false); }
        finally { writer.Release(); }
    }

    private async Task ReadAsync()
    {
        try
        {
            using var frame = new MemoryStream();
            var buffer = new byte[8192];
            while (!lifetime.IsCancellationRequested)
            {
                var count = await pipe.ReadAsync(buffer, lifetime.Token).ConfigureAwait(false);
                if (count == 0)
                    throw new IOException("AutoHotkey đã đóng kết nối.");
                var offset = 0;
                while (offset < count)
                {
                    var newline = Array.IndexOf(buffer, (byte)'\n', offset, count - offset);
                    var length = (newline < 0 ? count : newline) - offset;
                    if (frame.Length + length > MaxFrame)
                        throw new IOException("Gói từ AutoHotkey vượt 4 MiB.");
                    frame.Write(buffer, offset, length);
                    if (newline < 0)
                        break;
                    using var document = JsonDocument.Parse(frame.GetBuffer().AsMemory(0, (int)frame.Length),
                        new JsonDocumentOptions { MaxDepth = 96, AllowDuplicateProperties = false });
                    await DispatchAsync(document.RootElement).ConfigureAwait(false);
                    frame.SetLength(0);
                    offset = newline + 1;
                }
            }
        }
        catch (Exception ex)
        {
            var error = new IOException("Mất kết nối với AutoHotkey.", ex);
            hello.TrySetException(error);
            foreach (var result in pending.Values)
                result.TrySetException(error);
            Dispose();
        }
    }

    private async Task DispatchAsync(JsonElement message)
    {
        if (message.GetProperty("v").GetInt32() != 1 || message.GetProperty("sessionId").GetString() != session)
            throw new IOException("Gói Named Pipe sai phiên hoặc sai phiên bản.");

        var type = message.GetProperty("type").GetString();
        var body = message.GetProperty("body");
        switch (type)
        {
            case "HELLO":
                hello.TrySetResult(body.GetProperty("pid").GetInt32());
                break;
            case "HEARTBEAT":
                await WriteAsync(new { v = 1, type = "HEARTBEAT_ACK", sessionId = session,
                    replyTo = message.GetProperty("id").GetString(), body = new { } }, lifetime.Token).ConfigureAwait(false);
                break;
            case "ACK" or "ERROR" or "HEARTBEAT_ACK":
                var key = message.GetProperty("replyTo").GetString();
                if (key is not null && pending.TryGetValue(key, out var result))
                {
                    if (type == "ERROR")
                        result.TrySetException(new InvalidOperationException(body.GetProperty("message").GetString()));
                    else
                        result.TrySetResult(body.Clone());
                }
                break;
            case "EVENT_TX_UPDATE" or "EVENT_BLOCK_ACTIVE" or "EVENT_RUN_STATE" or "EVENT_RECOGNITION_DIAGNOSTIC"
                or "EVENT_RECORD_FRAME" or "EVENT_RECORD_STOPPED" or "EVENT_GROUP_UPDATE" or "EVENT_SCAN_PROGRESS"
                or "EVENT_MATCH_REPORT_READY" or "EVENT_MATCH_OVERVIEW":
                EventReceived?.Invoke(message.Clone());
                break;
        }
    }

    public string RecordingPath(string relative) => Path.Combine(Path.GetDirectoryName(scenarioPath)!,
        relative.Replace('/', Path.DirectorySeparatorChar));

    public async Task<JsonElement> ImportRecordingAsync(object body, CancellationToken token)
    {
        await authoringGate.WaitAsync(token).ConfigureAwait(false);
        try
        {
            var result = await SendAsync("IMPORT_RECORD_FRAME", body, token).ConfigureAwait(false);
            await SaveConfigAsync(token).ConfigureAwait(false);
            return result;
        }
        finally { authoringGate.Release(); }
    }

    private async Task RunHeartbeatAsync()
    {
        try
        {
            using var timer = new PeriodicTimer(TimeSpan.FromSeconds(1));
            while (await timer.WaitForNextTickAsync(lifetime.Token).ConfigureAwait(false))
            {
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
                timeout.CancelAfter(TimeSpan.FromSeconds(5));
                try { await SendAsync("HEARTBEAT", new { }, timeout.Token).ConfigureAwait(false); }
                catch (OperationCanceledException) when (!lifetime.IsCancellationRequested) { }
            }
        }
        catch (OperationCanceledException) when (lifetime.IsCancellationRequested) { }
        catch (Exception) { Dispose(); }
    }

    internal static string EngineScript(string root) => Path.Combine(root, "Runtime", "wolvesville-studio-engine.ahk");

    internal static bool HasLegacyProfile(string directory) =>
        File.Exists(Path.Combine(directory, "Wolvesville.ini")) || File.Exists(Path.Combine(directory, "Wolvesville-setup.ini"));

    internal static string? FindProjectRoot()
    {
        if (PackagedRuntime.Root is { } bundled)
            return bundled;
        var directory = new DirectoryInfo(AppContext.BaseDirectory);
        while (directory is not null && !File.Exists(EngineScript(directory.FullName)))
            directory = directory.Parent;
        return directory?.FullName;
    }

    internal static string DefaultProfilePath(string projectRoot) =>
        PackagedRuntime.IsBundled ? PackagedRuntime.ProfilePath : projectRoot;

    internal static string FindAutoHotkey(string rootDirectory)
    {
        var configured = Environment.GetEnvironmentVariable("WOLVESVILLE_AHK");
        if (!string.IsNullOrWhiteSpace(configured) && File.Exists(configured))
            return configured;
        var portable = Path.Combine(rootDirectory, "Runtime", "AutoHotkey64.exe");
        if (File.Exists(portable))
            return portable;
        var roots = new[]
        {
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs")
        };
        foreach (var root in roots.Where(root => !string.IsNullOrWhiteSpace(root)))
            foreach (var name in new[] { "AutoHotkey64.exe", "AutoHotkey32.exe", "AutoHotkey.exe" })
            {
                var candidate = Path.Combine(root, "AutoHotkey", "v2", name);
                if (File.Exists(candidate))
                    return candidate;
            }
        throw new FileNotFoundException("Không tìm thấy AutoHotkey v2. Đặt WOLVESVILLE_AHK tới file AutoHotkey v2 nếu dùng bản portable.");
    }

    private static SafeFileHandle CreateKillJob()
    {
        var handle = CreateJobObject(IntPtr.Zero, null);
        if (handle.IsInvalid)
            throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        var info = new JobExtended { Basic = new JobBasic { LimitFlags = 0x2000 } };
        if (SetInformationJobObject(handle, 9, ref info, (uint)Marshal.SizeOf<JobExtended>()))
            return handle;
        var error = Marshal.GetLastWin32Error();
        handle.Dispose();
        throw new System.ComponentModel.Win32Exception(error);
    }

    [StructLayout(LayoutKind.Sequential)] private struct JobBasic
    {
        public long ProcessUserTime, JobUserTime;
        public uint LimitFlags;
        public nuint MinimumWorkingSet, MaximumWorkingSet;
        public uint ActiveProcessLimit;
        public nuint Affinity;
        public uint PriorityClass, SchedulingClass;
    }

    [StructLayout(LayoutKind.Sequential)] private struct JobExtended
    {
        public JobBasic Basic;
        public ulong ReadOps, WriteOps, OtherOps, ReadBytes, WriteBytes, OtherBytes;
        public nuint ProcessMemoryLimit, JobMemoryLimit, PeakProcessMemory, PeakJobMemory;
    }

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern SafeFileHandle CreateJobObject(IntPtr attributes, string? name);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetInformationJobObject(SafeFileHandle handle, int type, ref JobExtended info, uint size);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool AssignProcessToJobObject(SafeFileHandle job, SafeProcessHandle process);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetNamedPipeClientProcessId(SafePipeHandle pipe, out uint pid);
    [DllImport("user32.dll")]
    private static extern bool AllowSetForegroundWindow(int processId);

    public void Dispose()
    {
        if (Interlocked.Exchange(ref disposed, 1) != 0)
            return;
        lifetime.Cancel();
        foreach (var result in pending.Values)
            result.TrySetException(new IOException("Đã đóng kết nối với AutoHotkey."));
        pipe.Dispose();
        try { engine.WaitForExit(350); }
        catch (InvalidOperationException) { }
        job.Dispose();
        engine.Dispose();
        Disconnected?.Invoke();
    }
}
