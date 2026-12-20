using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text.Json;

namespace GProCopilot;

public sealed record Pairing(string Host, string DeviceId, string Token)
{
    // Do not include the token in record formatting / diagnostic messages.
    public override string ToString() => $"GPro Copilot ({Host})";

    internal static IPAddress Address(string host)
    {
        // IPAddress.TryParse alone accepts short, octal and hexadecimal forms.
        if (!IPAddress.TryParse(host, out var ip) || ip.AddressFamily != AddressFamily.InterNetwork
            || ip.ToString() != host || ip.GetAddressBytes()[0] is 0 or >= 224)
            throw new ArgumentException("请输入显示器的 IPv4 地址，例如 192.168.1.25。");
        return ip;
    }

    internal static bool IsHex(string? value, int length) => value?.Length == length
        && value.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f');

    internal void Validate()
    {
        Address(Host);
        if (!IsHex(DeviceId, 32) || !IsHex(Token, 64))
            throw new InvalidDataException("配对凭据格式错误，请重新配对。");
    }
}

public static class PairingStore
{
    private static readonly string FilePath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GProCopilot", "pairing.dat");

    public static Pairing? Load()
    {
        byte[] data;
        try
        {
            using var file = File.OpenRead(FilePath);
            if (file.Length is <= 0 or > 16384) throw new InvalidDataException("配对记录无效，请重新配对。");
            data = new byte[file.Length];
            file.ReadExactly(data);
        }
        catch (FileNotFoundException) { return null; }
        catch (DirectoryNotFoundException) { return null; }
        return Decode(data);
    }

    public static void Save(Pairing pairing)
    {
        var encrypted = Encode(pairing);
        Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
        string temp = $"{FilePath}.{Guid.NewGuid():N}.tmp";
        try
        {
            File.WriteAllBytes(temp, encrypted);
            File.Move(temp, FilePath, overwrite: true);
        }
        finally { File.Delete(temp); }
    }

    public static void Clear() => File.Delete(FilePath);

    internal static byte[] Encode(Pairing pairing)
    {
        pairing.Validate();
        byte[] plain = JsonSerializer.SerializeToUtf8Bytes(pairing);
        try { return ProtectedData.Protect(plain, null, DataProtectionScope.CurrentUser); }
        finally { CryptographicOperations.ZeroMemory(plain); }
    }

    internal static Pairing Decode(byte[] data)
    {
        try
        {
            byte[] plain = ProtectedData.Unprotect(data, null, DataProtectionScope.CurrentUser);
            try
            {
                var pairing = JsonSerializer.Deserialize<Pairing>(plain) ?? throw new JsonException();
                pairing.Validate();
                return pairing;
            }
            finally { CryptographicOperations.ZeroMemory(plain); }
        }
        catch (Exception e) when (e is CryptographicException or JsonException or ArgumentException)
        {
            throw new InvalidDataException("当前用户无法读取配对记录，请重新配对。", e);
        }
    }
}
