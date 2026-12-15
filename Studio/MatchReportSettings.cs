using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text.RegularExpressions;

namespace WolvesvilleStudio;

internal sealed record MatchReportSettings(bool Enabled, Uri? Webhook)
{
    private const string CredentialName = "WolvesvilleStudio:DiscordWebhook";
    private const uint GenericCredential = 1;
    private const uint PersistLocally = 2;
    private const int CredentialNotFound = 1168;
    private static readonly Regex WebhookPath = new(
        @"\A/api/(?:v[0-9]+/)?webhooks/[0-9]{16,21}/[A-Za-z0-9_-]{1,256}/?\z",
        RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);

    internal static bool TryWebhook(string raw, out Uri? webhook)
    {
        webhook = null;
        if (!Uri.TryCreate(raw.Trim(), UriKind.Absolute, out var candidate)
            || candidate.Scheme != Uri.UriSchemeHttps || candidate.IdnHost != "discord.com"
            || !candidate.IsDefaultPort || candidate.UserInfo.Length != 0 || candidate.Fragment.Length != 0
            || (candidate.Query.Length != 0 && candidate.Query != "?wait=true")
            || !WebhookPath.IsMatch(candidate.AbsolutePath))
            return false;
        webhook = candidate;
        return true;
    }

    internal static MatchReportSettings Load()
    {
        if (!CredRead(CredentialName, GenericCredential, 0, out var handle))
        {
            var error = Marshal.GetLastWin32Error();
            if (error == CredentialNotFound)
                return new(false, null);
            throw new System.ComponentModel.Win32Exception(error);
        }

        try
        {
            var credential = Marshal.PtrToStructure<Credential>(handle);
            var stored = credential.Blob != IntPtr.Zero && credential.BlobSize is > 0 and <= 1024
                && credential.BlobSize % 2 == 0
                ? Marshal.PtrToStringUni(credential.Blob, (int)credential.BlobSize / 2)
                : null;
            return stored is not null && TryWebhook(stored, out var webhook)
                ? new(credential.UserName == "enabled", webhook)
                : new(false, null);
        }
        finally { CredFree(handle); }
    }

    internal void Save()
    {
        var value = Webhook!.AbsoluteUri;
        var blob = Marshal.StringToCoTaskMemUni(value);
        try
        {
            var credential = new Credential
            {
                Type = GenericCredential,
                Target = CredentialName,
                BlobSize = (uint)value.Length * sizeof(char),
                Blob = blob,
                Persist = PersistLocally,
                UserName = Enabled ? "enabled" : "disabled"
            };
            if (!CredWrite(ref credential, 0))
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        }
        finally { Marshal.ZeroFreeCoTaskMemUnicode(blob); }
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct Credential
    {
        public uint Flags, Type;
        public string? Target, Comment;
        public FILETIME LastWritten;
        public uint BlobSize;
        public IntPtr Blob;
        public uint Persist, AttributeCount;
        public IntPtr Attributes;
        public string? TargetAlias, UserName;
    }

    [DllImport("advapi32.dll", EntryPoint = "CredReadW", CharSet = CharSet.Unicode, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CredRead(string target, uint type, uint flags, out IntPtr credential);

    [DllImport("advapi32.dll", EntryPoint = "CredWriteW", CharSet = CharSet.Unicode, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CredWrite(ref Credential credential, uint flags);

    [DllImport("advapi32.dll")]
    private static extern void CredFree(IntPtr credential);
}
