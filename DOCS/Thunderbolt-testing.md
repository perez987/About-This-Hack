# Testing Thunderbolt disks in the Storage tab

macOS does not report "Thunderbolt" as the protocol of most Thunderbolt disks. An NVMe (or SATA) controller in a Thunderbolt enclosure is a PCIe device tunnelled through the Thunderbolt link, so `diskutil` and Finder say `PCI-Express` (or `SATA`). About This Hack looks for the tunnel in the IORegistry instead (`HardwareCollectors/HCThunderbolt.swift`) and, when it finds it:

- shows the card as `Name (External Thunderbolt)` with the orange Thunderbolt enclosure icon,
- shows `Thunderbolt (PCI-Express)` (or the protocol macOS gives) in the Protocol row of the popover,
- treats the disk as external (eject button, sorted with the external disks), even if macOS calls it internal.

It checks, in this order: `Physical Interconnect` = Thunderbolt, `IOPCITunnelled` = Yes on a PCI device above the disk, the `PCI-Thunderbolt` property that Hackintosh SSDTs inject, an IOKit class named `*Thunderbolt*`, and finally an Intel Thunderbolt bridge (vendor `8086`, known device ID) above the disk. The first one that matches is written to the console as `Thunderbolt disk detected: …`.

## What to ask the tester

With the Thunderbolt disk connected and mounted:

1. Open About This Hack → Storage, go to the card of the Thunderbolt disk, click it to open the popover, and take a screenshot of the card and of the popover.
2. Run this in Terminal, replacing `NAME` with the volume name of the Thunderbolt disk (as in `/Volumes/NAME`). It writes `ATH-Thunderbolt.txt` on the Desktop; send that file back.

```bash
V="/Volumes/NAME"; O=~/Desktop/ATH-Thunderbolt.txt; D=$(diskutil info "$V" | awk -F': *' '/Part of Whole/{print $2}'); { echo "== sw_vers"; sw_vers; echo "== diskutil info $V"; diskutil info "$V"; echo "== diskutil info $D"; diskutil info "$D"; echo "== Thunderbolt"; system_profiler SPThunderboltDataType; echo "== NVMe"; system_profiler SPNVMeDataType; echo "== ioreg path"; ioreg -r -c IOMedia -k "BSD Name" -w0 -t | grep -B40 "\"BSD Name\" = \"$D\"" | head -80; echo "== tunnel properties"; ioreg -l -w0 | grep -i -E "IOPCITunnelled|PCI-Thunderbolt|Physical Interconnect\"" ; echo "== ATH log"; log show --last 10m --predicate 'process CONTAINS "About This Hack"' 2>/dev/null | grep -i thunderbolt; } > "$O" 2>&1; echo "Saved $O"
```

## Reading the results

- Card says `External Thunderbolt`: detection works. The `== ATH log` section names the signal that matched.
- Card says `External PCI-Express` (or `Internal PCI-Express`): no signal matched. Look in the `== ioreg path` section, which lists the IORegistry entries from the disk up to the PCI root, for:
  - a PCI bridge or device whose `vendor-id` is `<86800000>` (Intel): its `device-id` (e.g. `<ea150000>` = `0x15EA`) should go into `thunderboltDeviceIDs`;
  - any property or class name mentioning Thunderbolt, tunnel or `acio` (Apple Silicon) that could be used as a new signal.
- `== Thunderbolt` lists the Thunderbolt controller and the devices macOS sees on it; if it says "No hardware was found" on a Hackintosh, the controller is not driven natively and only the bridge IDs (signal 5) can work.
