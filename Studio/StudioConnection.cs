using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Text;

namespace WolvesvilleStudio;

internal sealed class StudioConnection : IDisposable
{
    private readonly Process engine;
    private readonly NamedPipeClientStream pipe;

    private StudioConnection(Process engine, NamedPipeClientStream pipe)
    {
        this.engine = engine;
        this.pipe = pipe;
    }

    public static async Task<StudioConnection> StartAsync()
    {
        var directory = new DirectoryInfo(AppContext.BaseDirectory);
        while (directory is not null && !File.Exists(Path.Combine(directory.FullName, "wolvesville-studio-engine.ahk")))
            directory = directory.Parent;
        if (directory is null)
            throw new IOException("Không tìm thấy wolvesville-studio-engine.ahk cạnh thư mục Studio.");

        var name = $"WolvesvilleStudio-{Guid.NewGuid():N}";
        var start = new ProcessStartInfo(FindAutoHotkey()) { WorkingDirectory = directory.FullName, UseShellExecute = false };
        start.ArgumentList.Add("/ErrorStdOut");
        start.ArgumentList.Add(Path.Combine(directory.FullName, "wolvesville-studio-engine.ahk"));
        start.ArgumentList.Add(name);
        start.ArgumentList.Add(Environment.ProcessId.ToString());
        var engine = Process.Start(start) ?? throw new IOException("Không thể khởi chạy AutoHotkey.");
        var pipe = new NamedPipeClientStream(".", name, PipeDirection.InOut, PipeOptions.Asynchronous);
        try
        {
            await pipe.ConnectAsync(8000);
            pipe.ReadMode = PipeTransmissionMode.Message;
            return new StudioConnection(engine, pipe);
        }
        catch
        {
            pipe.Dispose();
            engine.Dispose();
            throw;
        }
    }

    public void GrantForeground() => AllowSetForegroundWindow(engine.Id);

    public async Task<List<string[]>> RequestAsync(params string[][] rows)
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
        var request = string.Join('\n', rows.Select(row => string.Join('\t', row.Select(Encode))));
        await pipe.WriteAsync(Encoding.UTF8.GetBytes(request), timeout.Token);
        using var reply = new MemoryStream();
        var buffer = new byte[8192];
        do
        {
            var count = await pipe.ReadAsync(buffer, timeout.Token);
            if (count == 0)
                throw new IOException("AutoHotkey đã đóng kết nối.");
            reply.Write(buffer, 0, count);
        } while (!pipe.IsMessageComplete);
        var records = Encoding.UTF8.GetString(reply.ToArray()).Split('\n', StringSplitOptions.RemoveEmptyEntries)
            .Select(line => line.Split('\t').Select(Decode).ToArray()).ToList();
        if (records.Count == 0)
            throw new IOException("AutoHotkey trả về phản hồi trống.");
        if (records[0][0] == "error")
            throw new InvalidOperationException(records[0][1]);
        return records;
    }

    private static string FindAutoHotkey()
    {
        var configured = Environment.GetEnvironmentVariable("WOLVESVILLE_AHK");
        if (!string.IsNullOrWhiteSpace(configured) && File.Exists(configured))
            return configured;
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

    private static string Encode(string value) => value.Replace("\\", "\\\\").Replace("\t", "\\t")
        .Replace("\r", "\\r").Replace("\n", "\\n");

    private static string Decode(string value)
    {
        var decoded = new StringBuilder(value.Length);
        for (var i = 0; i < value.Length; i++)
        {
            var c = value[i];
            if (c == '\\' && i + 1 < value.Length)
                c = value[++i] switch { 't' => '\t', 'r' => '\r', 'n' => '\n', var escaped => escaped };
            decoded.Append(c);
        }
        return decoded.ToString();
    }

    [DllImport("user32.dll")]
    private static extern bool AllowSetForegroundWindow(int processId);

    public void Dispose()
    {
        pipe.Dispose();
        engine.Dispose();
    }
}
