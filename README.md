# About This Hack: Your Mac's Story, Beautifully Told, now in SwiftUI

![Platform](https://img.shields.io/badge/macOS-13.5-orange.svg)
![Swift](https://img.shields.io/badge/Swift-6-blue.svg)
![Xcode](https://img.shields.io/badge/Xcode-26-lavender.svg)
![Downloads](https://img.shields.io/github/downloads/perez987/About-This-Hack/total?style=flat&label=Downloads&labelColor=Downloads)

| |
| --- |
| ![Overview](Images/Overview.png) |

## Migration to SwiftUI

2009-Nissan-Cube is the author of the original [About This Hack](https://github.com/2009-Nissan-Cube/About-This-Hack) repository, excellent project that Hackintosh users really like. About This Hack was built with AppKit-Swift. For graphical interfaces, AppKit uses Interface Builder files, which are more complex to manage compared to SwiftUI's simpler code.

I have worked on the migration of the project from AppKit-XIB to pure SwiftUI, adopting a modern interface with a left-hand sidebar containing links to the tabs (Overview, Displays, Storage, Audio, Network, Bluetooth, USB, Temperatures, Thunderbolt and Support), whose values are displayed on the right. Fonts and other elements have been enlarged, improving readability on high-resolution screens.

Some will like it, some won't, and many others would have done it differently (probably better). Therefore, issues and pull requests are welcome.

**Main changes**

- Migrate main UI from AppKit-XIB to SwiftUI keeping app functionality
- Migrate from Swift 5 to Swift 6 (WIP)
- Minimum target is macOS 13.5+
- App bundle size has been reduced from 29 to 10 MB
- Replace ATHLogger with print statements (error/warning prints where failures are meaningful for debugging)
- Replace macOS version icons with liquid glass badges
- Add language menu and language selector window (en, es, de, fr, it, ru)
- Rework the Displays UI to enable full display counts (removed hard limit of 3); use a horizontal ScrollView if more of 3 displays are found
- Center window content when sidebar is hidden
- Update displays detection
- Replace the custom updater system by Sparkle
- Main version has opaque windows, but there is a version with translucent windows (`About This Hack-glass`)
- Add audio tab with audio information (work in progress)
- App is certified by Apple
- Fast first data display
- Scripts to automate the release creation and the DMG upload to GitHub with app cast.xml update
- Add network tab showing the network traffic and the list of connections, active and inactive, with the details of the active ones
- Add Bluetooth tab showing device information
- Add USB tab showing the connected USB devices and the port they are plugged into
- Add Temperatures tab showing the temperature sensors (CPU, GPU, SSD, memory...) on real Macs, and Sensors tab (CPU and GPU temperatures and main fan) on Hackintoshes, both with a temperature chart
- Add Thunderbolt tab showing the Thunderbolt / USB4 buses and the connected devices

You can read about the migration process in [AppKit-XIB to SwiftUI](DOCS/AppKit-XIB-to-SwiftUI.md).

---

## Preface

Discover the heart of your macOS device with About This Hack: a sleek, intuitive hardware info app that brings back the beloved classic 'About This Mac' interface while offering a treasure trove of additional features. Whether you're on a Hackintosh or a real Mac, experience the best of all worlds with About This Hack!

# Key Features

## Overview

A throwback to the (better) About This Mac view from pre-Ventura. Get instant access to essential system specs, including your computer model, OS version, and processor details. Hackintosh users will appreciate the Clover or OpenCore bootloader version display.

> 💡 Pro Tip: Click the icon next to your serial number to show it!

## Displays

Visualize your connected displays with their respective resolutions. As in System Information, both the resolution in pixels and the one the interface looks like are shown when they differ, here and in Overview, and Retina displays are marked as such.

| | |
| --- | --- |
| ![Storage](Images/Displays1.png) | ![Storage](Images/Displays2.png) |

## Storage

Get a clear picture of your connected disks, including name, available space, and disk type, all presented with an easy-to-read usage bar. Added support for optical drives, Thunderbolt drives, and Windows and Linux drives. Thunderbolt buses are shown in the Thunderbolt tab.

| | |
| --- | --- |
| ![Storage](Images/Disk0.png) | ![Storage](Images/Disk2.png) |
| ![Storage](Images/Disk1.png) | ![Storage](Images/Disk4.png) |
| ![Storage](Images/Disk5.png) | ![Storage](Images/Disk3.png) |

## Popover

Add disk and display details popover to Storage and Displays tab.

| |
| --- |
| ![Popover](Images/Popover.png) |

## Audio

### Mac

The tab lists the sound output and input devices, one small card per device, as in the Bluetooth tab. The content comes from the Audio tab of [AboutThisMac](https://github.com/perez987/AboutThisMac):

- Connection type (built-in, USB, Bluetooth, HDMI...), device name and manufacturer
- Volume slider and mute button, when the device has them
- The list, the volume and the mute state follow the changes made outside the app while the tab is open

| |
| --- |
| ![Audio](Images/Audio-mac.png) | 

### Hackintosh

The first card shows what gives sound to the Hackintosh: driver, codec, manufacturer, device and layout ID. Below it, the default sound output and input (those macOS is using now) are shown as on real Macs, with their volume and mute controls. Macs with OpenCore / OCLP are treated as Hackintosh when their sound output is one of those listed below.

The Audio tab is displayed in these situations:

- AppleALC.kext + AppleHDA.kext
- Without AppleALC.kext:
   - SimpleHDA.kext
   - HDAUniversal.kext
   - IOAudioHDA.kext
   - VoodooHDA.kext + `getdump`
- USB audio
- HDMI or DisplayPort audio.

When SimpleHDA is active alongside AppleALC, the integrated audio driver is shown as SimpleHDA. Codec, vendor, device, and layout information still come from the existing audio registry data. USB, HDMI, and DisplayPort default outputs retain priority.

**Note**: `getdump` is a tool available in the VoodooHDA repository. The download link is usually found in the resources section of each VoodooHDA release. The latest version is available at this [link](https://github.com/CloverHackyColor/VoodooHDA/releases/download/Release312/getdump.zip). VoodooHDA users must have `getdump` installed to get the audio tab. Simply copy the tool to `/usr/local/bin` and that's all.

| |
| --- |
| ![Audio](Images/Audio-hack.png) | 

## Network

The network tab shows the network traffic (download and upload speed, with a chart of the last seconds) and the list of connections, as in System Settings. The design comes from the Network tab of [AboutThisMac](https://github.com/perez987/AboutThisMac):

- Active connections have a chevron that shows their details; inactive ones are greyed out

- A connection is active when it has an IPv4 address that is not self-assigned (169.254.x.x): the ones System Settings shows as Connected
- The primary connection (the one macOS routes traffic through) comes first and, when there is more than one, is marked as such; the others follow in System Settings service order
- `itlwm` systems (seen by macOS as Ethernet) are shown as Wi-Fi
- Co-Authored-By: Claude Opus 5.5.

| |
| --- |
| ![Network](Images/Network.png) | 

## Bluetooth

The Bluetooth tab lists the Bluetooth controller of the Mac and the connected devices, one small card per device, as in the Network tab. The chevron on the right expands a card to show its details.

- The controller always comes first, with a switch to turn Bluetooth on or off, a button to restart the service and a button that opens Bluetooth settings; its card starts expanded
- Connected devices show their type, manufacturer and battery level and, when expanded, firmware, services (hover over one to see what it is for), device ID (vendor:product, e.g. `045E:082F`) and MAC address
- The list follows the devices that connect or disconnect while the tab is open; the refresh button reads them again at once
- The Bluetooth tab displays the driver if it is an Intel chipset: `IntelBluetoothFirmware` or `IntelBTUnified`
- Co-Authored-By: Claude Opus 5.5.

| | |
| --- | --- |
| ![Bluetooth](Images/Bluetooth1.png) | ![Bluetooth](Images/Bluetooth2.png) |

## USB

The USB tab lists the connected USB devices (hubs are left out), one small card per device, as in the Network tab. Each card shows the device name, its manufacturer and the port it is plugged into, named as in the ACPI tables or the USB port map (`HS07`, `SS01`...) instead of its location ID (`0x14700000`). The chevron on the right expands the card with:

- Device type (keyboard, mouse, storage, audio, camera, Bluetooth controller...)
- Manufacturer, port and controller, and the hub the device is connected through
- Connector of the port (USB-A, USB-C, internal), when the device is plugged straight into it
- Connection type (built-in, removable, non-removable), as in System Information
- Link speed, USB version, power and vendor:product ID

The list is refreshed when a device is connected or disconnected while the tab is open.

| | |
| --- | --- |
| ![USB](Images/USB1.png) | ![USB](Images/USB2.png) |
| ![USB](Images/USB3.png) | ![USB](Images/USB4.png) |

## Sensors

### Mac

The Temperatures tab shows the temperature sensors of the system, one row per sensor with its icon, refreshed every 2 seconds while the tab is open. It is the version of real Macs (Apple Silicon, Intel, and Macs patched with OpenCore Legacy Patcher); Hackintoshes have the Sensors tab instead (see below).

- CPU, GPU, SSD, memory, Wi-Fi, battery and airflow, only those that report a value
- Values in green (below 55 °C), orange (below 75 °C) or red, with shades readable in both light and dark mode
- Intel Macs: SMC keys
- NVMe and SATA SSDs: one row per drive (model and disk), read from their SMART data; hard disks are left out so they are not woken up
- CPU and GPU rows show the model, the memory row the memory type
- Apple Silicon: the system HID temperature sensors
- Chart of the CPU and GPU temperatures of the last two minutes; move the pointer over it to see the values
- Based on the sensors tab of [AboutThisMac](https://github.com/iTGower/AboutThisMac) by iTGower
- Co-Authored-By: Claude Opus 5.5.

|  |
| --- |
| ![Temperatures](Images/Sensors-mac.png) |

### Hackintosh

On Hackintoshes the tab is called Sensors and shows:

- CPU and GPU temperatures
- Speed of the main fan (the first one in use); other fans are left out
- The same temperature chart

The values come from the SMC keys published by VirtualSMC and its plug-ins (SMCProcessor, SMCSuperIO...) and, for AMD graphics cards, from the graphics driver. Rows without a value are not shown.

|  |
| --- |
| ![Temperatures](Images/Sensors-hack.png) | 

## Thunderbolt

The Thunderbolt tab shows the Thunderbolt / USB4 buses first, with or without devices, and then the devices connected to them (docks, displays, audio interfaces, disk enclosures...), one card per bus or device in a carousel (as in the Displays and Storage tabs):

- Bus cards: type, port, speed, vendor, firmware and connected devices
- Device cards: vendor, bus and port, the device they are daisy-chained to, speed and firmware
- Thunderbolt disks are also shown in the Storage tab, with the Thunderbolt icon

| | |
| --- | --- |
| ![Thunderbolt](Images/Thunderbolt1.png) | ![Thunderbolt](Images/Thunderbolt2.png) |
| ![Thunderbolt](Images/Thunderbolt3.png) | ![Thunderbolt](Images/Thunderbolt4.png) | 

## Support

Access a list of support resources for both Mac and Hackintosh users.

| |
| --- |
| ![Support](Images/Support.png) |

## Tooltips

Some values show more details when hovered over. See if you can find them all! 😉

## Custom Logo

Want to personalize your About This Hack? You can now replace the macOS logo in the Overview tab with your own custom image!

1. Go to **About This Hack > Preferences...** (or press ⌘,)
2. Drag and drop your custom PNG image (must be 1024x1024 pixels)
3. Your custom logo will instantly appear in the Overview tab
4. Click "Reset to Default" anytime to restore the original macOS logo

The custom logo image is saved in the path `~/Library/Application Support/com.0xCUBE.About-This-Hack/customLogo.png`.

**Note:** The image must be in PNG format and exactly 1024x1024 pixels in size.

## Languages

- Language system: English (`en`), Spanish (`es`), German (`de`), French (`fr`), Italian (`it`), Russian (`ru`)
- Language selector. 

## Getting Started

1. Download the latest release [here](https://github.com/perez987/About-This-Hack/releases/latest)
2. Drag the app to your Applications folder
3. Launch and explore!
4. The app is certified by Apple, in the first run you only see the notification that the app was downloaded from the internet. 

## Compatibility

- Supports macOS 13.5 Ventura and newer
- Not compatible with Linux or Windows.

## Building from Source

Open `About This Hack.xcodeproj` in Xcode and run the **About This Hack** scheme.

To run the tests from the command line:

```sh
xcodebuild test -project "About This Hack.xcodeproj" -scheme "About This Hack" -destination platform=macOS
```

The tests cover processor and bootloader formatting, GPU name fallback and per-adapter PCI matching, SimpleHDA driver precedence and audio tab recognition, version comparison, matching localization keys across languages, and a quick check that each hardware collector returns a value on the current machine.

## Releasing

Two scripts in `Scripts/` automate a release (macOS only; run them opening Terminal in the Scripts folder → `./script.sh` or `sh script.sh`):

- **`release.sh`** archives a Release build, signs it with Developer ID, notarizes and staples the app, then builds `Distribute/About.This.Hack.<version>.dmg` and signs, notarizes and staples the DMG too.
- **`publish.sh`** uploads that DMG to a GitHub Release (tag and title `<version>`, as in earlier releases), signs it for Sparkle and updates `appcast-6.xml` (the feed in `SUFeedURL`) on `main`. If `Distribute/About.This.Hack-glass.<version>.dmg` is also there, it is uploaded to the same release.

What they need, all kept out of the repository:

- A *Developer ID Application* certificate in the login keychain.
- Notarization credentials saved once with `xcrun notarytool store-credentials "notary-profile" --apple-id <Apple ID> --team-id <team>` (the app-specific password is typed at the prompt, never stored in a file).
- `appdmg` from npm (`npm install -g appdmg`; the copy inside npm's `create-dmg` also works).
- The Sparkle EdDSA private key in the keychain, and `gh` signed in (`gh auth login`).

Steps:

1. Raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in the project (Sparkle compares the build number, e.g. `5.1.5` → `1665`).
2. `./Scripts/release.sh`
3. `RELEASE_NOTES=$'First change\nSecond change' RELEASE_NOTES_ES=$'Primer cambio\nSegundo cambio' ./Scripts/publish.sh` (the update dialog shows the Spanish notes when the app runs in Spanish, the English ones otherwise)

Options for `release.sh`:

- `DMG_ONLY=1 ./Scripts/release.sh` reuses the app notarized in the last full run and only rebuilds the DMG, which is handy for trying DMG layouts (the window background is in `Xcode-project/Backgrounds/`)
-  'ALLOW_DIRTY=1./Scripts/release.sh` builds even with uncommitted changes (test DMG only: publish.sh refuses to publish it).


## Credits

A big thank you to our contributors:

- [matxpa](https://github.com/matxpa) for doing so much and helping add so many features. <br>
- [MDNich](https://github.com/MDNich) for helping out a ton with features, code, and setting up the update server. <br>
- [LordNaut](https://github.com/Nautilus704) for helping me fix stuff with AppDelegate and sorting out a bunch of minor, but important features! <br>
- [Ben216k](https://github.com/Ben216k) for being awesome, providing some of the commands, and helping me debug a lot. <br>
- [Snoopy](https://macosicons.com/#/u/Squid4572) for helping create the new icon. <br>
- The internet for helping me with a lot of the code.
