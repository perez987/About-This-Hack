# Releases Changelog

## 5.7.9 - Jan 2, 2027

- Show the app version in Overview
- Add release notes in Spanish to the update dialog
- Update copyright year

## 5.7.8 - Dec 31, 2026

- Show both display resolutions in Overview and Displays (resolution in pixels and the one the interface looks like)

## 5.7.7 - Dec 27, 2026

- Remove the Export Report button from the Support tab and its menu item
- Remove unused code

## 5.7.5 - Dec 27, 2026

- Add a large waveform symbol to the Audio tab of real Macs, above the output and input devices

## 5.7.4 - Dec 26, 2026

- Show only the default audio devices on Hackintoshes
- Show the names of built-in audio devices in the language of the app
- Improve audio and Bluetooth sections of the system report

## 5.7.3 - Dec 26, 2026

- Add sound devices to Hackintosh Audio tab and improve Bluetooth tab

## 5.7.2 - Dec 26, 2026

- Show the same display resolution in Displays and Overview

## 5.7.1 - Dec 25, 2026

- Show missing battery level of Bluetooth devices (e.g. Apple Magic Mouse 2)

## 5.7.0 - Dec 24, 2026

- Add Sensors tab on Hackintosh machines with temperature chart
- Add temperature chart to the temperatures tab of real Macs

## 5.6.9 - Dec 23, 2026

- Show built-in audio device names in the app language

## 5.6.8 - Dec 23, 2026

- Add Audio tab for real Macs: one expandable card per sound output and input device.

## 5.6.7 - Dec 22, 2026

- Improve icon legibility in the glass version when there is a light background behind the app

## 5.6.6 - Dec 22, 2026

- Redesign Bluetooth tab with the controller and the connected devices
- Update the list when a device connects or disconnects

## 5.6.5 - Dec 22, 2026

- Add USB tab with info about the connected devices
- Show physical USB-C port names on Apple Silicon in the USB tab
- Move Thunderbolt tab to last place before Support

## 5.6.3 - Dec 21, 2026

- Hide network services marked as hidden by macOS

## 5.6.2 - Dec 19, 2026

- Redesign Network tab with traffic chart and connection list
- Design based on the Network tab of iTGower/AboutThisMac

## 5.6.1 - Dec 18, 2026

- Thunderbolt: fixed the names of two Intel Alpine Ridge controllers (JHL6540 and JHL6340 were swapped)
- Thunderbolt: on controllers without a macOS bus, a dock is no longer named after a USB disk plugged into it

## 5.6.0 - Dec 17, 2026

- Thunderbolt: Intel controllers that macOS has no bus for (Hackintosh cards in firmware-assisted mode) are now shown
- Enclosures on those controllers get their own card, named after their disks, with their chip

## 5.5.8 - Dec 16, 2026

- IOAudioHDA: Audio tab shows the analog codec (e.g. Realtek ALC1220) instead of the GPU's HDMI controller

## 5.5.7 - Dec 16, 2026

- Add Temperatures tab: CPU, GPU, SSD, memory and other sensors, colors readable in light and dark mode
- Temperatures tab on real Macs only, hidden on Hackintoshes
- CPU and GPU model and memory type under their temperatures
- Real Macs with USB, HDMI or DisplayPort audio no longer show the Audio tab

## 5.5.5 - Dec 14, 2026

- Move Thunderbolt to its own tab
- One card per Thunderbolt / USB4 bus, then one card per connected device

## 5.5.4 - Dec 13, 2026

- Add IOAudioHDA detection, it appears on the Audio tab

## 5.5.3 - Dec 13, 2026

- Show Thunderbolt 1 speed as 10 Gb/s x2 on recent macOS

## 5.5.2 - Dec 13, 2026

- Network tab: carousel with one card per active connection

## 5.5.1 - Dec 12, 2026

- Show the real macOS version with SYSTEM_VERSION_COMPAT=1, set by some OCLP users
- New internal/external optical drive and Thunderbolt icons

## 5.5.0 - Dec 12, 2026

- Disk icons now tell how the disk is connected, whatever its medium: internal disks get the hard-disk drawing, external disks (and disk images) the solid-state drawing
- Fix the phantom Thunderbolt bus 0 card shown on systems without Thunderbolt

## 5.4.8 - Dec 11, 2026

- Update logo for Thunderbolt buses in the Storage tab

## 5.4.7 - Dec 11, 2026

- Add detection of Thunderbolt buses, Bluetooth controls and system report export

## 5.4.6 - Dec 11, 2026

- Update external and internal optical drive icons

## 5.4.5 - Dec 11, 2026

- Use separate icons for internal and external optical drives
- Update icons without the general style, thanks to [chris1111](https://github.com/chris1111)
- Add support for Thunderbolt drives

## 5.4.4 - Dec 10, 2026

- Add support for optical drives in Storage tab

## 5.4.3 - Dec 10, 2026

- Update external and internal disk generic icons

## 5.4.2 - Dec 9, 2026

- Use generic disk icons for volumes without an operating system

## 5.4.1 - Dec 9, 2026

- Add high-quality disk icons, thanks to [chris1111](https://github.com/chris1111)

## 5.4.0 - Dec 9, 2026

- Infinite scroll in the carousel of Storage tab
- EFI partition controls in the disks popover
- Storage list reloads when a volume is renamed

## 5.3.9 - Dec 8, 2026

- Update the Windows drive icons with high-quality alternatives

## 5.3.8 - Dec 8, 2026

- Show the installed macOS disk icon for other volumes in Storage

## 5.3.7 - Dec 8, 2026

- Add eject button to Storage tab
- Idea comes from iTGower/AboutThisMac upstream, with modifications

## 5.3.6 - Dec 7, 2026

- Add details popovers to Displays and Storage cards
- Fix the startup disk always being shown as HDD

## 5.3.5 - Dec 7, 2026

- Update localizations in the disks tab (System disk → Storage)

## 5.3.4 - Dec 6, 2026

- Carousel for Displays and Storage tabs
- Displays: replace the horizontal scroll view with a paged carousel
- Storage: show every mounted local volume (startup disk first) in the same carousel style

## 5.3.3 - Dec 5, 2026

- Relaunch app automatically after changing language

## 5.3.2 - Dec 4, 2026

- Detect display connection type on AMD Polaris GPUs

## 5.3.1 - Dec 3, 2026

- Add USB port to the Transport row of the Bluetooth tab when Transport is USB
- It is disabled in real Macs

## 5.3.0 - Dec 2, 2026

**Bluetooth tab**

- Add Bluetooth tab with information about the active device

## 5.2.0 - Dec 1, 2026

- Faster data loading of the network tab info
- MAC address is hidden by default

## 5.1.9 - Dec 1, 2026

- Add network card showing active connection information

## 5.1.8 - Nov 30, 2026

- Show the display connection type (HDMI, DisplayPort, built-in, etc.) in the Displays tab cards
   - It's a work in progress, feedback are very welcome
- Add scripts to create and publish release and DMG, updating appcast.xml file
- The glass app gets its updates from its own feed (`appcast-6glass.xml`)

## 5.1.4 - Nov 1, 2026

- Add ALC S1220A audio codec detection

## 5.1.3 - Oct 30, 2026

- Minimum target is now macOS Sonoma 13.5+
- Add support for audio by eq-Mac (Bitgapp Ltd)

## 5.1.2 - Oct 20, 2026

- Display SimpleHDA as audio driver when it's installed

## 5.1.1 - Oct 20, 2026

- Fix for GPUs not exposed by Metal or reported with blank/Unknown names (such as `Intel(R) KBL Unknown`)

## 5.1.0 - Oct 19, 2026

- Add macOS XCTest target and coverage

## 5.0.8 - Oct 15, 2026

- Fix: ensure the Audio tab is displayed from the startup

## 5.0.7 - Oct 14, 2026

- Implement a staged startup flow so Overview renders quickly from native APIs, then fills detailed tooltips/hardware data in the background
- Based on [2009-Nissan-Cube](https://github.com/2009-Nissan-Cube/About-This-Hack) latest commits

## 5.0.6 - Aug 31, 2026

- Improve SystemsFunction.swift, thanks to [Ybronst](https://github.com/ybronst)

## 5.0.5 - Aug 25, 2026

- Normalize display refresh rates to whole-number Hz (no decimals)

## 5.0.4 - Aug 24, 2026

- Improved the horizontal scroll bar when 2 or more screens are connected
- Improve detection of Sidecar and AirPlay screens

## 5.0.3 - Aug 19, 2026

- Add Russian language, thanks to [iTGower](https://github.com/iTGower)

## 5.0.2 - Aug 6, 2026

- Serial number is hidden when the app starts

## 5.0.1 - Aug 17, 2026

- Update app icon, thanks to [anto65](https://github.com/antuneddu)

## 5.0.0 - Aug 2, 2026

- Major update: migration to Swift 6 → fix errors and warnings, UI enhancements, more robust logic
- Higher minimum requirements:
   - macOS 15 Sequoia
   - Xcode supporting Swift 6

## 4.6.8 - Dec 16, 2026

- Fix IOAudioHDA audio info showing HDMI controller instead of analog codec
- Add scripts to automate release publishing

## 4.6.7 - Dec 13, 2026

- Support IOAudioHDA in the Audio tab 

## 4.6.6 - Dec 13, 2026

- Show Thunderbolt 1 speed as 10 Gb/s x2 on recent macOS

## 4.6.5 - Dec 13, 2026

- Lower target to macOS 11 Big Sur
- Port Storage and Displays tabs from 5.x.x version

## 4.6.0 - Dec 5, 2026

- Relaunch app automatically after changing language

## 4.4.8 - Jul 31, 2026

- Fix an issue with the bootloader name in the Overview tab:
   - Improve OpenCore detection reliability
   - Revert app sandbox

## 4.4.7 - Jul 13, 2026

- Improve startup disk data detection on Ventura, thanks to [maxpicelli](https://github.com/maxpicelli)

## 4.4.6 - Jul 12, 2026

- App is sandboxed
- Bundled as DMG instead of ZIP to avoid Sparkle updates issues
- Add Sparkle entitlements
- Fix persistence of custom logo
- Minor localization changes in Storage label

## 4.4.4 - Jul 10, 2026

- The app is now notarized by Apple, no more needing Gatekeeper issues

## 4.4.0 - Jul 8, 2026

- Configure the Xcode project to use the `Apple Development` code signing identity

## 4.3.9 - Jul 5, 2026

- Update display to use `UI Looks Like` dimensions when present (scaled dimensions), falling back to `Resolution` (maximum resolution supported by the hardware); this improves reported display resolution for scaled modes

## 4.3.8 - Jun 30, 2026

- Add HDAUniversal audio: detection of `HDAUniversal.kext` (new audio system for Hackintoshes, made by *Mald0n*)

## 4.3.7 - Jun 28, 2026

- Review the Displays tab: display images are now larger
- Use per-macOS-version artwork for built-in screens (MacBook assets), generic external monitors and iMac screens (proper iMac icons has been added)
- Several asset files have been cleaned up and normalized

## 4.3.6 - Jun 27, 2026

- Update `Audio` imageset, thanks to [chris1111](https://github.com/chris1111)
- Adjust sidebar width in `ContentView.swift` to accommodate localized strings

## 4.3.5 - Jun 26, 2026

- Update `Unknown` imageset, used when macOS version is not recognized; thanks to [chris1111](https://github.com/chris1111)

## 4.3.4 - Jun 24, 2026

- Improve Mac model identification
- Refactor SIP detection (drop Objective-C files, not needed anymore)
- Add Sparkle 2.9.3 by SPM replacing the integrated Sparkle `xcframework`
- Update to macOS 27 Golden Gate

## 4.3.2 - May 19, 2026

- Update Sparkle integrated framework to 2.9.2

## 4.3.1 - May 16, 2026

- Add German language (thanks to [kgp-macPro]( https://github.com/kgp-macPro))
- Rename `Storage` to `System disk` in locales

## 4.3.0 - May 15, 2026

- Update Sparkle and app digital signatures by applying `codesign` to the compiled bundle
- Glass version: apply translucent effect to language selector and about dialog 

## 4.2.9 - Embed Sparkle.xcframework

- Embed Sparkle by adding Sparkle.xcframework to the project
- Remove the Swift package product dependency for Sparkle

## 4.2.8 - DisplayPort audio support

- Add DisplayPort audio device support to the Audio tab

## 4.2.7 - Update documentation

- Update Sparkle documentation

## 4.2.6 - HDMI audio support

- Add HDMI audio device support to the Audio tab

## 4.2.5 - USB audio support · Get back Sparkle updater

- Add USB audio device support to the Audio tab
- Replace the custom GitHub-based update checker with Sparkle

## 4.2.4 - Native updater replaces Sparkle

- Sparkle is replaced by a native, lightweight SwiftUI GitHub-based update checker that uses the GitHub versioning API and requires no third-party dependencies
- Localize updater messages

## 4.2.2 - VoodooHDA audio detection

- Improve audio detection and VoodooHDA support via the `getdump` tool (work in progress)
- Fix accents in the French `Localizable.strings` file
- README: Document audio tab behavior, `getdump` requirement for VoodooHDA, and update screenshot references
- Assets: Renamed Audio screenshot for AppleALC and added a VoodooHDA screenshot

## 4.2.0 - Display detection · Audio tab

- Add Audio sidebar tab (work in progress):
  - Displays audio codec information
  - Applies only to Hackintosh having AppleALC enabled
  - Hackintosh using VoodooHDA do not have an audio tab
  - Detection of `alc-layout-id` over `layout-id`
  - Treat OpenCore+OCLP as a Hackintosh (only when audio injection drivers are detected)
- The custom updater system is replaced by Sparkle
- Remove scr.txt intermediary file for SPDisplaysDataType: `system_profiler SPDisplaysDataType` is written to `scr.txt` and then read back into the cache; the file round-trip is unnecessary
- Update Italian translation, thanks to [Anto65](https://github.com/antuneddu)
- Add the refresh rate in the Displays tab
- Add sidebar toggle button to hide / show the sidebar with animation
- Center content when the sidebar is hidden
- Conditionally show scroll indicator in Displays tab: hidden for 1–3 monitors, visible for 4 or more monitors

## 4.0.0 - Migrate to SwiftUI

- Migrate main UI to SwiftUI keeping app functionality
- Add language menu and language selector window (en, es, fr, it)
- Keep existing Settings window (custom logo) behavior
- Minimum target is macOS 13.5+
- Rework the Displays UI to use a horizontal `ScrollView` and enable full display counts (removed hard limit of 3)
- Replace ATHLogger with print statements (error/warning prints where failures are meaningful for debugging)
- Replace macOS version icons with liquid glass badges, thanks to [chris1111](https://github.com/chris1111)
- The app bundle size has been reduced from 29 to 11 MB

## 3.0.0 - Faster startup and custom logo

- Shorter app startup time
- Introduces a new Preferences window for customizing the macOS logo in the Overview tab
- Users can drag and drop a 1024×1024 PNG image to set a custom logo, which is persisted in UserDefaults
- Replaces custom updater system by Sparkle
- Adds missing image assets for Tahoe External/Internal HDD and SSD
- UI fixes for macOS Tahoe
- Minimum target is macOS 11.5+
