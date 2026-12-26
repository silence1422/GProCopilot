using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text;

namespace GProCopilot;

/// <summary>Ask local UPnP renderers to announce themselves. Do not trust or follow device-supplied URLs.</summary>
public static class Discovery
{
    public static bool LanAddress(string host)
    {
        if (!IPAddress.TryParse(host, out var address) || address.ToString() != host) return false;
        var b = address.GetAddressBytes();
        return b.Length == 4 && (b[0] == 10 || b[0] == 172 && b[1] is >= 16 and <= 31 ||
            b[0] == 192 && b[1] == 168 || b[0] == 169 && b[1] == 254);
    }

    public static async Task<string[]> FindAsync(CancellationToken ct)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(3400);
        var interfaces = NetworkInterface.GetAllNetworkInterfaces()
            .Where(i => i.OperationalStatus == OperationalStatus.Up && i.SupportsMulticast &&
                i.NetworkInterfaceType is NetworkInterfaceType.Ethernet or NetworkInterfaceType.Wireless80211)
            .SelectMany(i => i.GetIPProperties().UnicastAddresses)
            .Select(a => a.Address).Where(a => LanAddress(a.ToString())).Distinct().ToArray();
        var replies = await Task.WhenAll(interfaces.Select(a => SearchAsync(a, timeout.Token)));
        ct.ThrowIfCancellationRequested();
        return replies.SelectMany(r => r).Distinct().Order().ToArray();
    }

    private static async Task<HashSet<string>> SearchAsync(IPAddress address, CancellationToken ct)
    {
        var found = new HashSet<string>();
        try
        {
            using var client = new UdpClient(new IPEndPoint(address, 0)) { Ttl = 1, MulticastLoopback = false };
            client.Client.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.MulticastInterface, address.GetAddressBytes());
            var group = new IPEndPoint(IPAddress.Parse("239.255.255.250"), 1900);
            const string header = "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 2\r\nST: ";
            foreach (var service in new[] { "urn:schemas-upnp-org:device:MediaRenderer:1", "urn:dial-multiscreen-org:service:dial:1" })
                await client.SendAsync(Encoding.ASCII.GetBytes(header + service + "\r\n\r\n"), group, ct);
            while (!ct.IsCancellationRequested && found.Count < 40)
            {
                var reply = await client.ReceiveAsync(ct);
                var ip = reply.RemoteEndPoint.Address.ToString();
                if (LanAddress(ip) && !reply.RemoteEndPoint.Address.Equals(address) &&
                    reply.Buffer.AsSpan().StartsWith("HTTP/1.1 200"u8)) found.Add(ip);
            }
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
        catch (SocketException) { /* A VPN or virtual interface may reject multicast. */ }
        return found;
    }
}
