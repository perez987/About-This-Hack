import XCTest

@testable import About_This_Hack

final class FormattingTests: XCTestCase {
    func testProcessorFormatting() {
        let processor = HCCPU.shared.getCPU()

        XCTAssertFalse(processor.isEmpty)
        XCTAssertFalse(processor.contains("(R)"))
        XCTAssertFalse(processor.contains("(TM)"))
    }

    func testBootloaderFormatting() {
        let bootloader = HCBootloader.shared.getBootloader()

        XCTAssertFalse(bootloader.isEmpty)
        XCTAssertEqual(
            bootloader,
            bootloader.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        XCTAssertTrue(
            ["Apple iBoot", "Apple UEFI", "OpenCore", "Clover"]
                .contains { bootloader.hasPrefix($0) },
            "Unexpected bootloader format: \(bootloader)"
        )
    }

    func testSystemVersionComparison() {
        HCVersion.shared.getVersion()
        let versionComponents = HCVersion.shared.osNumber
            .split(separator: ".")
            .compactMap { Int($0) }
        XCTAssertGreaterThanOrEqual(versionComponents.count, 2)

        let reportedVersion = OperatingSystemVersion(
            majorVersion: versionComponents[0],
            minorVersion: versionComponents[1],
            patchVersion: versionComponents.dropFirst(2).first ?? 0
        )
        let processInfo = ProcessInfo.processInfo
        XCTAssertTrue(processInfo.isOperatingSystemAtLeast(reportedVersion))
        let version = processInfo.operatingSystemVersion
        XCTAssertFalse(
            processInfo.isOperatingSystemAtLeast(
                OperatingSystemVersion(
                    majorVersion: version.majorVersion + 1,
                    minorVersion: 0,
                    patchVersion: 0
                )
            )
        )
        XCTAssertEqual(reportedVersion.majorVersion, version.majorVersion)
        XCTAssertEqual(reportedVersion.minorVersion, version.minorVersion)
    }

    /// SYSTEM_VERSION_COMPAT=1 makes macOS report 10.16: the release then
    /// comes from the build number.
    func testCompatVersionFallsBackOnBuild() {
        XCTAssertTrue(HCVersion.isCompatVersion("10.16"))
        XCTAssertTrue(HCVersion.isCompatVersion("10.16.1"))
        XCTAssertFalse(HCVersion.isCompatVersion("10.15.7"))
        XCTAssertFalse(HCVersion.isCompatVersion("15.6"))
        XCTAssertEqual(HCVersion.macOSVersion(forBuild: "20G1427"), .bigSur)
        XCTAssertEqual(HCVersion.macOSVersion(forBuild: "24H232"), .sequoia)
        XCTAssertEqual(HCVersion.macOSVersion(forBuild: "25A354"), .tahoe)
        XCTAssertEqual(HCVersion.macOSVersion(forBuild: "26C60"), .goldengate)
        XCTAssertEqual(HCVersion.macOSVersion(forBuild: "19H2036"), .unknown)
        XCTAssertEqual(HCVersion.macOSVersion(forBuild: ""), .unknown)
    }

    func testProductVersionIgnoringCompatReadsSystemVersion() {
        HCVersion.shared.getVersion()
        XCTAssertEqual(
            HCVersion.productVersionIgnoringCompat(
                plistPath: HCVersion.systemVersionPlistPath
            ),
            HCVersion.shared.osNumber
        )
        XCTAssertNil(
            HCVersion.productVersionIgnoringCompat(plistPath: "/nonexistent/it's")
        )
    }
}

final class GPUFallbackTests: XCTestCase {
    private let intelIdentity = HCGPU.PCIIdentity(
        vendorID: 0x8086,
        deviceID: 0x3e98
    )
    private let intelReport = """
        Graphics/Displays:

            Intel UHD Graphics 630:

              Chipset Model: Intel UHD Graphics 630
              Type: GPU
              Bus: Built-In
              VRAM (Dynamic, Max): 1536 MB
              Vendor: Intel (0x8086)
              Device ID: 0x3e98
              Metal Support: Metal 3
              Displays:
                Main Display:
                  VRAM: 999 GB
                  Metal Support: Not an adapter property
        """
    private let amdReport = """
            AMD Radeon RX 580:

              Chipset Model: AMD Radeon RX 580
              VRAM (Total): 8 GB
              Vendor: AMD (0x1002)
              Device ID: 0x67df
              Metal Support: Metal 2
              Displays:
                External Display:
                  Resolution: 1920 x 1080
        """

    func testUnknownMetalNamesFallBack() {
        for name in [
            "Intel(R) KBL Unknown", "Intel(R) KBL uNkNoWn", "UNKNOWN",
            "unknown",
        ] {
            XCTAssertNil(
                HCGPU.nativeSummary(
                    name: name,
                    details: ["1536 MB", "Metal 3"]
                )
            )
        }
    }

    func testMissingAndBlankMetalNamesFallBack() {
        for name: String? in [nil, "", " ", "\t \n"] {
            XCTAssertNil(HCGPU.nativeSummary(name: name, details: ["Metal 3"]))
        }
    }

    func testKnownMetalNamesKeepFormatting() {
        XCTAssertEqual(
            HCGPU.nativeSummary(
                name: "Intel(R) UHD Graphics 630",
                details: ["", "Metal 3"]
            ),
            "Intel(R) UHD Graphics 630 (Metal 3)"
        )
        XCTAssertEqual(
            HCGPU.nativeSummary(
                name: "Apple M4 Pro",
                details: ["", "20-Core", "Metal 4"]
            ),
            "Apple M4 Pro (20-Core, Metal 4)"
        )
        XCTAssertEqual(
            HCGPU.nativeSummary(
                name: "AMD Radeon RX 580",
                details: ["8 GB", "", "Metal 3"]
            ),
            "AMD Radeon RX 580 (8 GB, Metal 3)"
        )
        XCTAssertEqual(HCGPU.nativeSummary(name: " GPU ", details: []), " GPU ")
    }

    func testSingleGPUFallbackKeepsOriginalSummary() {
        XCTAssertEqual(
            HCGPU.profilerSummary(intelReport, selectedIdentity: nil),
            "UHD Graphics 630 1536 MB (Metal 3)"
        )
        XCTAssertEqual(
            HCGPU.profilerSummary(intelReport, selectedIdentity: intelIdentity),
            "UHD Graphics 630 1536 MB (Metal 3)"
        )
    }

    func testSuppliedIntelReportWithoutHexVendorKeepsSummary() {
        let report = intelReport.replacingOccurrences(
            of: "Vendor: Intel (0x8086)",
            with: "Vendor: Intel"
        )
        for identity in [nil, intelIdentity] {
            XCTAssertEqual(
                HCGPU.profilerSummary(report, selectedIdentity: identity),
                "UHD Graphics 630 1536 MB (Metal 3)"
            )
        }
    }

    func testUniquePCIMatchIgnoresProfilerOrder() {
        for report in [
            intelReport + "\n" + amdReport, amdReport + "\n" + intelReport,
        ] {
            XCTAssertEqual(
                HCGPU.profilerSummary(report, selectedIdentity: intelIdentity),
                "UHD Graphics 630 1536 MB (Metal 3)"
            )
            XCTAssertEqual(
                HCGPU.profilerSummary(
                    report,
                    selectedIdentity: HCGPU.PCIIdentity(
                        vendorID: 0x1002,
                        deviceID: 0x67df
                    )
                ),
                "Radeon RX 580 8 GB (Metal 2)"
            )
        }
    }

    func testUnavailableOrMismatchedIdentityReportsAllAdapters() {
        let report = intelReport + "\n" + amdReport
        for identity in [
            nil,
            HCGPU.PCIIdentity(vendorID: 0x8086, deviceID: 0xffff),
            HCGPU.PCIIdentity(vendorID: 0xffff, deviceID: 0x3e98),
        ] {
            XCTAssertEqual(
                HCGPU.profilerSummary(report, selectedIdentity: identity),
                "UHD Graphics 630 1536 MB (Metal 3); Radeon RX 580 8 GB (Metal 2)"
            )
        }
        let missingIDs =
            report
            .replacingOccurrences(
                of: "Vendor: Intel (0x8086)",
                with: "Vendor: Intel"
            )
            .replacingOccurrences(
                of: "Device ID: 0x3e98",
                with: "Device ID: unavailable"
            )
        XCTAssertEqual(
            HCGPU.profilerSummary(missingIDs, selectedIdentity: intelIdentity),
            "UHD Graphics 630 1536 MB (Metal 3); Radeon RX 580 8 GB (Metal 2)"
        )
    }

    func testDuplicatePCIMatchReportsAllAdapters() {
        XCTAssertEqual(
            HCGPU.profilerSummary(
                intelReport + "\n" + intelReport,
                selectedIdentity: intelIdentity
            ),
            "UHD Graphics 630 1536 MB (Metal 3); UHD Graphics 630 1536 MB (Metal 3)"
        )
    }

    func testVRAMIsNotBorrowedFromAnotherGPUOrDisplay() {
        let noVRAM = intelReport.replacingOccurrences(
            of: "VRAM (Dynamic, Max): 1536 MB",
            with: ""
        )
        XCTAssertEqual(
            HCGPU.profilerSummary(
                noVRAM + "\n" + amdReport,
                selectedIdentity: intelIdentity
            ),
            "UHD Graphics 630 (Metal 3)"
        )
        XCTAssertEqual(
            HCGPU.profilerSummary(
                noVRAM + "\n" + amdReport,
                selectedIdentity: nil
            ),
            "UHD Graphics 630 (Metal 3); Radeon RX 580 8 GB (Metal 2)"
        )
    }

    func testSectionHeaderSuppliesMissingChipsetName() {
        let noChipset = intelReport.replacingOccurrences(
            of: "Chipset Model: Intel UHD Graphics 630",
            with: ""
        )
        XCTAssertEqual(
            HCGPU.profilerSummary(noChipset, selectedIdentity: nil),
            "UHD Graphics 630 1536 MB (Metal 3)"
        )
        XCTAssertEqual(HCGPU.profilerSummary("", selectedIdentity: nil), "")
    }
}

final class AudioDriverTests: XCTestCase {
    private func collector(
        simpleHDAOutput: String,
        codecOutput: String = "\"IOHDACodecVendorID\" = 283906592",
        audioOutput: String = "",
        controllerOutput: String = """
        "layout-id" = <07000000>
        "vendor-id" = <86800000>
        "device-id" = <70a10000>
        """
    ) -> HCAudio {
        HCAudio { command in
            switch command {
            case "system_profiler SPAudioDataType 2>/dev/null":
                return audioOutput
            case "ioreg -l -r -c IOHDACodecDevice -w 0 2>/dev/null":
                return codecOutput
            case "ioreg -l -r -n HDEF -w 0 2>/dev/null":
                return controllerOutput
            case "ioreg -p IOService -r -c SimpleHDA -d 1 -w 0 2>/dev/null":
                return simpleHDAOutput
            default:
                return ""
            }
        }
    }

    func testSimpleHDATakesPrecedenceAndPreservesCodecDetails() {
        let appleALC = collector(simpleHDAOutput: "").getAudioInfo()
        let simpleHDA = collector(
            simpleHDAOutput:
                "+-o SimpleHDA  <class SimpleHDA, registered, matched, active>"
        ).getAudioInfo()

        XCTAssertEqual(simpleHDA.driver, "SimpleHDA")
        XCTAssertEqual(simpleHDA.codecName, "Realtek ALC1220")
        XCTAssertEqual(simpleHDA.layoutId, "7")
        XCTAssertEqual(simpleHDA.codecName, appleALC.codecName)
        XCTAssertEqual(simpleHDA.vendorName, appleALC.vendorName)
        XCTAssertEqual(simpleHDA.deviceName, appleALC.deviceName)
        XCTAssertEqual(simpleHDA.layoutId, appleALC.layoutId)
        XCTAssertEqual(simpleHDA.codecHex, appleALC.codecHex)
        XCTAssertEqual(simpleHDA.vendorHex, appleALC.vendorHex)
        XCTAssertEqual(simpleHDA.deviceHex, appleALC.deviceHex)
    }

    func testMissingSimpleHDAKeepsAppleALC() {
        for output in ["", " \n\t"] {
            XCTAssertEqual(
                collector(simpleHDAOutput: output).getAudioInfo().driver,
                "AppleALC"
            )
        }
    }

    func testDefaultUSBAudioKeepsPriorityOverSimpleHDA() {
        let info = collector(
            simpleHDAOutput: "+-o SimpleHDA  <class SimpleHDA>",
            audioOutput: """
                Audio:
                      USB Speakers:
                        Default Output Device: Yes
                        Transport: USB
                        Manufacturer: Test Vendor
                """
        ).getAudioInfo()

        XCTAssertEqual(info.driver, "USB")
        XCTAssertEqual(info.codecName, "USB Speakers")
    }

    func testEqMacOutputIncludesBuiltInCodecAndActiveLayout() {
        let info = collector(
            simpleHDAOutput: "",
            codecOutput: """
                "IOHDACodecVendorID" = 283902595
                "IOAudioEngineDeviceDescription" = {"layout-id"=7}
                """,
            audioOutput: """
                Audio:
                        Internal Speakers (eqMac):
                          Default Output Device: Yes
                          Manufacturer: Bitgapp Ltd
                          Transport: USB
                          Output Source: Internal Speakers (eqMac)
                """,
            controllerOutput: """
                "alc-layout-id" = <0f000000>
                "layout-id" = <07000000>
                """
        ).getAudioInfo()

        XCTAssertEqual(info.driver, "eqMac")
        XCTAssertEqual(info.codecName, "Realtek ALC283")
        XCTAssertEqual(info.vendorName, "Bitgapp Ltd")
        XCTAssertEqual(info.deviceName, "Internal Speakers (eqMac)")
        XCTAssertEqual(info.layoutId, "7")
    }

    func testSimpleHDADoesNotReplaceUnrelatedAudioFallback() {
        let info = collector(
            simpleHDAOutput: "+-o SimpleHDA  <class SimpleHDA>",
            codecOutput: ""
        ).getAudioInfo()
        XCTAssertNotEqual(info.driver, "SimpleHDA")
    }

    func testIOAudioHDAReportsActiveControllerCodec() {
        let ioreg = """
            +-o IOAudioHDAController  <class IOAudioHDAController, id 0x100000353, registered>
                {
                  "IOAudioHDAState" = "detected-no-output"
                  "IOAudioHDAController" = "1002:ab28 GCAP=0x5001 HDA 1.0 OSS=5 ISS=0 BSS=0"
                  "IOAudioHDACodecs" = ({"Address"=0,"VendorID"="0x1002aa01","FunctionGroups"=()})
                }
            +-o IOAudioHDAController  <class IOAudioHDAController, id 0x100000305, registered>
                {
                  "IOAudioDeviceManufacturerName" = "chris1111"
                  "IOAudioHDACodecs" = ({"Address"=0,"VendorID"="0x10ec1220","FunctionGroups"=()})
                  "IOAudioHDAController" = "8086:a348 GCAP=0x9701 HDA 1.0 OSS=9 ISS=7 BSS=0"
                  "IOAudioHDAState" = "engine-active-in-out"
                }
            """
        let info = HCAudio { command in
            command.contains("-c IOAudioHDAController") ? ioreg : ""
        }.getAudioInfo()

        XCTAssertEqual(info.driver, "IOAudioHDA")
        XCTAssertEqual(info.codecName, "Realtek ALC1220")
        XCTAssertEqual(info.vendorName, "Realtek Semiconductor Co., Ltd.")
        XCTAssertEqual(info.deviceName, "Intel Cannon Lake PCH cAVS")
        XCTAssertEqual(info.layoutId, "")
    }

    /// IOAudioHDA 1.0.4+ also starts an engine on HDMI controllers: an active GPU
    /// HDMI controller listed first must not hide the analog codec's controller.
    func testIOAudioHDAPrefersAnalogCodecOverActiveHDMIController() {
        let ioreg = """
            +-o IOAudioHDAController  <class IOAudioHDAController, id 0x100000359, registered>
                {
                  "IOAudioHDACodecs" = ({"Address"=0,"VendorID"="0x1002aa01","FunctionGroups"=()})
                  "IOAudioHDAState" = "engine-active"
                  "IOAudioHDAController" = "1002:ab28 GCAP=0x5001 HDA 1.0 OSS=5 ISS=0 BSS=0"
                }
            +-o IOAudioHDAController  <class IOAudioHDAController, id 0x100000305, registered>
                {
                  "IOAudioHDAState" = "engine-active-in-out"
                  "IOAudioHDAController" = "8086:a348 GCAP=0x9701 HDA 1.0 OSS=9 ISS=7 BSS=0"
                  "IOAudioHDACodecs" = ({"Address"=0,"VendorID"="0x10ec1220","FunctionGroups"=()})
                }
            """
        let info = HCAudio { command in
            command.contains("-c IOAudioHDAController") ? ioreg : ""
        }.getAudioInfo()

        XCTAssertEqual(info.driver, "IOAudioHDA")
        XCTAssertEqual(info.codecName, "Realtek ALC1220")
        XCTAssertEqual(info.vendorName, "Realtek Semiconductor Co., Ltd.")
        XCTAssertEqual(info.deviceName, "Intel Cannon Lake PCH cAVS")
    }

    /// With only an HDMI controller (no analog codec), it is still reported.
    func testIOAudioHDAReportsHDMIOnlyController() {
        let ioreg = """
            +-o IOAudioHDAController  <class IOAudioHDAController, id 0x100000359, registered>
                {
                  "IOAudioHDACodecs" = ({"Address"=0,"VendorID"="0x1002aa01","FunctionGroups"=()})
                  "IOAudioHDAState" = "engine-active"
                  "IOAudioHDAController" = "1002:ab28 GCAP=0x5001 HDA 1.0 OSS=5 ISS=0 BSS=0"
                }
            """
        let info = HCAudio { command in
            command.contains("-c IOAudioHDAController") ? ioreg : ""
        }.getAudioInfo()

        XCTAssertEqual(info.driver, "IOAudioHDA")
        XCTAssertEqual(info.vendorName, "Advanced Micro Devices, Inc.")
    }

    func testSimpleHDAIsRecognizedForAudioTabVisibility() {
        for driver in [
            "AppleALC", "SimpleHDA", "HDAUniversal", "IOAudioHDA", "VoodooHDA",
            "USB", "eqMac", "HDMI", "DisplayPort",
        ] {
            XCTAssertTrue(AppState.hackintoshAudioDrivers.contains(driver))
        }
        XCTAssertFalse(AppState.hackintoshAudioDrivers.contains(""))
    }

    func testGenericAudioOutputsDoNotMarkARealMacAsHackintosh() {
        XCTAssertTrue(AppState.hackintoshOnlyAudioDrivers.isSubset(of: AppState.hackintoshAudioDrivers))
        for driver in ["USB", "eqMac", "HDMI", "DisplayPort"] {
            XCTAssertFalse(AppState.hackintoshOnlyAudioDrivers.contains(driver))
        }
    }
}

final class SystemReportTests: XCTestCase {
    func testAudioListsOnlyDefaultDevicesOnRequest() {
        let root: [String: Any] = ["SPAudioDataType": [["_items": [
            ["_name": "LEN L28u-30"],
            ["_name": "Speakers", "coreaudio_default_audio_output_device": "spaudio_yes"],
            ["_name": "Mic", "coreaudio_default_audio_input_device": "spaudio_yes"],
        ]]]]
        func names(_ onlyDefault: Bool) -> [String] {
            SystemReportExporter.audioRows(root, onlyDefault: onlyDefault).map(\.key)
        }
        XCTAssertEqual(names(true), ["Speakers", "Mic"])
        XCTAssertEqual(names(false), ["LEN L28u-30", "Speakers", "Mic"])
    }

    func testAudioDriverRow() {
        func value(_ driver: String, _ codec: String) -> String? {
            SystemReportExporter.audioDriverRows(AudioInfo(
                codecName: codec, vendorName: "", deviceName: "", layoutId: "",
                driver: driver, codecHex: "", vendorHex: "", deviceHex: ""
            )).first?.value
        }
        XCTAssertEqual(value("SimpleHDA", "Realtek ALC1220"), "SimpleHDA · Realtek ALC1220")
        XCTAssertEqual(value("AppleALC", ""), "AppleALC")
        XCTAssertNil(value("", ""))
    }

    func testBluetoothLeavesOutDevicesNotConnected() {
        let root: [String: Any] = ["SPBluetoothDataType": [[
            "controller_properties": ["controller_state": "attrib_on"],
            "device_connected": [["Mouse": ["device_batteryLevelMain": "80 %"]]],
            "device_not_connected": [["Old phone": [String: String]()]],
        ]]]
        let rows = SystemReportExporter.bluetoothRows(root, redact: true)
        XCTAssertEqual(rows.map(\.key), ["Controller", "Mouse"])
        XCTAssertEqual(rows.last?.value, "Connected · Battery 80 %")
    }
}

final class AudioManufacturerTests: XCTestCase {
    func testBuiltInMicrophoneIsAppleInAnyLanguage() {
        for name in ["MacBook Air Microphone", "Micrófono del MacBook Air", "Микрофон MacBook Air"] {
            for reported in ["Apple Inc.", ""] {
                XCTAssertEqual(
                    AudioManufacturer.name(reported: reported, transport: .builtIn, deviceName: name),
                    "Apple Inc."
                )
            }
        }
    }

    func testBuiltInDeviceNameUsesTheMacModel() {
        func name(_ uid: String, _ mac: String) -> String? {
            BuiltInAudioName.name(uid: uid, macName: mac)
        }
        for uid in ["BuiltInSpeakerDevice", "BuiltInMicrophoneDevice"] {
            let air = name(uid, "MacBook Air (15-inch, M4, 2025)")
            XCTAssertEqual(air?.contains("MacBook Air"), true)
            XCTAssertEqual(air?.contains("15-inch"), false)
            XCTAssertEqual(name(uid, "Mac Mini (2024)")?.contains("Mac mini"), true)
            XCTAssertNil(name(uid, "Unknown"))
        }
        XCTAssertNotNil(name("BuiltInHeadphoneOutputDevice", "Unknown"))
        XCTAssertNil(name("AppleUSBAudioEngine:Creative Technology Ltd:1", "MacBook Air"))
    }

    func testAppleHDANamesAreTranslatedFromAnyLanguage() {
        let names = [
            "audio.hda.output": ["Built-in Output", "Salida integrada", "Ausgang (integriert)"],
            "audio.hda.line_output": ["Built-in Line Output", "Salida de línea integrada"],
            "audio.hda.digital_output": ["Built-in Digital Output", "Salida digital integrada"],
            "audio.hda.input": ["Built-in Input", "Entrada integrada", "Встроенный вход"],
        ]
        for (key, variants) in names {
            let expected = NSLocalizedString(key, comment: "")
            XCTAssertNotEqual(expected, key)
            for name in variants {
                XCTAssertEqual(AppleHDAAudioName.localized(name), expected)
            }
        }
        XCTAssertEqual(AppleHDAAudioName.localized("LG ULTRAWIDE"), "LG ULTRAWIDE")
    }

    func testUSBDeviceWithoutManufacturerUsesItsVendorID() {
        for reported in ["", "Unknown Manufacturer", "Fabricante desconocido"] {
            XCTAssertEqual(
                AudioManufacturer.name(
                    reported: reported, transport: .usb, deviceName: "HD Pro Webcam C920",
                    modelUID: "HD Pro Webcam C920:046D:082D"
                ),
                "Logitech"
            )
        }
        XCTAssertEqual(
            AudioManufacturer.name(
                reported: "C-Media Electronics Inc.", transport: .usb, deviceName: "USB Audio",
                modelUID: "USB Audio:0D8C:0014"
            ),
            "C-Media Electronics Inc."
        )
    }

    func testBluetoothDeviceIsNotTakenForApple() {
        func name(_ device: String, vendor: String = "") -> String {
            AudioManufacturer.name(
                reported: "Apple Inc.", transport: .bluetooth, deviceName: device,
                bluetoothVendor: vendor
            )
        }
        XCTAssertEqual(name("My headphones", vendor: "Bose"), "Bose")
        XCTAssertEqual(name("JBL Flip 6"), "JBL")
        XCTAssertEqual(name("AirPods Pro"), "Apple Inc.")
        XCTAssertEqual(name("XYZ-100"), "")
    }

    func testDisplayMakerCodeIsSpelledOut() {
        XCTAssertEqual(
            AudioManufacturer.name(reported: "GSM", transport: .hdmi, deviceName: "TV"), "LG"
        )
        XCTAssertEqual(
            AudioManufacturer.name(reported: "ZZZ", transport: .displayPort, deviceName: "Monitor"), "ZZZ"
        )
    }
}

final class BluetoothParsingTests: XCTestCase {
    func testMissingBatteryIsFilledByAddress() {
        let devices = HCBluetooth.fillingBatteries(
            of: [
                BluetoothDevice(id: "1", macAddress: "AC:BC:32:00:00:01"),
                BluetoothDevice(
                    id: "2", macAddress: "AC:BC:32:00:00:02", batteryMain: 100
                ),
                BluetoothDevice(
                    id: "3", macAddress: "AC:BC:32:00:00:03", batteryLeft: 80
                ),
                BluetoothDevice(id: "4", macAddress: "AC:BC:32:00:00:04"),
            ],
            from: ["acbc32000001": 29, "acbc32000002": 50, "acbc32000003": 50]
        )
        XCTAssertEqual(devices.map(\.batteryMain), [29, 100, nil, nil])
    }

    private let json = """
        {"SPBluetoothDataType":[{"controller_properties":{
          "controller_address":"D0:03:4B:CE:69:F8","controller_chipset":"BCM_20702B0",
          "controller_firmwareVersion":"v150 c9317","controller_state":"attrib_on",
          "controller_supportedServices":"0x392039 < HFP AVRCP A2DP >",
          "controller_transport":"USB","controller_productID":"0x828D",
          "controller_vendorID":"0x004C (Apple)"}}]}
        """

    func testControllerProperties() {
        let info = HCBluetooth.parse(
            profilerJSON: json,
            loadedKexts: ["as.vit9696.Lilu": "1.7.2"]
        )
        XCTAssertEqual(info.isOn, true)
        XCTAssertEqual(info.chipset, "BCM_20702B0")
        XCTAssertEqual(info.firmware, "v150 c9317")
        XCTAssertEqual(info.transport, "USB")
        XCTAssertEqual(info.vendor, "Apple")
        XCTAssertEqual(info.idString, "004C:828D")
        XCTAssertEqual(info.macAddress, "D0:03:4B:CE:69:F8")
        XCTAssertEqual(info.services, ["HFP", "AVRCP", "A2DP"])
        XCTAssertEqual(info.driver, "")
    }

    func testControllerVendorWithoutNameOrProduct() {
        let info = HCBluetooth.parse(
            profilerJSON: """
                {"SPBluetoothDataType":[{"controller_properties":{
                  "controller_chipset":"X","controller_vendorID":"0x8087"}}]}
                """,
            loadedKexts: [:]
        )
        XCTAssertEqual(info.vendor, "Intel")
        XCTAssertEqual(info.idString, "8087")
    }

    func testServicesHaveAnExplanation() {
        for service in ["HFP", "AVRCP", "A2DP", "HID", "LEA", "AACP", "GATT", "SerialPort", "SCO", "BLE", "ACL"] {
            XCTAssertFalse(BluetoothServices.explanation(of: service).isEmpty, service)
        }
        XCTAssertEqual(BluetoothServices.explanation(of: "XYZ"), "")
    }

    func testVendorNamesFromBothLists() {
        XCTAssertEqual(BluetoothVendors.name(for: 0x0553), "Nintendo")
        XCTAssertEqual(BluetoothVendors.name(for: 0x057E), "Nintendo")
        XCTAssertNil(BluetoothVendors.name(for: 0x022B))
    }

    func testIntelKextsAreShownAsDriver() {
        let kexts = [
            "com.zxystd.IntelBluetoothFirmware": "2.4.0",
            "com.example.IntelBTUnified": "",
        ]
        let info = HCBluetooth.parse(profilerJSON: json, loadedKexts: kexts)
        XCTAssertEqual(
            info.driver,
            "IntelBluetoothFirmware 2.4.0, IntelBTUnified"
        )
    }

    func testMissingControllerHasNoData() {
        let info = HCBluetooth.parse(
            profilerJSON: "{\"SPBluetoothDataType\":[]}",
            loadedKexts: [:]
        )
        XCTAssertFalse(info.hasData)
        XCTAssertNil(info.isOn)
    }

    func testConnectedDevices() throws {
        let json = """
            {"SPBluetoothDataType":[{
              "controller_properties":{"controller_chipset":"BCM_4388C2"},
              "device_connected":[
                {"Work Mouse":{"device_address":"02:00:00:00:00:02",
                  "device_batteryLevelMain":"100 %","device_minorType":"Mouse",
                  "device_productID":"0x082F","device_services":"0x400020 < HID BLE >",
                  "device_vendorID":"0x045E"}},
                {"AirPods Pro":{"device_address":"02:00:00:00:00:01",
                  "device_batteryLevelLeft":"85%","device_batteryLevelRight":"80%",
                  "device_minorType":"Headphones","device_vendorID":"0x004C"}}],
              "device_not_connected":[{"Phone":{"device_address":"02:00:00:00:00:03"}}]}]}
            """
        let devices = HCBluetooth.parse(profilerJSON: json, loadedKexts: [:]).devices
        XCTAssertEqual(devices.map(\.name), ["AirPods Pro", "Work Mouse"])

        let airPods = try XCTUnwrap(devices.first)
        XCTAssertEqual(airPods.kind, .headphones)
        XCTAssertEqual(airPods.vendor, "Apple")
        XCTAssertEqual(airPods.batteryLevel, 80)
        XCTAssertNil(airPods.batteryCase)
        XCTAssertEqual(airPods.idString, "")

        let mouse = try XCTUnwrap(devices.last)
        XCTAssertEqual(mouse.kind, .mouse)
        XCTAssertEqual(mouse.vendor, "Microsoft")
        XCTAssertEqual(mouse.batteryLevel, 100)
        XCTAssertEqual(mouse.services, ["HID", "BLE"])
        XCTAssertEqual(mouse.idString, "045E:082F")
    }
}

final class LocalizationTests: XCTestCase {
    func testLanguagesShareKeys() throws {
        let bundle = Bundle(for: HCCPU.self)
        let english = try localizationKeys(for: "en", in: bundle)
        XCTAssertFalse(english.isEmpty)

        for language in ["de", "es", "fr", "it", "ru"] {
            let other = try localizationKeys(for: language, in: bundle)
            XCTAssertEqual(
                english.subtracting(other),
                [],
                "Keys missing in \(language)"
            )
            XCTAssertEqual(
                other.subtracting(english),
                [],
                "Extra keys in \(language)"
            )
        }
    }

    private func localizationKeys(for language: String, in bundle: Bundle)
        throws -> Set<String>
    {
        let path = try XCTUnwrap(
            bundle.path(
                forResource: "Localizable",
                ofType: "strings",
                inDirectory: nil,
                forLocalization: language
            ),
            "Missing Localizable.strings for \(language)"
        )
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let propertyList = try PropertyListSerialization.propertyList(
            from: data,
            format: nil
        )
        let strings = try XCTUnwrap(propertyList as? [String: String])
        return Set(strings.keys)
    }
}

final class LiveHardwareTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        let loaded = NSPredicate { _, _ in AppState.shared.isDataLoaded }
        let expectation = XCTNSPredicateExpectation(
            predicate: loaded,
            object: nil
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [expectation], timeout: 60),
            .completed,
            "Hardware collection and app state initialization did not finish"
        )
    }

    func testCollectorsReturnValues() throws {
        XCTAssertFalse(HCCPU.shared.getCPU().isEmpty)
        XCTAssertFalse(HCRAM.shared.getRam().isEmpty)
        XCTAssertFalse(HCGPU.shared.getGPU().isEmpty)
        XCTAssertFalse(HCDisplay.shared.getDisp().isEmpty)
        XCTAssertFalse(HCMacModel.shared.macName.isEmpty)
        XCTAssertFalse(HCSerialNumber.shared.getSerialNumber().isEmpty)
        XCTAssertFalse(HCStartupDisk.shared.getStartupDisk().isEmpty)
        XCTAssertFalse(HCBootloader.shared.getBootloader().isEmpty)
        XCTAssertFalse(HCVersion.shared.osNumber.isEmpty)
    }

    @MainActor
    func testDisplaysAndOverviewShowTheSameResolution() throws {
        try XCTSkipUnless(
            NSScreen.screens.count == 1
                && HardwareCollector.shared.displayRes.count == 1,
            "Single display only"
        )
        let resolution = try XCTUnwrap(
            DisplaysViewModel.buildDisplayList().first?.resolution
        )
        let overview = OverviewSnapshot.screenSummary()
        print("Displays: \(resolution) | Overview: \(overview)")
        XCTAssertTrue(overview.hasSuffix("(\(resolution))"))
    }

    func testRealMacAudioDevicesHaveManufacturer() throws {
        try XCTSkipUnless(AppState.shared.isRealMac, "Real Macs only")
        XCTAssertTrue(AppState.shared.isAudioTabVisible)
        for device in HCAudioDevices.shared.refresh() where device.transport == .builtIn {
            XCTAssertFalse(device.name.isEmpty)
            XCTAssertFalse(device.manufacturer.isEmpty, device.name)
        }
    }

    func testAudioCollectorReturnsValuesWhenAudioTabIsVisible() throws {
        try XCTSkipUnless(
            AppState.shared.shouldShowAudioTab,
            "The Audio tab is unavailable on this hardware or audio configuration"
        )

        let audio = HCAudio.shared.getAudioInfo()
        XCTAssertFalse(
            [
                audio.codecName,
                audio.vendorName,
                audio.deviceName,
                audio.layoutId,
                audio.driver,
                audio.codecHex,
                audio.vendorHex,
                audio.deviceHex,
            ].allSatisfy(\.isEmpty)
        )
    }
}

final class ThunderboltSpeedTests: XCTestCase {
    func testSwitchUIDMatchesIORegistryNumber() {
        // MacBookPro10,1 (Cactus Ridge): system_profiler and IORegistry UID.
        XCTAssertEqual(ThunderboltBusInspector.parseUID("0x0001000D1A6EE020"), 281_531_254_759_456)
        XCTAssertNil(ThunderboltBusInspector.parseUID("not a uid"))
    }

    func testThunderbolt1SpeedIsNotShownAsThunderbolt2() {
        XCTAssertEqual(
            ThunderboltBusInspector.correctedSpeed("Up to 20 Gb/s", thunderboltVersion: 1),
            "Up to 10 Gb/s x2"
        )
        XCTAssertEqual(
            ThunderboltBusInspector.correctedSpeed("Up to 10 Gb/s x2", thunderboltVersion: 1),
            "Up to 10 Gb/s x2"
        )
        XCTAssertEqual(
            ThunderboltBusInspector.correctedSpeed("Up to 20 Gb/s", thunderboltVersion: 2),
            "Up to 20 Gb/s"
        )
        XCTAssertEqual(
            ThunderboltBusInspector.correctedSpeed("Up to 20 Gb/s", thunderboltVersion: nil),
            "Up to 20 Gb/s"
        )
    }

    func testChannelCountIsKeptWhenLocalized() throws {
        let speed = try XCTUnwrap(ThunderboltBusInspector.localizedSpeed("Up to 10 Gb/s x2"))
        XCTAssertTrue(speed.contains("10"))
        XCTAssertTrue(speed.hasSuffix(" x2"))
        XCTAssertFalse(try XCTUnwrap(ThunderboltBusInspector.localizedSpeed("Up to 40 Gb/s")).contains("x"))
    }
}

/// Receptacle of a device on a two-port Intel controller (GIGABYTE Titan Ridge
/// with a LaCie Rugged THB USB-C, data of a tester): route string 1 on port 1,
/// 3 on port 2; the host adapters 1–2 have Socket ID 1, 3–4 Socket ID 2.
final class ThunderboltPortTests: XCTestCase {
    private func receptacles(connected: String) -> [ThunderboltReceptacle] {
        ["1", "2"].map {
            ThunderboltReceptacle(id: $0, speed: $0 == connected ? "10 Gb/s" : "Up to 40 Gb/s", isConnected: $0 == connected)
        }
    }

    private let sockets = [1: "1", 2: "1", 3: "2", 4: "2"]

    func testDeviceOnPortFromSocketID() {
        XCTAssertEqual(ThunderboltBusInspector.portOfDevice(routeString: "1", receptacles: receptacles(connected: "1"), hostSockets: sockets), "1")
        XCTAssertEqual(ThunderboltBusInspector.portOfDevice(routeString: "3", receptacles: receptacles(connected: "2"), hostSockets: sockets), "2")
    }

    func testDeviceOnPortWithoutIORegistry() {
        XCTAssertEqual(ThunderboltBusInspector.portOfDevice(routeString: "3", receptacles: receptacles(connected: "2"), hostSockets: [:]), "2")
        // Both receptacles in use: two lane adapters per receptacle.
        let both = ["1", "2"].map { ThunderboltReceptacle(id: $0, speed: "10 Gb/s", isConnected: true) }
        XCTAssertEqual(ThunderboltBusInspector.portOfDevice(routeString: "1", receptacles: both, hostSockets: [:]), "1")
        XCTAssertEqual(ThunderboltBusInspector.portOfDevice(routeString: "4", receptacles: both, hostSockets: [:]), "2")
        // Daisy chain: the lowest byte is the host adapter.
        XCTAssertEqual(ThunderboltBusInspector.portOfDevice(routeString: "103", receptacles: both, hostSockets: sockets), "2")
    }

    func testSingleReceptacleBus() {
        let one = [ThunderboltReceptacle(id: "1", speed: "40 Gb/s", isConnected: true)]
        XCTAssertEqual(ThunderboltBusInspector.portOfDevice(routeString: "3", receptacles: one, hostSockets: [:]), "1")
    }
}

final class SensorDetailsTests: XCTestCase {
    func testCPUModel() {
        XCTAssertEqual(SensorDetails.cpuModel("Apple M4 (10 cores)"), "Apple M4")
        XCTAssertEqual(SensorDetails.cpuModel("8x Intel Core i9-9900K CPU @ 3.60GHz"), "Intel Core i9-9900K")
        XCTAssertEqual(SensorDetails.cpuModel("16x AMD Ryzen 9 5950X 16-Core Processor"), "AMD Ryzen 9 5950X")
        XCTAssertNil(SensorDetails.cpuModel("Unknown CPU"))
    }

    func testGPUModel() {
        XCTAssertEqual(SensorDetails.gpuModel("Apple M4 (10-Core, Metal 4)"), "Apple M4")
        XCTAssertEqual(SensorDetails.gpuModel("AMD Radeon RX 580 (8 GB, Metal 3)"), "AMD Radeon RX 580")
        XCTAssertEqual(
            SensorDetails.gpuModel("Radeon RX 580 8 GB (Metal 3); UHD Graphics 630 (Metal 3)"), "Radeon RX 580"
        )
        XCTAssertNil(SensorDetails.gpuModel("⎯"))
    }

    func testMemoryType() {
        XCTAssertEqual(SensorDetails.memoryType("16 GB LPDDR5"), "LPDDR5")
        XCTAssertEqual(SensorDetails.memoryType("32 GB 2667 MHz DDR4"), "DDR4")
        XCTAssertNil(SensorDetails.memoryType("8 GB"))
    }
}

final class HackintoshSensorTests: XCTestCase {
    func testFanMaximumIsEstimatedWhenBogus() {
        XCTAssertEqual(FanReading(rpm: 956, reportedMax: 3315).maxRPM, 3315)
        XCTAssertEqual(FanReading(rpm: 956, reportedMax: 0).maxRPM, 2500)
        XCTAssertEqual(FanReading(rpm: 4000, reportedMax: 3315).maxRPM, 6000)
    }

    @MainActor
    func testHistoryKeepsItsLength() {
        let sampler = TemperatureSampler()
        XCTAssertFalse(sampler.hasHistory)
        sampler.add(SensorSnapshot(temperatures: [TemperatureReading(kind: .cpu, celsius: 40)]))
        XCTAssertEqual(sampler.samples.count, TemperatureSampler.sampleCount)
        XCTAssertEqual(sampler.samples.last?.cpu, 40)
        XCTAssertNil(sampler.samples.last?.gpu)
    }

    /// Only CPU and GPU temperatures on Hackintoshes.
    func testHackintoshTemperaturesAreCPUAndGPUOnly() {
        let kinds = HCTemperatures.readHackintosh().temperatures.map(\.kind)
        XCTAssertTrue(Set(kinds).isSubset(of: [.cpu, .gpu]))
    }
}

final class StringExtensionTests: XCTestCase {
    func testRegexRemovalCoversCharactersOutsideTheBMP() {
        // "😀" is two UTF-16 units: a range built from `count` would stop one unit short.
        XCTAssertEqual("😀 Intel(R)".removedRegexMatches(pattern: #"\(R\)"#), "😀 Intel")
    }
}

/// Controllers macOS has no Thunderbolt bus for, read from their PCIe bridges.
/// Data of a tester: MSI Maple Ridge card (UPSB 8086:1136) with two ASMedia
/// ASM2464PD enclosures, system_profiler reporting "warning_no_family".
final class PCIeTunnelTests: XCTestCase {
    func testMapleRidgeWithTwoEnclosures() throws {
        let controller = PCIeTunnelController(deviceID: 0x1136, branches: [
            PCIeTunnelBranch(slot: 0, vendorID: 0x8086, deviceID: 0x15EB, classCode: 0x0880, diskNames: [], models: []),
            PCIeTunnelBranch(slot: 1, vendorID: 0x1B21, deviceID: 0x2463, classCode: 0x0604, diskNames: ["Samsung SSD 980 PRO 2TB"], models: []),
            PCIeTunnelBranch(slot: 2, vendorID: 0x8086, deviceID: 0x1138, classCode: 0x0C03, diskNames: [], models: ["Intel JHL8540 Maple Ridge USB4 Controller"]),
            PCIeTunnelBranch(slot: 3, vendorID: 0x1B21, deviceID: 0x2463, classCode: 0x0604, diskNames: ["CT1000P3SSD8"], models: []),
        ])
        let bus = PCIeTunnelInspector.bus(from: controller, number: 0)
        XCTAssertTrue(bus.isPCIeTunnelOnly)
        XCTAssertEqual(bus.name, "Intel Maple Ridge (JHL8540)")
        XCTAssertEqual(bus.kind, "Thunderbolt 4")
        XCTAssertEqual(bus.receptacles.map(\.id), ["1", "2"])
        XCTAssertEqual(bus.receptacles.map(\.isConnected), [true, true])
        XCTAssertEqual(bus.devices.map(\.name), ["Samsung SSD 980 PRO 2TB", "CT1000P3SSD8"])
        XCTAssertEqual(bus.devices.map(\.port), ["1", "2"])
        XCTAssertEqual(bus.devices.map(\.chip), ["ASMedia ASM2464PD", "ASMedia ASM2464PD"])
        XCTAssertTrue(bus.devices.allSatisfy(\.isStorage))
    }

    func testAlpineRidgeWithoutNHIOrDevices() {
        // Firmware-assisted mode may hide the NHI: empty slot 0 is not a port.
        let controller = PCIeTunnelController(deviceID: 0x15D3, branches: [
            PCIeTunnelBranch(slot: 0, vendorID: nil, deviceID: nil, classCode: nil, diskNames: [], models: []),
            PCIeTunnelBranch(slot: 1, vendorID: nil, deviceID: nil, classCode: nil, diskNames: [], models: []),
            PCIeTunnelBranch(slot: 2, vendorID: 0x8086, deviceID: 0x15D4, classCode: 0x0C03, diskNames: [], models: []),
            PCIeTunnelBranch(slot: 4, vendorID: nil, deviceID: nil, classCode: nil, diskNames: [], models: []),
        ])
        let bus = PCIeTunnelInspector.bus(from: controller, number: 0)
        XCTAssertEqual(bus.name, "Intel Alpine Ridge (JHL6540)")
        XCTAssertEqual(bus.kind, "Thunderbolt 3")
        XCTAssertEqual(bus.receptacles.map(\.id), ["1", "2"])
        XCTAssertTrue(bus.devices.isEmpty)
    }

    func testOnlyPCIeDisksNameADevice() {
        XCTAssertTrue(PCIeTunnelInspector.isPCIeDisk(interconnect: "PCI-Express"))
        XCTAssertTrue(PCIeTunnelInspector.isPCIeDisk(interconnect: "SATA"))
        XCTAssertTrue(PCIeTunnelInspector.isPCIeDisk(interconnect: nil))
        XCTAssertFalse(PCIeTunnelInspector.isPCIeDisk(interconnect: "USB"))
    }

    func testUnknownEnclosureChipIsNamedByVendor() throws {
        let controller = PCIeTunnelController(deviceID: 0x15EA, branches: [
            PCIeTunnelBranch(slot: 1, vendorID: 0x1D6A, deviceID: 0x07B1, classCode: 0x0200, diskNames: [], models: ["AQC107"]),
        ])
        let device = try XCTUnwrap(PCIeTunnelInspector.bus(from: controller, number: 0).devices.first)
        XCTAssertEqual(device.name, "AQC107")
        XCTAssertEqual(device.chip, "Aquantia 1D6A:07B1")
        XCTAssertFalse(device.isStorage)
    }
}

// MARK: - Network traffic

final class NetworkTrafficTests: XCTestCase {
    private typealias Counters = NetworkTrafficSampler.Counters

    func testDeltaAddsInterfacesAndIgnoresNewAndResetOnes() {
        let delta = NetworkTrafficSampler.delta(
            from: [
                "en0": Counters(received: 100, sent: 10),
                "en1": Counters(received: 5_000_000_000, sent: 50),
                "en2": Counters(received: 900, sent: 900),
            ],
            to: [
                "en0": Counters(received: 150, sent: 30),
                "en1": Counters(received: 5_000_000_200, sent: 50),
                "en2": Counters(received: 1, sent: 2),  // plugged again
                "en5": Counters(received: 70_000, sent: 70_000),  // just appeared
            ]
        )
        XCTAssertEqual(delta, Counters(received: 250, sent: 20))
    }

    func testReadCountersReturnsOnlyEnInterfaces() {
        let names = NetworkTrafficSampler.readCounters().keys
        XCTAssertFalse(names.isEmpty)
        XCTAssertTrue(names.allSatisfy { $0.hasPrefix("en") })
    }
}
