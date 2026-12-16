using System.IO;
using System.IO.Compression;
using System.Security.Cryptography;

namespace WolvesvilleStudio;

internal static class PackagedRuntime
{
    private const string ResourceName = "WolvesvilleStudio.Runtime.zip";
    internal static string DataRoot { get; } = Environment.GetEnvironmentVariable("WOLVESVILLE_DATA_DIR") is { Length: > 0 } root
        ? Path.GetFullPath(root)
        : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Wolvesville Studio");
    private static readonly Lazy<string?> InstalledRoot = new(Extract);

    internal static string? Root => InstalledRoot.Value;
    internal static bool IsBundled =>
        typeof(PackagedRuntime).Assembly.GetManifestResourceInfo(ResourceName) is not null;
    internal static string ProfilePath => Path.Combine(DataRoot, "Profile");

    private static string? Extract()
    {
        using var archive = typeof(PackagedRuntime).Assembly.GetManifestResourceStream(ResourceName);
        if (archive is null)
            return null;

        var version = Convert.ToHexStringLower(SHA256.HashData(archive));
        var cache = Path.Combine(DataRoot, "RuntimeCache");
        Directory.CreateDirectory(cache);
        var destination = Path.Combine(cache, version);
        if (IsComplete(destination))
            return destination;

        var staged = Path.Combine(cache, "." + Guid.NewGuid().ToString("N"));
        try
        {
            archive.Position = 0;
            using var zip = new ZipArchive(archive, ZipArchiveMode.Read);
            zip.ExtractToDirectory(staged);
            if (!IsComplete(staged))
                throw new IOException("Gói Studio thiếu worker hoặc AutoHotkey v2.");
            try { Directory.Move(staged, destination); }
            catch (IOException) when (IsComplete(destination)) { }
            return destination;
        }
        finally
        {
            if (Directory.Exists(staged))
                Directory.Delete(staged, recursive: true);
        }
    }

    private static bool IsComplete(string directory) =>
        File.Exists(PipeServerManager.EngineScript(directory))
        && File.Exists(Path.Combine(directory, "Runtime", "AutoHotkey64.exe"));
}
