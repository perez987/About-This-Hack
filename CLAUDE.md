# About This Hack – Codebase Guide for Claude

## Project Purpose

**About This Hack** is a macOS app that recreates the classic pre-Ventura "About This Mac" window with modern enhancements. It targets both Hackintosh users (PCs running macOS via OpenCore or Clover bootloaders) and real Mac users. It displays hardware info (CPU, RAM, GPU, displays, storage, audio codec), bootloader version, serial number, and support links.

- macOS 13.5 (Ventura) minimum deployment target
- Swift 6 + SwiftUI UI (migrated from AppKit/XIB)
- Storyboard-free (AppDelegate bootstraps everything manually)
- Auto-updater via Sparkle framework (SPM dependency)
- Localized into: English (`en`), Spanish (`es`), German (`de`), French (`fr`), Italian (`it`), Russian (`ru`)
- Opaque windows in this repository; the translucent/liquid-glass variant (`About This Hack-glass`) lives in the sibling repository `About-This-Hack-glass` (see Common Pitfalls)

## Tech Stack

| Area | Technology |
|---|---|
| Language | Swift 6 |
| UI framework | SwiftUI (macOS 13.5+) |
| App lifecycle | AppKit (`NSApplicationDelegate`, no storyboard) |
| Auto-updater | Sparkle via SPM package (`UpdaterController` wrapping `SPUStandardUpdaterController`) |
| Shell execution | Custom `run(_ command: String) -> String` via `/bin/zsh` subprocess |
| Localization | `NSLocalizedString` + `.strings` files per language |
| Persistence | `UserDefaults.standard` (window frame, custom logo path, language) |
| IPC / system data | `system_profiler`, `diskutil`, `nvram`, `sw_vers`, `sysctlbyname`, IOKit, `/bin/zsh` subprocesses |

## Repository Layout

```
About-This-Hack/
├── CLAUDE.md                          ← this file
├── README.md
├── DOCS/                              ← Developer documentation (markdown)
│   ├── AppKit-XIB-to-SwiftUI.md
│   ├── ATHLogger-to-print.md
│   ├── App-damaged.md
│   ├── Console-warning.md
│   ├── Replace-custom-logo.md
│   ├── Reshow-dialog-first-launch.md
│   └── Thunderbolt-testing.md     ← How a tester with Thunderbolt disks reports results
├── Images/                            ← README screenshots (not bundled)
├── Releases-changelog.md
├── appcast-6.xml                      ← Sparkle feed read by SUFeedURL (updated by Scripts/publish.sh)
├── appcast-6glass.xml                 ← Sparkle feed of the glass variant (updated by publish.sh run in About-This-Hack-glass)
├── appcast.xml                        ← Sparkle feed of 4.x (updated by Scripts/publish.sh of About-This-Hack-4)
├── Scripts/                           ← release.sh and publish.sh (see Releasing)
├── Distribute/                        ← DMGs built by release.sh (git-ignored)
└── Xcode-project/
    ├── About This Hack.xcodeproj
    ├── Backgrounds/                   ← DMG window background (background.png, background@2x.png)
    ├── AboutThisHackTests/            ← XCTest target (AboutThisHackTests.swift)
    └── About This Hack/               ← All source code
        ├── AppDelegate.swift          ← App entry point, window/menu setup
        ├── HardwareCollector.swift    ← Central data collector (singleton)
        ├── About_This_Hack.entitlements
        ├── Info.plist                 ← Includes SUFeedURL and SUPublicEDKey
        ├── Assets.xcassets/           ← Images (OS badges, disk icons, display icons)
        ├── HardwareCollectors/        ← Individual hardware data collectors
        │   ├── HCAudio.swift           ← Codec, driver, layout ID (Hackintosh Audio tab)
        │   ├── HCAudioDevices.swift    ← CoreAudio output / input devices, volume, mute, AudioChanges stream (both Audio tabs)
        │   ├── HCBluetooth.swift
        │   ├── HCBootloader.swift
        │   ├── HCCPU.swift
        │   ├── HCDisplay.swift
        │   ├── HCGPU.swift
        │   ├── HCMacModel.swift
        │   ├── HCNetwork.swift
        │   ├── HCOpticalDrive.swift   ← Optical drives (CD/DVD/Blu-ray) from the IORegistry
        │   ├── HCRAM.swift
        │   ├── HCSerialNumber.swift
        │   ├── HCStartupDisk.swift
        │   ├── HCThunderbolt.swift    ← Thunderbolt / USB4 disk detection (IORegistry), buses and devices (SPThunderboltDataType), ThunderboltStore cache
        │   ├── HCStorageInspector.swift  ← Disk hardware details for the Storage popover
        │   ├── HCTemperatures.swift   ← Temperature sensors (SMC on Intel, HID sensors on Apple Silicon); on Hackintoshes also the main fan
        │   ├── HCUSB.swift            ← Connected USB devices (IORegistry), root port names, USBChanges hot-plug stream
        │   └── HCVersion.swift
        ├── Models/                    ← Shared state, data init, utilities
        │   ├── CreateDataFiles.swift  ← Async creation of temp data files
        │   ├── InitGlobalVariables.swift  ← All global constants and paths
        │   ├── LoadingIndicatorController.swift
        │   ├── SystemFunctions.swift  ← getSysctlValueByKey(), IOKit port helpers, Bundle ext.
        │   ├── Tooltips.swift         ← Lazy tooltip strings (expensive to compute)
        │   └── UpdateController.swift ← Sparkle updater controller wrapper
        ├── Utilities/                 ← Small helpers
        │   ├── CustomLogoConstants.swift  ← UserDefaults key + Notification.Name
        │   ├── InsertExtension.swift  ← String/Data extensions
        │   ├── Reachability.swift     ← Network reachability helper
        │   └── Shell.swift            ← run() function definition
        ├── Views/                     ← All SwiftUI views + AppState
        │   ├── ContentView.swift      ← Root view: LoadingView or FakeSidebarLayout
        │   ├── ViewController.swift   ← OverviewView + OverviewViewModel
        │   ├── ViewControllerDisplays.swift ← DisplaysView + DisplaysViewModel
        │   ├── ViewControllerStorage.swift  ← StorageView + StorageViewModel
        │   ├── ViewControllerAudio.swift    ← AudioView (Hackintoshes): audio system card (driver, codec, layout ID), then the devices of AudioDevicesView
        │   ├── ViewControllerMacAudio.swift ← AudioDevicesView, shared by MacAudioView (real Macs) and AudioView: one expandable card per sound device with volume and mute
        │   ├── ViewControllerNetwork.swift  ← NetworkView: traffic card + one expandable row per connection
        │   ├── NetworkTrafficCard.swift     ← Traffic sampler and chart, card backgrounds (opaque / glass)
        │   ├── ViewControllerBluetooth.swift ← BluetoothView: controller card with its controls, then one expandable row per connected device; Bluetooth rune icon
        │   ├── ViewControllerThunderbolt.swift ← ThunderboltView: bus cards, then device cards, in PagedCarousel
        │   ├── ViewControllerUSB.swift      ← USBView: one expandable row per connected USB device (Network tab style)
        │   ├── ViewControllerTemperatures.swift ← TemperaturesView: one row per sensor, refreshed every 2 s (Sensors tab on Hackintoshes)
        │   ├── TemperatureHistoryCard.swift ← TemperatureSampler and chart of the CPU and GPU temperatures
        │   ├── ViewControllerSupport.swift  ← SupportView
        │   ├── SettingsView.swift           ← Settings window (custom logo)
        │   ├── SettingsWindowController.swift
        │   ├── LanguageSelectorView.swift
        │   ├── LanguageSelectorWindowController.swift
        │   └── WindowController.swift       ← AppState: ObservableObject shared state
        └── {en,es,fr,it,de,ru}.lproj/
            └── Localizable.strings
```

## Architecture & Data Flow

### Startup sequence

```
AppDelegate.init()
  ├── AppState.shared: registers DataFilesCreated notification observer
  │     and checks CreateDataFiles.dataFilesCreated in case files are already ready
  └── CreateDataFiles.getInitDataFilesAsync { }
        └── background thread: runs system_profiler / diskutil commands
              → writes temp files to InitGlobVar.athDirectory (`FileManager.default.temporaryDirectory/.ath`)
              → posts DataFilesCreatedNotification

AppState receives DataFilesCreatedNotification
  └── loadDataAsync()
        └── background thread: HardwareCollector.shared.getAllData()
              ├── prefetches temp files into in-memory cache
              ├── runs system_profiler SPDisplaysDataType (no file; stored in cache)
              ├── calls every HC*.shared.getXxx() to pre-warm lazy vars
              └── sets dataHasBeenSet = true
        → main thread: AppState.isDataLoaded = true → ContentView switches to FakeSidebarLayout
```

### Key singletons

| Singleton | Role |
|---|---|
| `AppState.shared` | `ObservableObject` injected via `.environmentObject`. Drives navigation (`selectedSection`), loading state (`isDataLoaded`), sidebar visibility (`isSidebarVisible`). Also determines `isHackintosh`, `isRealMac`, `shouldShowAudioTab` and `isAudioTabVisible`. Persists window frame via `savedWindowFrame(for:)` / `saveWindowFrame(_:)`. |
| `HardwareCollector.shared` | Central cache. Holds parsed display/storage arrays. `getCachedFileContent(_:)` reads temp files once and caches them. `storeCachedFileContent(_:content:)` populates the cache directly (used for SPDisplaysDataType). |
| `HCVersion.shared` | OS version string, build number, `MacOSVersion` enum (`.bigSur`→`.goldengate`), OS image name. With `SYSTEM_VERSION_COMPAT=1` (set globally by some OCLP users, e.g. with a LaunchAgent running `launchctl setenv`) macOS reports `10.16` from Big Sur on (`ProcessInfo`, `kern.osproductversion`, and `SystemVersion.plist` is redirected to `SystemVersionCompat.plist`, on every volume): `isCompatVersion` detects it, `productVersionIgnoringCompat(plistPath:)` reads the plist with `plutil` in a child process without the variable, and `macOSVersion(forBuild:)` falls back on the build number (Darwin major). The Storage tab does the same for other volumes. Use `osMajorVersion`, not `ProcessInfo`, for version checks. |
| `HCCPU.shared` | CPU brand string and info. |
| `HCRAM.shared` | RAM size string. |
| `HCGPU.shared` | GPU name and info (lazy, reset-able). |
| `HCDisplay.shared` | Primary display summary string (lazy, reset-able). `DisplayResolution` (same file) holds the two resolutions shown in Overview and Displays, as in System Information: `pixels` ("Resolution": the image macOS draws on external displays, the native panel mode on built-in ones) and `interface` ("UI Looks like"). Only one is shown, without label, when they are the same. `isRetina` adds "Retina": Apple displays (EDID vendor `0x610`) drawn at 2x, not other brands in HiDPI. |
| `HCMacModel.shared` | Mac model name + model identifier. |
| `HCSerialNumber.shared` | Serial number + hardware info tooltip. |
| `HCStartupDisk.shared` | Boot volume name + info. |
| `HCBootloader.shared` | Bootloader string (OpenCore/Clover/Apple iBoot/Apple UEFI) + boot-args. Both are `lazy var`. |
| `HCAudio.shared` | Audio codec info (driver, codec, vendor, device, layout). |
| `HCAudioDevices.shared` | Sound outputs and inputs, `[AudioDevice]`, read from CoreAudio (no shell command): name, transport, manufacturer, volume, mute, default device first. `AudioManufacturer.name` takes the manufacturer from `kAudioObjectPropertyManufacturer`, never from translated words of the device name (the upstream app does, hence its "Unknown" for "Micrófono del MacBook Air"); fallbacks: Apple for built-in devices, the vendor ID in the model UID for USB, `HCBluetooth` by MAC address for Bluetooth, the PNP ID table for displays, then brands in the name. macOS names the built-in devices in the system language: `BuiltInAudioName` recomposes those names in the language of the app from their UIDs (`BuiltInSpeakerDevice`, `BuiltInMicrophoneDevice`, `BuiltInHeadphoneOutputDevice`, `BuiltInHeadphoneInputDevice`) and the Mac model, with the wording of macOS's MacAudio.driver (`audio.device.*` strings); `AppleHDAAudioName` does it for the devices of AppleHDA (Hackintoshes, older Intel Macs), whose UIDs don't tell them apart: the name given by macOS is looked up among the `audio.hda.*` strings of the six languages (wording of AppleHDA.kext, don't change it) and shown in the one of the app; other names are kept. Volume and mute are written by `AudioControls` on a serial queue. Pre-warmed when data has loaded, if the Audio tab is visible. |
| `HCNetwork.shared` | Network connections of the current location, one `NetworkInfo` per `SPNetworkDataType` service. Active ones (`isActive`: an IPv4 address that is not self-assigned, 169.254.x.x; one per interface) go first: the primary interface (SystemConfiguration `State:/Network/Global/IPv4`), marked `isPrimary`, then service order. Inactive ones follow, with only name, interface and kind. Services whose interface has `HiddenConfiguration` in the SystemConfiguration preferences (`hiddenInterfaces()`; e.g. en3/en4 on Apple Silicon, the USB-C device-mode NCM interfaces paired with anpi0/anpi1) are left out, as System Settings and `networksetup` do, though `SPNetworkDataType` lists them. Details from `SPNetworkDataType`, `SPEthernetDataType`, CoreWLAN for Wi-Fi (`SPAirPortDataType` only as fallback: it takes several seconds), `ifconfig` and the IORegistry (controller/driver fallback, itlwm shown as Wi-Fi). Without Location Services permission macOS returns `02:00:00:00:00:00` as the Wi-Fi MAC; the factory MAC from `SPNetworkDataType` is shown instead. Pre-warmed by `prewarmInBackground()` at launch (`AppState.startLoading()`), in parallel and outside `getAllData()`, so the Network tab does not wait for `isDataLoaded`; refreshed in the background each time the tab appears and, while it is shown, whenever the network configuration changes (`NetworkChanges.stream()`, an `SCDynamicStore` observer as `AsyncStream`); `refresh()` joins a collection already running. |
| `HCBluetooth.shared` | Bluetooth controller from `SPBluetoothDataType` (state, chipset, firmware, manufacturer, vendor:product ID in `idString`, transport, services, MAC). The Driver row shows the Intel community kexts (`IntelBluetoothFirmware`, `IntelBTUnified`) when loaded, read with `KextManagerCopyLoadedKextInfo`. For a USB controller the Transport row adds, on Hackintoshes only (`AppState.isHackintoshEarly`: `isHackintosh` answered from the bootloader before data has loaded when that settles it), the XHC root port it hangs from (`USB (HS07 port)`): found by walking up the IOService plane from the Bluetooth HCI interface (class 0xE0/1/1) to the port whose parent conforms to `AppleUSBXHCI`. Connected devices (`BluetoothInfo.devices`, `[BluetoothDevice]`, sorted by name) come from `device_connected` in the same report: kind from `device_minorType` or, without it, the name (`BluetoothDeviceKind`), manufacturer from the vendor ID, which can be a Bluetooth SIG or a USB one (`BluetoothVendors`), battery levels (main, or left / right / case). When the report has no level for a device (seen with a Magic Mouse 2), `registryBatteryLevels()` takes it from the `BatteryPercent` property in the IORegistry, matched by MAC address. Pre-warmed like `HCNetwork` (`prewarmInBackground()` in `AppState.startLoading()`), read again every 3 s while the tab is shown (the report takes under 0.1 s; IOBluetooth notifications would need the Bluetooth permission). |
| `ThunderboltStore.shared` | Cache of the Thunderbolt / USB4 buses (`ThunderboltBusInspector.buses()`, `system_profiler SPThunderboltDataType -json`, each bus with its devices, daisy-chained ones included, `upstreamDevice` naming the device in front). Pre-warmed like `HCNetwork` in `AppState.startLoading()`, refreshed in the background each time the Thunderbolt tab appears. |
| `HCUSB.shared` | Connected USB devices read from the IORegistry (no shell command): every `IOUSBHostDevice` except hubs (device class 9 or a hub interface), sorted by location ID. For each: name, vendor (`USB Vendor Name`, else the `USBVendors` table by vendor ID), kind guessed from the interface classes (`USBDeviceKind`, SF Symbol and localized name), the root port it hangs from (walking up the IOService plane to the `AppleUSBHostPort` whose parent conforms to `AppleUSBHostController`; registry name without the location, `HS07`; on Apple Silicon the physical receptacle its `UsbIOPort` points to, the HPM interface `Port-USB-C@2`, shown as `USB-C port 2` (`usb.physical_port`) instead of `usb-drd1-port-hs`) with its controller (`XHC`, left out on Apple Silicon) and `UsbConnector`, the nearest hub in between, `USBPortType` (0 removable, 1 non-removable, 2 built-in, as System Information), `UsbLinkSpeed` / `Device Speed`, `bcdUSB`, `UsbPowerSinkAllocation`, IDs. The connector is only shown for a device plugged straight into the root port. Pre-warmed like `HCNetwork` in `AppState.startLoading()`, refreshed in the background each time the USB tab appears and, while it is shown, when a device comes or goes (`USBChanges.stream()`, IOKit first-match / terminated notifications on `IOUSBHostDevice` as `AsyncStream`). |
| `Tooltips.shared` | Lazy tooltip strings used by OverviewViewModel. |

### Navigation

`AppSection` enum (`.overview`, `.displays`, `.storage`, `.audio`, `.network`, `.bluetooth`, `.usb`, `.temperatures`, `.thunderbolt`, `.support`) is the navigation token. It lives in `AppState.selectedSection`. `ContentView` (via `FakeSidebarLayout`) switches the detail panel by reading this value. The macOS `Window` menu items call `AppDelegate` actions that write to `AppState.selectedSection` directly.

The sidebar is a plain `HStack` (not `NavigationSplitView`), to avoid tap-event reliability issues on macOS Tahoe.

### View / ViewModel pattern

Each tab's view file contains both the SwiftUI `View` struct and a `ViewModel` struct/class:

- `OverviewView` + `OverviewViewModel: ObservableObject` (class, `@StateObject`). Includes a `SerialRow` private struct with show/hide toggle (`isSerialHidden: Bool`). The app name (`CFBundleName`) and version are the first line of the credits in the footer.
- `DisplaysView` + `DisplaysViewModel` (enum with static factory)
- `StorageView` + `StorageViewModel` (enum): one card per local volume, startup disk first (from the launch data), then the other volumes under `/Volumes` read with FileManager, DiskArbitration and IOKit off the main thread, refreshed on mount/unmount. A volume holding another system gets its disk icon (`<release> Internal`, `Windows External`…; the icon depends only on the connection, not on SSD/HDD) and an Operating System row in the popover: macOS from `SystemVersion.plist` (shared by the "- Data" volume of the same APFS volume group), Windows from `Windows\System32\ntoskrnl.exe`, its release from the PE version resource of `kernel32.dll`. Optical drives (`OpticalDriveInspector.drives()` in `HCOpticalDrive.swift`: every `IOCDBlockStorageDevice` nub, i.e. `IOCompactDiscServices` / `IODVDServices` / `IOBDServices`, internal SATA/ATAPI or external USB; `isInternal` from `Physical Interconnect Location`, or from the interconnect when that is missing) get the `internalOpticalDrive` or `externalOpticalDrive` icon (`OpticalDrive.imageName`): a mounted disc is a normal volume card whose popover shows the drive details (`hardwareDetails`, no inspection, no EFI); a drive with no mounted disc gets its own card without usage bar (eject button when a disc is inserted, `ejectBSDName`). Disks on Thunderbolt or USB4 (`ThunderboltDetector` in `HCThunderbolt.swift`: `Physical Interconnect` = Thunderbolt, `IOPCITunnelled`, the Hackintosh `PCI-Thunderbolt` property, a `*Thunderbolt*` IOKit class or an Intel Thunderbolt bridge ID above the disk) get the `externalThunderbolt` icon, `External Thunderbolt` in the card and `Thunderbolt (<protocol>)` in the popover, and always count as external; untested on real hardware, see `DOCS/Thunderbolt-testing.md`. Cards are ordered internal, external, optical, disk images
- `ThunderboltView` (no VM; data from `ThunderboltStore.shared`): one card per bus (`logoThunderbolt`, type, port, speed, vendor, firmware, devices), then one card per connected device (SF Symbol guessed from its name, `guessedSymbol`; disk enclosures, `isStorage`, get the `externalThunderbolt` icon of the Storage tab: a whole disk behind a Thunderbolt tunnel per `ThunderboltDetector` whose IORegistry path names the device's vendor or name, or, if unmatched, the only device whose name gives nothing away; vendor, bus, port, connected to, speed, firmware). A bus keeps every `receptacle_N_tag` (`ThunderboltReceptacle`): a discrete Intel controller has one bus with two receptacles, shown as one `Port N` row each with its speed; Apple Silicon has one bus per receptacle (Port and Speed rows). A device's receptacle comes from the lowest byte of its route string (hex), the host controller adapter, mapped through that adapter's `Socket ID` in the IORegistry (`portOfDevice`); daisy-chained devices take the receptacle of the first device of the chain, page width 400. Thunderbolt disks keep their Storage cards too; the buses are only in this tab. When system_profiler reports no bus (`no_hardware`, or `warning_no_family` on Hackintoshes whose controller runs in firmware-assisted mode, the BIOS setting up the PCIe tunnels), `ThunderboltBusInspector.buses()` falls back on `PCIeTunnelInspector`: every non-tunnelled upstream bridge of a known Intel controller (`controllers`, keyed by the UPSB device ID: Alpine, Titan, Maple Ridge…) gives a card `isPCIeTunnelOnly` (controller name, Thunderbolt generation, status "PCIe tunnel only, no macOS bus", one `Port N` row per downstream bridge other than the NHI and the xHCI, numbered in slot order, with what it tunnels), and every connected port a device card named after the disks below it reached over PCIe (`isStorage`; USB disks on a dock's USB ports are skipped, `isPCIeDisk` / `hangsFromUSB`) or the endpoint `model`, with its chip (`chips` / `vendors` tables, e.g. ASMedia ASM2464PD). No speeds or firmware in that mode. Window menu: USB ⌘7, Temperatures ⌘8, Thunderbolt ⌘9, Support ⌘0
- Displays, Storage and Thunderbolt show two or more cards in `PagedCarousel` (`PagedCarousel.swift`): one card at a time, chevrons, page dots and swipe, no scroll view (a horizontal `ScrollView` made its scroller flash while the sidebar animated)
- Display and Storage cards have no tooltips: a click opens a popover (pointing-hand cursor via `linkPointer()`; `DetailItem` / `DetailsGrid` in `ViewControllerDisplays.swift`). The display popover lists the display's and its GPU's `SPDisplaysDataType` lines (`HardwareCollector.displayDetails` / `displayGPUDetails`, keys and values localized). The storage popover shows mount point, file system and protocol at once, then the disk hardware read by `StorageHardwareInspector.inspect(mountPoint:)` off the main thread (cached per mount point while the tab is open)
- `AudioView` + `AudioViewModel` (plain struct), Hackintoshes only: `AudioSystemCard` (driver, codec, manufacturer, device, layout ID; starts expanded) as the header of `AudioDevicesView`, so the output and input cards of the Mac tab follow below it, only the default ones (`showsOnlyDefault`)
- `MacAudioView` (`AudioDevicesView` with a large `waveform.circle.fill` symbol, `AudioTabIcon`, as header; no VM; data from `HCAudioDevices.shared`), real Macs only, adapted from the Audio tab of the upstream iTGower/AboutThisMac: Output and Input sections with one card per device, same layout as the Bluetooth tab. Header with name and `transport · manufacturer` (plus a "Default" badge when the section has several devices), details when expanded (class, device, manufacturer), mute button and volume slider always at the bottom. Follows `AudioChanges.stream()` (CoreAudio property listeners) while shown; the slider ignores those readings while it is dragged
- `NetworkView` (no VM; data from `HCNetwork.shared`, `[NetworkInfo]`; design from the Network tab of AboutThisMac): a scroll view (max. width 480, no scroll indicators) with `NetworkTrafficCard` and one `NetworkRow` per connection, as in System Settings. Active rows have a chevron and expand to `NetworkDetails` (one at a time, scrolled into view) and, with two or more active, the primary one shows "Primary connection"; inactive rows are greyed out, without chevron or details. `NetworkTrafficSampler` reads the 64-bit counters of the `en*` interfaces with `sysctl` (`NET_RT_IFLIST2`) every second while the tab is shown and keeps 40 samples for the chart (Swift Charts). Card backgrounds come from `networkCardBackground(isHovered:)`: `OpaqueNetworkCard` or `GlassNetworkCard`, both compiled in the two repositories, only the active line differs. `MACAddressRow` in this file (hidden MAC with an eye button) is shared with the Bluetooth tab
- `BluetoothView` (no VM; data from `HCBluetooth.shared`): same layout as the Network tab. First `BluetoothControllerCard`: state and chipset, power switch next to the chevron (the header is two buttons with the switch in between, not one button around it), details when expanded, and the Restart Service and Bluetooth Settings buttons always at the bottom of the card. Then, while Bluetooth is on, one `BluetoothDeviceRow` per connected device with symbol, name, `kind · manufacturer`, battery and chevron. The controller starts expanded and is independent of the devices (one of these expanded at a time); the devices header has a refresh button. Services are drawn one by one in rounded boxes (`BluetoothServicesRow`, `WrappingLayout`), each with a tooltip from `BluetoothServices.explanation` (`bluetooth.service.*` strings). A `.task` loop reloads every 3 s, except while the power is changing or the service restarting; devices that come and go are animated
- `USBView` (no VM; data from `HCUSB.shared`, `[USBDevice]`): same layout as the Network tab (scroll view, max. width 480, `networkCardBackground`), one `USBDeviceRow` per device with the kind's SF Symbol, name, `vendor · port` and a chevron that expands `USBDeviceDetails` (one at a time, scrolled into view): device type, manufacturer, port (`HS05 (XHC)`), hub, connector, connection type, link speed, USB version, power, vendor:product ID; empty values are left out
- `TemperaturesView(isHackintosh:)` (`TemperatureSampler` in `TemperatureHistoryCard.swift` reads the sensors every 2 s and keeps 60 samples; adapted from the sensors tab of the upstream iTGower/AboutThisMac, without its fan control). Two versions under `AppSection.temperatures`, both ending with `TemperatureHistoryCard` (Swift Charts, CPU and GPU, values in the legend while hovering). Shown when `AppState.isTemperaturesTabVisible` (`isRealMac || isHackintoshEarly`; sidebar, detail view and `validateMenuItem`, which also sets the menu title). **Hackintoshes**: called "Sensors" (`segment.title.sensors`), data from `HCTemperatures.readHackintosh()`: only CPU and GPU temperatures, on purpose (no SSD, memory, Wi-Fi or airflow rows), and only the main fan (`mainFan()`, first header with a speed or a maximum); no power readings, on purpose. The AMD GPU temperature comes from `PerformanceStatistics` of `IOAccelerator` when the SMC has no `TG0D`. **Real Macs**: temperatures only, from `HCTemperatures.read()`. `isRealMac` is true for Apple iBoot, for Apple UEFI (unless `isHackintosh` finds a Hackintosh-only audio driver once data has loaded) and for OpenCore + OCLP when `!isHackintosh` once data has loaded; false for Clover, OpenCore without OCLP, and while OpenCore + OCLP is unsettled. The tab shows one row per sensor kind that reports a value (CPU, GPU, SSD, memory, Wi-Fi, battery, airflow), SSDs one row each with model and BSD name (sorted disk0, disk1…), the CPU and GPU model and the memory type as the second line of their rows (`SensorDetails`, simplified from the Overview snapshot `appState.overviewData`: `Apple M4`, `Intel Core i9-9900K`, `LPDDR5`), SF Symbol on the left, value in green / orange / red (< 55 °C, < 75 °C, above) from `TemperatureColor`, darker shades in light mode so they stay readable. Read off the main thread every 2 s while the tab is shown (`.task` loop, cancelled when it disappears). Intel Macs: AppleSMC keys, then the HID sensors as fallback; Apple Silicon: the private `IOHIDEventSystemClient` functions, looked up with `dlsym`, sensors classified by product name. SSDs on both (`DriveTemperatures`): the SMART data of every `IONVMeBlockStorageDevice` and `IOAHCIBlockStorageDevice` through the IOKit SMART plug-ins (`kIONVMeSMARTUserClientTypeID` / `kIOATASMARTUserClientTypeID`, the ones smartctl uses, no root needed), called through their COM vtables (`SMARTReadData` at byte offset 40 for NVMe, 72 for ATA); NVMe temperature in kelvin at bytes 1-2, ATA attribute 194 (190 as fallback); `Medium Type` = Rotational is skipped so hard disks are not woken up; when no drive answers, the single SSD sensor of the SMC / HID is shown. The plug-in must be freed with `IODestroyPlugInInterface`, not `Release`: the SMART user client is exclusive and `Release` leaves it open (`kIOReturnExclusiveAccess` on the next read). Needs the app to stay unsandboxed (AppleSMC user client)
- `SupportView` (no dedicated VM, links are inline)
- `SettingsView` + `SettingsViewModel: ObservableObject`

### Shell execution

All subprocess calls go through `run(_ command: String) -> String` in `Shell.swift`. It launches `/bin/zsh -c <command>`, reads stdout, and returns the result. **Important:** `waitUntilExit()` is intentionally NOT called (see comment in `Shell.swift`) – `readDataToEndOfFile()` already blocks until the subprocess closes stdout, and calling `waitUntilExit()` would additionally spin the RunLoop, allowing nested SwiftUI updates to fire during a render pass and trigger "setting value during update" assertion crashes. All `run()` calls must happen on background threads.

## Temp Files

Data is collected into `InitGlobVar.athDirectory` (`FileManager.default.temporaryDirectory/.ath`) inside the app sandbox temp container and deleted on termination.

| File path constant | Content |
|---|---|
| `InitGlobVar.hwFilePath` | `system_profiler SPHardwareDataType` |
| `InitGlobVar.sysmemFilePath` | `system_profiler SPMemoryDataType` |
| `InitGlobVar.bootvolnameFilePath` | `diskutil info /` |
| `InitGlobVar.bootvollistFilePath` | `diskutil list /` |
| `InitGlobVar.storagedataFilePath` | `system_profiler SPStorageDataType` |
| `InitGlobVar.scrFilePath` | Virtual key – `system_profiler SPDisplaysDataType` result is stored directly into the `HardwareCollector` cache under this key (never written to disk) |
| `InitGlobVar.oclpXmlFilePath` | `/System/Library/CoreServices/OpenCore-Legacy-Patcher.plist` (system file, read-only) |

## Audio Tab Visibility

There are two Audio tabs under the same `AppSection.audio`: `AudioView` on Hackintoshes, when `AppState.shouldShowAudioTab`, and otherwise `MacAudioView` when `AppState.isRealMac`. `AppState.isAudioTabVisible` (either of them) drives the sidebar and the menu. The rules below are those of the Hackintosh one:

1. `AppState.isHackintosh` → true when bootloader is Clover; true when bootloader is OpenCore without OCLP; true when bootloader is OpenCore with OCLP **and** `HCAudio` reports an expected driver (`AppleALC`, `SimpleHDA`, `VoodooHDA`, `HDAUniversal`, `IOAudioHDA`, `USB`, `HDMI`, or `DisplayPort`). Always false on Apple iBoot (Apple Silicon). On Apple UEFI (or an unknown bootloader) true only with a Hackintosh-only driver (`hackintoshOnlyAudioDrivers`: `AppleALC`, `SimpleHDA`, `HDAUniversal`, `IOAudioHDA`, `VoodooHDA`), the fallback for OpenCore systems whose bootloader was not detected; USB, eqMac, HDMI and DisplayPort audio do not count there, since real Macs use them too.
2. `AppState.shouldShowAudioTab` → true when `isHackintosh` AND `HCAudio` reports driver = `AppleALC`, `SimpleHDA`, `VoodooHDA`, `HDAUniversal`, `IOAudioHDA`, `USB`, `HDMI`, or `DisplayPort`.
3. The `Audio` menu item in AppDelegate is also validated, against `isAudioTabVisible`.
4. IOAudioHDA (chris1111, standalone HDA driver without Lilu or AppleHDA) is read from its `IOAudioHDAController` nodes (`ioreg -c IOAudioHDAController`): the one whose `IOAudioHDAState` starts with `engine-active` (the GPU HDMI controllers report `detected-no-output`), codec from `IOAudioHDACodecs` (first non-HDMI `VendorID`), controller from the `IOAudioHDAController` property (`8086:a348 …`). It has no layout ID. Checked before AppleALC, since it takes the controller from AppleHDA.

## Localization

- All user-facing strings use `NSLocalizedString("key", comment: "…")`.
- String files live at `{lang}.lproj/Localizable.strings`.
- Supported languages: `en`, `es`, `de`, `fr`, `it`, `ru`.
- Language is changed at runtime by writing `[langCode]` to `UserDefaults "AppleLanguages"` and restarting the app. The Language Selector window (`LanguageSelectorView`) handles this.
- When adding a new string, add it to all six `.strings` files. The key in every file must match exactly.

## Assets

Assets are in `Assets.xcassets`. Notable image sets:

- `Golden Gate`, `Tahoe`, `Sequoia`, `Sonoma`, `Ventura`, `Monterey`, `Big Sur`, etc. – OS badge images used in Overview.
- `{OS} Internal`, `{OS} External` – Storage tab disk icons of volumes holding a system (`{OS}` is a macOS release, `Windows` or `Linux`). The drawing tells the connection, whatever the medium: internal disks (SSD or HDD) get the hard-disk drawing, external disks (SSD, HDD, flash, disk images) the solid-state drawing, without the USB trident.
- `internalDisk`, `externalDisk` – Generic Storage tab disk icons (grey, same two drawings), for volumes without an operating system (or when the OS-specific icon is missing).
- `externalThunderbolt` – Storage tab icon of disks on Thunderbolt / USB4, whatever system they hold (source: `Thunderbolt-External-SSD.html` / `Thunderbolt-Drive.js` in the sibling `Iconos` repository, scaled to 256×256).
- `internalOpticalDrive`, `externalOpticalDrive` – Storage tab icons of internal and external optical drives and their discs, the external one with the orange tint (source: `Optical-Drive.html` / `.js` in the sibling `Iconos` repository).
- `genericMacBook`, `genericMacBook{BigSur,Monterey,Ventura,Sonoma,Sequoia,Tahoe,GoldenGate}` – Built-in / MacBook display icons (one per macOS version, selected at runtime by `genericMacBookImageNameForCurrentOS()`).
-  `genericLCD`, `genericLCD{BigSur,Monterey,Ventura,Sonoma,Sequoia,Tahoe,GoldenGate}` – Generic internal LCD icons (one per macOS version, selected at runtime by `genericLCDImageNameForCurrentOS()`).
- `genericImac`, `genericImac{BigSur,Monterey,Ventura,Sonoma,Sequoia,Tahoe,GoldenGate}` – Generic internal Imac icons (one per macOS version, selected at runtime by `genericImacImageNameForCurrentOS()`).
- `iPad` – Specific external display icon.
- `Audio` – Audio tab icon.
- `AppIcon` – App icon.

## Settings (Custom Logo)

- The Settings window (`⌘,`) lets users drag-drop a 1024×1024 PNG to replace the macOS badge in Overview.
- The dropped image is **copied** into the app's Application Support folder (`customLogo.png`) via `CustomLogoConstants.savedLogoURL`, so it persists across app runs within the sandbox. The path to that copy is saved to `UserDefaults` under key `"customLogoPath"` (`CustomLogoConstants.customLogoPathKey`).
- On reset, the copy is deleted from Application Support and the `UserDefaults` entry is removed.
- A `Notification.Name.customLogoDidChange` notification is posted when the logo changes; `OverviewViewModel` listens and reloads.

## Sparkle Auto-Updater

- `UpdaterController` wraps `SPUStandardUpdaterController` from the Sparkle SPM package (minimum 2.9.4; `Package.resolved` currently pins 2.10.1).
- It publishes `canCheckForUpdates` so `AppDelegate.validateMenuItem` can enable/disable the menu item.
- The "Check for Updates…" menu item (`⌘U`) calls `updaterController?.checkForUpdates()`.
- `SUFeedURL` in `Info.plist` points to `appcast-6.xml` on `main` of About-This-Hack (raw.githubusercontent.com); in About-This-Hack-glass it points to `appcast-6glass.xml` in that same place. `publish.sh` keeps both up to date.

## Building

- Open `About This Hack.xcodeproj` in a current Xcode release with Swift 6 support.
- Xcode resolves the Sparkle SPM package automatically on first open/build.
- Target: macOS 13.5+, architecture: universal (Apple Silicon + Intel).
- The `AboutThisHackTests` XCTest target includes:
  - Formatting checks for processor and bootloader output, plus system-version comparison.
  - Localization key parity checks across `en`, `de`, `es`, `fr`, `it`, and `ru`.
  - Live hardware collector checks. These wait up to 60 seconds for `AppState.isDataLoaded` before reading collector values.
  - An audio collector check that runs only when `AppState.shouldShowAudioTab` is true; otherwise XCTest skips it.
- Run the tests from `Xcode-project` with:
  ```sh
  xcodebuild test -project "About This Hack.xcodeproj" -scheme "About This Hack" -destination platform=macOS
  ```
  In About-This-Hack-glass the scheme is `About This Hack-glass`:
  ```sh
  xcodebuild test -project "About This Hack.xcodeproj" -scheme "About This Hack-glass" -destination platform=macOS
  ```
- The app is storyboard-free: `NSPrincipalClass` points to `AppDelegate`, and `AppDelegate.main()` is the entry point (marked `@main`).
- Demo Thunderbolt data for README screenshots: Debug builds launched with `-ATHDemoThunderbolt YES` (in the shared scheme under Run → Arguments Passed On Launch, unchecked by default; not an environment variable) show, in the Thunderbolt tab, the Mac's real buses with a fake disk enclosure (OWC Envoy Ultra) plugged into the first one and a fake eGPU (AMD Radeon RX 6600 XT) daisy-chained behind it (on a Mac with no bus, a fake Alpine Ridge controller with both), and the disk in the Storage tab. Code in `ThunderboltDemo` (`HCThunderbolt.swift`) and `demoThunderboltVolume()` (`ViewControllerStorage.swift`), inside `#if DEBUG`, so Release builds do not contain it.
- Demo Bluetooth devices: Debug builds launched with `-ATHDemoBluetooth YES` (same place in the shared scheme, also unchecked) add AirPods Pro, a Magic Keyboard and a DualSense controller that connects and disconnects every 10 seconds. Code in `BluetoothDemo` (`HCBluetooth.swift`), inside `#if DEBUG`.

## Releasing

1. Raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` (plain build number, e.g. `1665`) in the project.
2. Commit and push. `./Scripts/release.sh` first stops if release `<version>` already exists on GitHub, if `appcast-6.xml` announces a higher build, or if there are uncommitted changes (`ALLOW_DIRTY=1` builds a test DMG that can't be published). It then archives, signs with Developer ID, notarizes, and builds `Distribute/About.This.Hack.<version>.dmg` (signed, notarized, stapled) with appdmg (npm), plus `About.This.Hack.<version>.dmg.commit` holding the commit it was built from. `Distribute/` is git-ignored.
3. `RELEASE_TITLE='Summary' RELEASE_NOTES=$'First change\nSecond change' RELEASE_NOTES_ES=$'Primer cambio\nSegundo cambio' ./Scripts/publish.sh` requires a clean `main` equal to `origin/main`, creates the GitHub Release tagged on the DMG's commit, signs the DMG for Sparkle, adds a "What's New in About This Hack <version>" list (and its Spanish version, "Novedades de About This Hack <version>", from `RELEASE_NOTES_ES`, also required) to `appcast-6.xml` and an entry to `Releases-changelog.md` (`RELEASE_TITLE` is optional), commits and pushes both to `main`, and checks that the feed's DMG URL downloads. Run again after a failure half way, it finishes the job instead of creating the release twice.

Conventions the scripts follow, keep them if you change the scripts:

- Tags and GitHub Release titles are the plain version (`5.1.5`), without a `v` prefix.
- `appcast-6.xml` is the feed in `SUFeedURL`; it has a single `<item>` pointing at `About.This.Hack.<version>.dmg`, with two descriptions, `<description xml:lang="en">` and `<description xml:lang="es">`, that keep the "What's New" / "Novedades" history, newest first. Sparkle picks the one that matches the language of the app (English for the other languages); keep `xml:lang` on both. Don't edit the enclosure or version fields by hand; `publish.sh` rewrites them.
- The glass variant: after publishing `<version>` here, run `./Scripts/release.sh` and then `RELEASE_NOTES=… RELEASE_NOTES_ES=… ./Scripts/publish.sh` in About-This-Hack-glass (same version and build). The scripts are the same files in both repositories and detect the glass project by its `About This Hack-glass` target. They build `About.This.Hack-glass.<version>.dmg` (cache `~/Library/Caches/AboutThisHackRelease-glass`), add it to the existing release `<version>` of perez987/About-This-Hack, and update `appcast-6glass.xml` in the About-This-Hack checkout next to it (`../About-This-Hack`), which must also be clean and in step with `origin/main`. No changelog entry for glass.

## Agent Quickstart (for new tasks)

Use this checklist when starting a new session:

1. Read `README.md` and this file to confirm current behavior and constraints.
2. If touching UI/navigation: inspect `Views/ContentView.swift`, `Views/WindowController.swift`, and `AppDelegate.swift`.
3. If touching hardware data: inspect `HardwareCollector.swift` plus relevant `HardwareCollectors/HC*.swift`.
4. If adding user-visible text: update all `Localizable.strings` files in `en/es/fr/it/de/ru`.
5. If adding shell/system calls: keep them off the main thread and route through `run(_:)`.
6. If changing updater behavior: verify `Models/UpdateController.swift` and Sparkle wiring in `AppDelegate`.

## Task-to-File Map (fast lookup)

Paths are relative to `Xcode-project/`.


- App lifecycle and menu/actions: `About This Hack/AppDelegate.swift`
- Shared app state and tab routing: `About This Hack/Views/WindowController.swift`
- Root layout / sidebar / detail switching: `About This Hack/Views/ContentView.swift`
- Hardware aggregation cache and preload: `About This Hack/HardwareCollector.swift`
- Startup data file generation: `About This Hack/Models/CreateDataFiles.swift`
- Global constants/paths: `About This Hack/Models/InitGlobalVariables.swift`
- Shell helper: `About This Hack/Utilities/Shell.swift`
- Overview tab: `About This Hack/Views/ViewController.swift`
- Displays tab: `About This Hack/Views/ViewControllerDisplays.swift`
- Storage tab: `About This Hack/Views/ViewControllerStorage.swift`
- Audio tab (Hackintoshes): `About This Hack/Views/ViewControllerAudio.swift` + `HardwareCollectors/HCAudio.swift`
- Audio tab (real Macs): `About This Hack/Views/ViewControllerMacAudio.swift` + `HardwareCollectors/HCAudioDevices.swift`
- Network tab: `About This Hack/Views/ViewControllerNetwork.swift` + `Views/NetworkTrafficCard.swift` + `HardwareCollectors/HCNetwork.swift`
- Bluetooth tab: `About This Hack/Views/ViewControllerBluetooth.swift` + `HardwareCollectors/HCBluetooth.swift`
- Thunderbolt tab: `About This Hack/Views/ViewControllerThunderbolt.swift` + `HardwareCollectors/HCThunderbolt.swift`
- USB tab: `About This Hack/Views/ViewControllerUSB.swift` + `HardwareCollectors/HCUSB.swift`
- Temperatures tab: `About This Hack/Views/ViewControllerTemperatures.swift` + `Views/TemperatureHistoryCard.swift` + `HardwareCollectors/HCTemperatures.swift`
- Support tab: `About This Hack/Views/ViewControllerSupport.swift`
- Settings + custom logo flow: `About This Hack/Views/SettingsView.swift`
- Language picker window: `About This Hack/Views/LanguageSelectorView.swift`

## Common Pitfalls

- **Never call `run()` on the main thread.** `waitUntilExit()` is not called, but `readDataToEndOfFile()` still blocks; calling `run()` from a SwiftUI body-evaluation pass on the main thread allows spin-loop interactions with the RunLoop and causes "setting value during update" crashes. Pre-warm all lazy hardware vars in `HardwareCollector.getAllData()` on a background thread.
- **`HardwareCollector.clearCache()` + `reset()`** must be called if hardware data needs to be refreshed (it resets `HCGPU` and `HCDisplay` lazy vars).
- **`HCBootloader` lazy vars** (`bootloaderInfo`, `bootargsInfo`) are expensive (shell calls). They must be pre-warmed on a background thread inside `getAllData()`.
- **`Tooltips._macModeltoolTip`** runs `system_profiler SPPCIDataType` and must be pre-warmed on a background thread (done in `AppState.loadDataAsync()`).
- **Sidebar toggle animation** uses `withAnimation(.easeInOut(duration: 0.25))`. The sidebar and divider use `.transition(.move(edge: .leading))` / `.transition(.opacity)`.
- **`run()` does not call `waitUntilExit()`** by design (see `Shell.swift` comment). `readDataToEndOfFile()` already provides the necessary blocking; adding `waitUntilExit()` would spin the RunLoop. This is intentional and must not be reverted.
- **Opaque vs. translucent windows**: on `main` the windows are opaque. The transparent/liquid-glass setup (`NSWindow.isOpaque = false`, `backgroundColor = .clear`, `titlebarAppearsTransparent = true`, plus some `.ultraThinMaterial` backgrounds) is kept commented out, marked `transparent window` / `TRANSPARENT WINDOW`, in `AppDelegate.swift`, `SettingsWindowController.swift`, `LanguageSelectorWindowController.swift`, `SettingsView.swift`, `ContentView.swift` and `NetworkTrafficCard.swift` (there, the opaque line must be commented out). Uncommenting it gives the `About This Hack-glass` variant, distributed as `About.This.Hack-glass.<version>.dmg`.
- **Keep About-This-Hack and About-This-Hack-glass identical** except for the glass-specific bits: that transparent-window code, the app target/product name `About This Hack-glass` (project file) and its shared scheme `About This Hack-glass` (`xcshareddata/xcschemes/About This Hack-glass.xcscheme`, same contents as `About This Hack.xcscheme`; the project file keeps the name `About This Hack.xcodeproj` in both), `@testable import About_This_Hack_glass` in the tests, `SUFeedURL` (`appcast-6glass.xml`), and the "Make Primary" feature of the Network tab (next point). Everything else, including the version numbers and the scripts, is copied over from About-This-Hack.
- **"Make Primary" (Network tab) exists only in About-This-Hack-glass**, on purpose: a button that makes another active connection the primary one. Don't port it here, and don't lose it when syncing to glass: there it lives in `HCNetwork.swift`, `ViewControllerNetwork.swift`, the `network.makePrimary*` keys of the six `Localizable.strings`, `README.md` and `CLAUDE.md`. Merge changes into those files instead of copying them whole from this repository.
- **`AppSection.audio`** is filtered out of the sidebar list when `isAudioTabVisible` is false.

## Where to Look for Things

| Need to… | Look in |
|---|---|
| Add/change a hardware data field | `HardwareCollectors/HC*.swift` + update the relevant ViewModel in `Views/ViewController*.swift` |
| Add a new tab | Add a case to `AppSection` in `WindowController.swift`, add a new view file in `Views/`, update `FakeSidebarLayout.detailView`, add menu item in `AppDelegate.createMainMenu()` |
| Change the Language menu | `AppDelegate.insertLanguageMenu()` – inserts a "Language" submenu (⌘L) between the main app menu and the Window menu |
| Change global paths or URLs | `Models/InitGlobalVariables.swift` |
| Add/edit a Localized string | All six `{lang}.lproj/Localizable.strings` |
| Change update checker | `Models/UpdateController.swift` (Sparkle `SPUStandardUpdaterController`) |
| Change window appearance | `AppDelegate.createAndShowMainWindow()` |
| Change Settings/custom logo logic | `Views/SettingsView.swift` + `Utilities/CustomLogoConstants.swift` |
| Change tooltip content | `Models/Tooltips.swift` |
| Change sidebar navigation model | `Views/WindowController.swift` (AppState + AppSection) |
| Change how data files are created | `Models/CreateDataFiles.swift` |
| Change how data is read and cached | `HardwareCollector.swift` |
| Understand SIP reading | `HardwareCollectors/HCVersion.swift` (`csrActiveConfig()` uses `dlsym` to call `csr_get_active_config`) |
