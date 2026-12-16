using System.Globalization;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace WolvesvilleStudio;

internal sealed record SessionOverview(long RunningMs, long PausedMs, int Matches, int Victory, int Defeat, bool Interrupted)
{
    internal string Format()
    {
        var known = Victory + Defeat;
        var rate = known == 0 ? "Chưa đủ dữ liệu" : ((double)Victory / known).ToString("P1", CultureInfo.GetCultureInfo("vi-VN"));
        var heading = Interrupted ? "Phiên gián đoạn · Wolvesville" : "Tổng quan phiên · Wolvesville";
        return $"**{heading}**\nThực chạy {Clock(RunningMs)} · Tạm ngưng {Clock(PausedMs)} · Tổng thời gian {Clock(RunningMs + PausedMs)}"
            + $"\nĐã tham gia {Matches} · Victory {Victory} · Defeat {Defeat} · Chưa rõ kết quả {Matches - known}"
            + $"\nTỷ lệ thắng {rate}";
    }

    private static string Clock(long milliseconds)
    {
        var seconds = milliseconds / 1000;
        return FormattableString.Invariant($"{seconds / 3600:00}:{seconds / 60 % 60:00}:{seconds % 60:00}");
    }
}

// All calls are serialized by Studio's dispatcher. The lease protects recovery across Studio instances.
internal sealed class SessionOverviewJournal(string root, TimeProvider? time = null) : IDisposable
{
    internal const int DefaultIntervalMinutes = 30;
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private readonly TimeProvider clock = time ?? TimeProvider.System;
    private string StateDirectory => Path.Combine(root, "sessions");
    private string IntervalPath => Path.Combine(StateDirectory, "interval.json");
    private FileStream? lease;
    private Snapshot? current;
    private bool paused;
    private long lastTimestamp;
    private int intervalMinutes = DefaultIntervalMinutes;
    internal int IntervalMinutes => intervalMinutes;

    private sealed record Snapshot(string RunId, long RunningMs, long PausedMs, long NextAtMs,
        int ReportNumber, Dictionary<string, string> Matches);

    internal void LoadInterval()
    {
        if (!File.Exists(IntervalPath))
            return;
        var value = JsonSerializer.Deserialize<int>(File.ReadAllBytes(IntervalPath), Json);
        if (value > 0)
            intervalMinutes = value;
    }

    internal void SetInterval(int minutes)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(minutes);
        if (minutes == intervalMinutes)
            return;
        UpdateClock();
        Directory.CreateDirectory(StateDirectory);
        WriteAtomically(IntervalPath, minutes, overwrite: true);
        intervalMinutes = minutes;
        if (current is not null)
        {
            current = current with { NextAtMs = current.RunningMs + IntervalMs };
            Save();
        }
    }

    internal void ObserveRun(string runId, string state)
    {
        if (!IsId(runId))
            return;
        if (state == "idle")
        {
            if (current?.RunId == runId)
                Finish(interrupted: false);
            return;
        }
        if (state is not ("running" or "paused"))
            return;
        if (current?.RunId != runId)
        {
            Finish(interrupted: true);
            Directory.CreateDirectory(StateDirectory);
            lease = Acquire(runId);
            if (lease is null)
                return;
            current = new(runId, 0, 0, IntervalMs, 0, []);
            lastTimestamp = clock.GetTimestamp();
        }
        else
            UpdateClock();
        paused = state == "paused";
        Save();
    }

    internal void ObserveMatch(string runId, string matchId, string result)
    {
        if (current?.RunId != runId || !IsId(matchId))
            return;
        if (result == "joined")
        {
            if (!current.Matches.TryAdd(matchId, ""))
                return;
        }
        else if ((result is "victory" or "defeat") && current.Matches.TryGetValue(matchId, out var prior) && prior.Length == 0)
            current.Matches[matchId] = result;
        else
            return;
        UpdateClock();
        Save();
    }

    internal bool Tick()
    {
        if (current is null)
            return false;
        UpdateClock();
        var due = !paused && current.RunningMs >= current.NextAtMs;
        if (due)
        {
            Enqueue(current, interrupted: false);
            current = current with { ReportNumber = current.ReportNumber + 1, NextAtMs = current.RunningMs + IntervalMs };
        }
        Save();
        return due;
    }

    internal bool Finish(bool interrupted)
    {
        if (current is null)
            return false;
        UpdateClock();
        if (interrupted)
            Enqueue(current, interrupted: true);
        File.Delete(StatePath(current.RunId));
        current = null;
        lease?.Dispose();
        lease = null;
        return interrupted;
    }

    internal bool RecoverInterrupted()
    {
        if (!Directory.Exists(StateDirectory))
            return false;
        var recovered = false;
        foreach (var path in Directory.EnumerateFiles(StateDirectory, "*.json"))
        {
            var runId = Path.GetFileNameWithoutExtension(path);
            if (!IsId(runId) || runId == current?.RunId)
                continue;
            using var owner = Acquire(runId);
            if (owner is null || !File.Exists(path))
                continue;
            var snapshot = JsonSerializer.Deserialize<Snapshot>(File.ReadAllBytes(path), Json);
            if (snapshot?.RunId != runId)
                continue;
            Enqueue(snapshot, interrupted: true);
            File.Delete(path);
            recovered = true;
        }
        return recovered;
    }

    internal void LeaveForRecovery()
    {
        if (current is null)
            return;
        UpdateClock();
        Save();
        current = null;
        lease?.Dispose();
        lease = null;
    }

    private long IntervalMs => intervalMinutes * 60_000L;
    private string StatePath(string id) => Path.Combine(StateDirectory, id + ".json");

    private FileStream? Acquire(string runId)
    {
        try
        {
            return new FileStream(Path.Combine(StateDirectory, runId + ".lock"), FileMode.OpenOrCreate,
                FileAccess.ReadWrite, FileShare.None, 1, FileOptions.DeleteOnClose);
        }
        catch (IOException)
        {
            return null;
        }
    }

    private void UpdateClock()
    {
        if (current is null)
            return;
        var now = clock.GetTimestamp();
        var elapsed = (long)clock.GetElapsedTime(lastTimestamp, now).TotalMilliseconds;
        if (elapsed <= 0)
            return;
        lastTimestamp = now;
        current = paused ? current with { PausedMs = current.PausedMs + elapsed }
            : current with { RunningMs = current.RunningMs + elapsed };
    }

    private void Save()
    {
        if (current is not null)
            WriteAtomically(StatePath(current.RunId), current, overwrite: true);
    }

    private void Enqueue(Snapshot snapshot, bool interrupted)
    {
        var suffix = interrupted ? "interrupted" : snapshot.ReportNumber.ToString(CultureInfo.InvariantCulture);
        var source = Encoding.UTF8.GetBytes(FormattableString.Invariant($"overview/{snapshot.RunId}/{suffix}"));
        var id = Convert.ToHexStringLower(SHA256.HashData(source).AsSpan(0, 16));
        var folder = Directory.CreateDirectory(Path.Combine(root, id)).FullName;
        var item = Path.Combine(folder, "report.json");
        if (File.Exists(item))
            return;
        var overview = new SessionOverview(snapshot.RunningMs, snapshot.PausedMs, snapshot.Matches.Count,
            snapshot.Matches.Values.Count(result => result == "victory"),
            snapshot.Matches.Values.Count(result => result == "defeat"), interrupted);
        WriteAtomically(item, new { id, capturedAtUnixMs = clock.GetUtcNow().ToUnixTimeMilliseconds(), overview }, overwrite: false);
    }

    private static bool IsId(string id) =>
        id.Length == 32 && id.All(ch => ch is >= '0' and <= '9' or >= 'a' and <= 'f');

    private static void WriteAtomically<T>(string path, T value, bool overwrite)
    {
        var temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            File.WriteAllBytes(temp, JsonSerializer.SerializeToUtf8Bytes(value, Json));
            File.Move(temp, path, overwrite);
        }
        finally { File.Delete(temp); }
    }

    public void Dispose() => lease?.Dispose();
}
