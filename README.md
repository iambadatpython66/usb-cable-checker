# USB Cable Check

A Windows terminal app that reports the negotiated speed of active USB data links and identifies USB-C host ports when Windows reports them.

## Run

Open Windows PowerShell 5.1 or PowerShell 7 in the project folder.

```powershell
.\UsbCableCheck.ps1
.\UsbCableCheck.ps1 -Watch
```

In watch mode, connect a USB data device through the cable to see the changed snapshot. Press Ctrl+C to exit.

```text
Hub 2, port 4  |  USB 3.x SuperSpeed (5 Gb/s)  |  USB-C host port  |  USB device 0781:55AA
```

## Interpret the reading

- The device, cable, and port negotiate a link together. The displayed rate is the nominal USB link speed in bits per second.
- Use the same port and device when comparing cables. A charge-only cable establishes no USB data link. A damaged cable or an unsuitable device or port can produce the same result.
- The host connector is shown when Windows identifies it as USB-C. The cable's two plug types and maximum rating usually require checking the cable or its specifications.
- Windows groups SuperSpeedPlus links into a class that starts at 10 Gb/s.
