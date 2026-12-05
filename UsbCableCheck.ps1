#Requires -Version 5.1
<#
.SYNOPSIS
Shows the negotiated speed and reported host connector for active USB links.
.PARAMETER Watch
Prints a new snapshot when the USB connections change.
.EXAMPLE
.\UsbCableCheck.ps1 -Watch
#>
[CmdletBinding()]
param([switch]$Watch)
$ErrorActionPreference = 'Stop'

if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'USB Cable Check requires Windows.'
}

if (-not ('UsbCableProbe' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

public static class UsbCableProbe
{
    private const uint GetHubInfo = 0x220408;
    private const uint GetLink = 0x220448;
    private const uint GetConnector = 0x220478;
    private const uint GetLinkV2 = 0x22047c;

    private static readonly string[] Speeds = {
        "Low Speed (1.5 Mb/s)", "Full Speed (12 Mb/s)", "USB 2.0 High Speed (480 Mb/s)",
        "USB 3.x SuperSpeed (5 Gb/s)", "USB 3.x SuperSpeedPlus (10 Gb/s or higher)"
    };

    public static string[] Scan()
    {
        var rows = new List<string>();
        string[] paths = GetHubs();
        Array.Sort(paths, StringComparer.OrdinalIgnoreCase);
        for (int i = 0; i < paths.Length; i++)
        {
            using (SafeFileHandle hub = OpenHub(paths[i]))
            {
                byte[] info = hub.IsInvalid ? null : Read(hub, GetHubInfo, 0, 128, 7);
                if (info == null)
                {
                    rows.Add(string.Format("Hub {0} could not be read.", i + 1));
                    continue;
                }

                int unreadable = 0;
                for (int port = 1; port <= info[6]; port++)
                {
                    // The packed connection header is 35 bytes, with status at offset 31.
                    byte[] link = Read(hub, GetLink, port, 1024, 35);
                    if (link == null)
                    {
                        unreadable++;
                        continue;
                    }
                    if (BitConverter.ToInt32(link, 31) != 1)
                    {
                        continue;
                    }

                    int speed = link[23] <= 3 ? link[23] : -1;
                    byte[] v2 = Read(hub, GetLinkV2, port, 16, 16);
                    int flags = v2 == null ? 0 : BitConverter.ToInt32(v2, 12);
                    if ((flags & 4) != 0) speed = 4; // Operating at SuperSpeedPlus or higher.
                    else if ((flags & 1) != 0) speed = 3; // Operating at SuperSpeed or higher.

                    byte[] connector = Read(hub, GetConnector, port, 1024, 12);
                    bool typeC = connector != null && (BitConverter.ToInt32(connector, 8) & 8) != 0;
                    rows.Add(string.Format("Hub {0}, port {1}  |  {2}  |  {3}  |  USB device {4:X4}:{5:X4}",
                        i + 1, port, speed >= 0 ? Speeds[speed] : "Speed unreported",
                        typeC ? "USB-C host port" : "Host connector unreported",
                        BitConverter.ToUInt16(link, 12), BitConverter.ToUInt16(link, 14)));
                }
                if (unreadable > 0)
                {
                    rows.Add(string.Format("Hub {0} could not report {1} port(s).", i + 1, unreadable));
                }
            }
        }
        return rows.ToArray();
    }

    private static string[] GetHubs()
    {
        Guid hubClass = new Guid("f18a0e88-c30c-11d0-8815-00a0c906bed8");
        for (int attempt = 0; attempt < 3; attempt++)
        {
            uint length;
            uint status = CM_Get_Device_Interface_List_SizeW(out length, ref hubClass, null, 0);
            if (status != 0) throw new InvalidOperationException("USB hub list query failed with status " + status);

            // The Configuration Manager list contains null-separated UTF-16 paths.
            byte[] paths = new byte[checked((int)length * 2)];
            status = CM_Get_Device_Interface_ListW(ref hubClass, null, paths, length, 0);
            if (status == 0x1a) continue; // A hub was added between the two calls.
            if (status != 0) throw new InvalidOperationException("USB hub list query failed with status " + status);
            return Encoding.Unicode.GetString(paths).Split(new[] { '\0' }, StringSplitOptions.RemoveEmptyEntries);
        }
        throw new InvalidOperationException("The USB hub list changed repeatedly. Try the scan again.");
    }

    private static SafeFileHandle OpenHub(string path)
    {
        SafeFileHandle hub = CreateFileW(path, 0x40000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
        if (!hub.IsInvalid) return hub;
        hub.Dispose();
        return CreateFileW(path, 0, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
    }

    private static byte[] Read(SafeFileHandle hub, uint operation, int port, int size, int minimum)
    {
        var buffer = new byte[size];
        Buffer.BlockCopy(BitConverter.GetBytes(port), 0, buffer, 0, 4);
        if (operation == GetLinkV2)
        {
            buffer[4] = 16; // Length of USB_NODE_CONNECTION_INFORMATION_EX_V2.
            buffer[8] = 4; // Request USB 3.x protocol information.
        }
        int returned;
        return DeviceIoControl(hub, operation, buffer, size, buffer, size, out returned, IntPtr.Zero)
            && returned >= minimum ? buffer : null;
    }

    [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern uint CM_Get_Device_Interface_List_SizeW(out uint length, ref Guid id, string device, uint flags);

    [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern uint CM_Get_Device_Interface_ListW(ref Guid id, string device, [Out] byte[] buffer, uint length, uint flags);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern SafeFileHandle CreateFileW(string path, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);

    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern bool DeviceIoControl(SafeFileHandle handle, uint operation, [In] byte[] input, int inputLength,
        [Out] byte[] output, int outputLength, out int returned, IntPtr overlapped);
}
'@
}

if ($Watch) { Write-Output 'Watching USB links. Press Ctrl+C to exit.' }
$previous = $null
do {
    $current = [UsbCableProbe]::Scan() -join [Environment]::NewLine
    if ($current -ne $previous) {
        if ($Watch) { Write-Output ('[{0:HH:mm:ss}] USB links' -f (Get-Date)) }
        if ($current) { Write-Output $current }
        else { Write-Output 'Connect a USB data device through the cable to see its link speed.' }
        $previous = $current
    }
    if ($Watch) { Start-Sleep -Seconds 1 }
} while ($Watch)
