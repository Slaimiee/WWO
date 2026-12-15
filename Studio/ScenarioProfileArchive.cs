using System.IO;
using System.IO.Compression;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace WolvesvilleStudio;

internal static class ScenarioProfileArchive
{
    internal const string ProfileFile = "Wolvesville.Studio.json";
    private const long ProfileSizeLimit = 256L * 1024 * 1024;

    internal static void Export(string root, string destination)
    {
        var temporary = destination + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var zip = ZipFile.Open(temporary, ZipArchiveMode.Create))
            {
                zip.CreateEntryFromFile(Path.Combine(root, ProfileFile), ProfileFile);
                var assets = Path.Combine(root, "Resources");
                if (Directory.Exists(assets))
                    foreach (var name in Directory.EnumerateFiles(assets, "*.png", new EnumerationOptions
                    { RecurseSubdirectories = true, AttributesToSkip = FileAttributes.ReparsePoint }))
                    {
                        var entry = Path.GetRelativePath(root, name).Replace('\\', '/');
                        if (IsAssetEntry(entry))
                            zip.CreateEntryFromFile(name, entry);
                    }
            }
            File.Move(temporary, destination, overwrite: true);
        }
        finally { File.Delete(temporary); }
    }

    internal static void Import(string archive, string root)
    {
        var destination = Path.GetFullPath(root);
        if (Directory.EnumerateFileSystemEntries(destination).Any())
            throw new IOException("Chọn thư mục trống để nhập hồ sơ.");
        using var zip = ZipFile.OpenRead(archive);
        var manifest = zip.GetEntry(ProfileFile) ?? throw new IOException("Thiếu kịch bản trong gói hồ sơ.");
        if (manifest.Length > 4 * 1024 * 1024 || zip.Entries.Count > 4096 || zip.Entries.Sum(entry => entry.Length) > ProfileSizeLimit)
            throw new IOException("Gói hồ sơ vượt giới hạn kích thước.");
        using (var stream = manifest.Open())
        using (var document = JsonDocument.Parse(stream, new JsonDocumentOptions { MaxDepth = 96 }))
        {
            _ = document.RootElement.GetProperty("revision").GetInt32();
            _ = ScenarioPrograms.ToRuntime(JsonNode.Parse(document.RootElement.GetProperty("scenario").GetRawText())!.AsObject());
        }
        var files = zip.Entries.Where(entry => IsAssetEntry(entry.FullName)).Append(manifest).ToArray();
        if (files.Select(entry => entry.FullName).Distinct(StringComparer.OrdinalIgnoreCase).Count() != files.Length)
            throw new IOException("Gói hồ sơ chứa ảnh mẫu trùng tên.");
        var extracted = new List<string>();
        var directories = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        try
        {
            foreach (var entry in files)
            {
                var file = Path.Combine(destination, entry.FullName);
                var parent = Path.GetDirectoryName(file)!;
                for (var current = parent; !Directory.Exists(current); current = Path.GetDirectoryName(current)!)
                    directories.Add(current);
                Directory.CreateDirectory(parent);
                using var target = new FileStream(file, FileMode.CreateNew);
                extracted.Add(file);
                using var source = entry.Open();
                source.CopyTo(target);
            }
        }
        catch
        {
            foreach (var file in extracted)
                File.Delete(file);
            foreach (var directory in directories.OrderByDescending(path => path.Length))
                if (Directory.Exists(directory) && !Directory.EnumerateFileSystemEntries(directory).Any())
                    Directory.Delete(directory);
            throw;
        }
    }

    private static bool IsAssetEntry(string path) => Regex.IsMatch(path,
        """\AResources/(?:[^/\\:*?"<>|\x00-\x1f]+\.png|Variants/[a-z0-9_-]+/[1-9][0-9]{0,8}\.png|VoteDigits/(?:[0-9]|1[0-6])(?:-[0-9]+)?\.png)\z""",
        RegexOptions.IgnoreCase);
}
