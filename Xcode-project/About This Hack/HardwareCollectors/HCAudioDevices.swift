//
//  HCAudioDevices.swift
//  About This Hack
//
//  Sound output and input devices, read from CoreAudio (no shell command): name,
//  transport, manufacturer, volume and mute. Hackintoshes also show the data of
//  HCAudio (codec, driver, layout ID...).
//

import AudioToolbox
import CoreAudio
import Foundation

// MARK: - Audio Device Model

/// One direction of a CoreAudio device: a headset gives an output and an input.
struct AudioDevice: Sendable, Equatable, Identifiable {
    var id: String { "\(uid)-\(isInput ? "input" : "output")" }
    var objectID: AudioObjectID
    var uid = ""
    var isInput = false
    /// The device macOS uses now for sound output or input.
    var isDefault = false
    var name = ""
    var manufacturer = ""
    var transport: AudioTransport = .other
    var systemImage = "speaker.wave.2"
    /// 0...1, nil when the device has no volume control (e.g. most HDMI displays).
    var volume: Float?
    /// nil when the device can't be muted.
    var isMuted: Bool?
}

/// How the device is connected (`kAudioDevicePropertyTransportType`).
enum AudioTransport: Sendable, Equatable {
    case builtIn, usb, bluetooth, hdmi, displayPort, airPlay, thunderbolt,
        fireWire, pci, avb, continuity, virtual, aggregate, other

    init(_ type: UInt32) {
        switch type {
        case kAudioDeviceTransportTypeBuiltIn: self = .builtIn
        case kAudioDeviceTransportTypeUSB: self = .usb
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            self = .bluetooth
        case kAudioDeviceTransportTypeHDMI: self = .hdmi
        case kAudioDeviceTransportTypeDisplayPort: self = .displayPort
        case kAudioDeviceTransportTypeAirPlay: self = .airPlay
        case kAudioDeviceTransportTypeThunderbolt: self = .thunderbolt
        case kAudioDeviceTransportTypeFireWire: self = .fireWire
        case kAudioDeviceTransportTypePCI: self = .pci
        case kAudioDeviceTransportTypeAVB: self = .avb
        case kAudioDeviceTransportTypeContinuityCaptureWired,
            kAudioDeviceTransportTypeContinuityCaptureWireless:
            self = .continuity
        case kAudioDeviceTransportTypeVirtual: self = .virtual
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate:
            self = .aggregate
        default: self = .other
        }
    }

    /// "" when unknown.
    var localizedName: String {
        switch self {
        case .builtIn: NSLocalizedString("audio.transport.built_in", comment: "Built-in audio device")
        case .usb: "USB"
        case .bluetooth: "Bluetooth"
        case .hdmi: "HDMI"
        case .displayPort: "DisplayPort"
        case .airPlay: "AirPlay"
        case .thunderbolt: "Thunderbolt"
        case .fireWire: "FireWire"
        case .pci: "PCI"
        case .avb: "AVB"
        case .continuity: NSLocalizedString("audio.transport.continuity", comment: "iPhone used as a microphone")
        case .virtual: NSLocalizedString("audio.transport.virtual", comment: "Virtual audio device")
        case .aggregate: NSLocalizedString("audio.transport.aggregate", comment: "Aggregate audio device")
        case .other: ""
        }
    }
}

// MARK: - Built-in Device Names

/// macOS names the built-in devices in the system language, whatever the language
/// of the app. Their UIDs are not translated: with them the name is composed in the
/// language of the app, with the same wording as macOS (MacAudio.driver).
enum BuiltInAudioName {
    /// nil for any other device, or when the Mac model is not known: the name given
    /// by macOS is used then.
    static func name(uid: String, macName: String) -> String? {
        switch uid {
        case "BuiltInSpeakerDevice":
            return family(of: macName).map {
                String(format: NSLocalizedString("audio.device.speakers", comment: "MacBook Air Speakers"), $0)
            }
        case "BuiltInMicrophoneDevice":
            return family(of: macName).map {
                String(format: NSLocalizedString("audio.device.microphone", comment: "MacBook Air Microphone"), $0)
            }
        case "BuiltInHeadphoneOutputDevice":
            return NSLocalizedString("audio.device.headphones", comment: "Headphone jack output")
        case "BuiltInHeadphoneInputDevice":
            return NSLocalizedString("audio.device.external_microphone", comment: "Headphone jack input")
        default:
            return nil
        }
    }

    /// "MacBook Air (15-inch, M4, 2025)" → "MacBook Air"
    private static func family(of macName: String) -> String? {
        // The longer names first: "MacBook Air" before "MacBook".
        ["MacBook Air", "MacBook Pro", "MacBook", "iMac Pro", "iMac", "Mac mini", "Mac Studio", "Mac Pro"]
            .first { macName.range(of: $0, options: [.caseInsensitive, .anchored]) != nil }
    }
}

/// AppleHDA (Hackintoshes, older Intel Macs) also names its devices in the system
/// language, and their UIDs do not tell a line output from a digital one. The name
/// itself is recognized, in any of the languages of the app, and given in the one
/// in use. The `audio.hda.*` strings are those of AppleHDA.kext, word for word.
enum AppleHDAAudioName {
    private static let keys = [
        "audio.hda.output", "audio.hda.line_output", "audio.hda.digital_output",
        "audio.hda.headphones", "audio.hda.speaker",
        "audio.hda.input", "audio.hda.line_input", "audio.hda.digital_input",
        "audio.hda.aux_input", "audio.hda.microphone", "audio.hda.external_microphone",
    ]

    /// Name in any language of the app → key of its string.
    private static let keysByName: [String: String] = {
        var result: [String: String] = [:]
        for language in Bundle.main.localizations {
            guard let path = Bundle.main.path(forResource: language, ofType: "lproj"),
                let bundle = Bundle(path: path)
            else { continue }
            for key in keys {
                result[bundle.localizedString(forKey: key, value: nil, table: nil).lowercased()] = key
            }
        }
        return result
    }()

    /// The same name when it is not one of AppleHDA.
    static func localized(_ name: String) -> String {
        keysByName[name.lowercased()].map {
            NSLocalizedString($0, comment: "Name of a built-in audio device given by AppleHDA")
        } ?? name
    }
}

// MARK: - Manufacturer

/// Name of the manufacturer of an audio device. It never depends on words of the
/// device name such as "Microphone", which macOS translates; the name is only
/// searched for brands, when nothing else tells.
enum AudioManufacturer {
    static func name(
        reported: String,
        transport: AudioTransport,
        deviceName: String,
        modelUID: String = "",
        bluetoothVendor: String = ""
    ) -> String {
        let reported = isPlaceholder(reported) ? "" : reported
        switch transport {
        case .builtIn, .continuity:
            return reported.isEmpty ? "Apple Inc." : reported
        case .bluetooth:
            // macOS's own Bluetooth driver can sign as Apple for headphones of any
            // brand, so "Apple" is not taken as an answer here.
            if !bluetoothVendor.isEmpty { return bluetoothVendor }
            if let brand = brand(in: deviceName) { return brand }
            return reported.localizedCaseInsensitiveContains("apple") ? "" : reported
        case .usb:
            if !reported.isEmpty { return reported }
            return usbVendor(modelUID: modelUID) ?? brand(in: deviceName) ?? ""
        case .hdmi, .displayPort:
            // Displays report the three-letter PNP ID of their EDID.
            if let maker = displayMakers[reported.uppercased()] { return maker }
            return reported.isEmpty ? brand(in: deviceName) ?? "" : reported
        default:
            return reported.isEmpty ? brand(in: deviceName) ?? "" : reported
        }
    }

    /// Empty or "Unknown Manufacturer", in any of the languages of the app.
    private static func isPlaceholder(_ text: String) -> Bool {
        text.isEmpty
            || ["unknown", "desconocid", "inconnu", "unbekannt", "sconosciut", "неизвест"]
                .contains { text.localizedCaseInsensitiveContains($0) }
    }

    /// The model UID of a USB device ends in its IDs: "HD Pro Webcam C920:046D:082D".
    private static func usbVendor(modelUID: String) -> String? {
        let parts = modelUID.split(separator: ":")
        guard parts.count >= 2, parts[parts.count - 2].count == 4,
            let id = Int(parts[parts.count - 2], radix: 16)
        else { return nil }
        return USBVendors.name(for: id)
    }

    private static func brand(in name: String) -> String? {
        if ["AirPods", "EarPods", "Beats", "HomePod"].contains(where: {
            name.localizedCaseInsensitiveContains($0)
        }) {
            return "Apple Inc."
        }
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return brands.first { words.contains($0.lowercased()) }
    }

    private static let brands = [
        "Anker", "ASUS", "Behringer", "Bose", "Corsair", "Creative", "Dell",
        "Edifier", "Focusrite", "Google", "HyperX", "Jabra", "JBL", "LG",
        "Logitech", "Marshall", "Microsoft", "Panasonic", "Philips", "Plantronics",
        "Razer", "Samsung", "Sennheiser", "Shure", "Sonos", "Sony", "SteelSeries",
        "Toshiba", "Xiaomi", "Yamaha",
    ]

    private static let displayMakers = [
        "ACI": "ASUS", "ACR": "Acer", "AOC": "AOC", "APP": "Apple", "AUS": "ASUS",
        "BNQ": "BenQ", "DEL": "Dell", "DON": "Denon", "ENC": "EIZO", "GBT": "Gigabyte",
        "GSM": "LG", "HPN": "HP", "HWP": "HP", "IVM": "iiyama", "LEN": "Lenovo",
        "MEI": "Panasonic", "MSI": "MSI", "NEC": "NEC", "ONK": "Onkyo",
        "PHL": "Philips", "PIO": "Pioneer", "SAM": "Samsung", "SHP": "Sharp",
        "SNY": "Sony", "TSB": "Toshiba", "VSC": "ViewSonic", "XMI": "Xiaomi",
        "YMH": "Yamaha",
    ]
}

// MARK: - Collector

final class HCAudioDevices: @unchecked Sendable {
    static let shared = HCAudioDevices()

    private let lock = NSLock()
    private var cached: [AudioDevice]?

    private init() {}

    /// Last devices read, nil before the first reading. Never blocks.
    func cachedDevices() -> [AudioDevice]? {
        lock.withLock { cached }
    }

    func prewarmInBackground() {
        DispatchQueue.global(qos: .utility).async { _ = self.refresh() }
    }

    /// Outputs, then inputs; the default device first, the others by name. Call
    /// it on a background thread.
    func refresh() -> [AudioDevice] {
        let ids = AudioObjects.devices()
        let fresh = [false, true].flatMap { isInput in
            let defaultID = AudioObjects.defaultDevice(isInput: isInput)
            return ids.compactMap {
                Self.device($0, isInput: isInput, defaultID: defaultID)
            }
            .sorted {
                if $0.isDefault != $1.isDefault { return $0.isDefault }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
        lock.withLock { cached = fresh }
        return fresh
    }

    private static func device(
        _ id: AudioObjectID, isInput: Bool, defaultID: AudioObjectID?
    ) -> AudioDevice? {
        let isHidden = AudioObjects.uint32(id, kAudioDevicePropertyIsHidden) ?? 0
        guard isHidden == 0, AudioObjects.hasStreams(id, isInput: isInput) else {
            return nil
        }
        let uid = AudioObjects.string(id, kAudioDevicePropertyDeviceUID)
        let name =
            BuiltInAudioName.name(uid: uid, macName: HCMacModel.shared.macName)
            ?? AppleHDAAudioName.localized(AudioObjects.string(id, kAudioObjectPropertyName))
        let transport = AudioTransport(
            AudioObjects.uint32(id, kAudioDevicePropertyTransportType) ?? 0
        )
        let bluetooth = transport == .bluetooth ? bluetoothDevice(uid: uid) : nil
        return AudioDevice(
            objectID: id,
            uid: uid,
            isInput: isInput,
            isDefault: id == defaultID,
            name: name,
            manufacturer: AudioManufacturer.name(
                reported: AudioObjects.string(id, kAudioObjectPropertyManufacturer),
                transport: transport,
                deviceName: name,
                modelUID: AudioObjects.string(id, kAudioDevicePropertyModelUID),
                bluetoothVendor: bluetooth?.vendor ?? ""
            ),
            transport: transport,
            systemImage: symbol(
                id, uid: uid, isInput: isInput, transport: transport,
                bluetooth: bluetooth
            ),
            volume: AudioObjects.volume(id, isInput: isInput),
            isMuted: AudioObjects.isMuted(id, isInput: isInput)
        )
    }

    /// The UID of a Bluetooth device starts with its MAC address
    /// ("AC-90-85-12-34-56:output").
    private static func bluetoothDevice(uid: String) -> BluetoothDevice? {
        func digits(_ text: String) -> String {
            text.uppercased().filter(\.isHexDigit)
        }
        let address = digits(String(uid.prefix(17)))
        guard address.count == 12 else { return nil }
        func find(_ info: BluetoothInfo?) -> BluetoothDevice? {
            info?.devices.first { digits($0.macAddress) == address }
        }
        // Not in the launch report when it was connected later.
        return find(HCBluetooth.shared.cachedBluetoothInfo())
            ?? find(HCBluetooth.shared.refresh())
    }

    private static func symbol(
        _ id: AudioObjectID, uid: String, isInput: Bool,
        transport: AudioTransport, bluetooth: BluetoothDevice?
    ) -> String {
        if isInput { return "mic" }
        switch transport {
        case .builtIn:
            // Headphone jack: a device of its own on recent Macs, a data source
            // ('hdpn') of the built-in output on older ones.
            let source = AudioObjects.uint32(
                id, kAudioDevicePropertyDataSource, scope: kAudioObjectPropertyScopeOutput
            )
            return uid.contains("Headphone") || source == 0x6864_706E
                ? "headphones" : "speaker.wave.2"
        case .bluetooth: return bluetooth?.kind.systemImage ?? "headphones"
        case .hdmi, .displayPort: return "display"
        case .airPlay: return "airplayaudio"
        case .usb, .thunderbolt, .fireWire, .pci, .avb: return "hifispeaker"
        case .continuity, .virtual, .aggregate, .other: return "waveform"
        }
    }
}

// MARK: - Volume and Mute

/// Changes made from the Audio tab, applied in order off the main thread.
enum AudioControls {
    private static let queue = DispatchQueue(
        label: "AboutThisHack.AudioControls", qos: .userInteractive
    )

    /// As System Settings, moving the slider also unmutes the device.
    static func setVolume(_ volume: Float, of device: AudioDevice) {
        queue.async {
            AudioObjects.setVolume(volume, device.objectID, isInput: device.isInput)
            if volume > 0,
                AudioObjects.isMuted(device.objectID, isInput: device.isInput) == true
            {
                AudioObjects.setMuted(false, device.objectID, isInput: device.isInput)
            }
        }
    }

    static func setMuted(_ muted: Bool, of device: AudioDevice) {
        queue.async {
            AudioObjects.setMuted(muted, device.objectID, isInput: device.isInput)
        }
    }
}

// MARK: - CoreAudio Properties

private enum AudioObjects {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    /// Volume of the whole device, also for those with only one per channel.
    static let mainVolume = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
    /// The whole device, then its channels one by one.
    private static let elements: [AudioObjectPropertyElement] = [
        kAudioObjectPropertyElementMain, 1, 2,
    ]

    static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static func scope(_ isInput: Bool) -> AudioObjectPropertyScope {
        isInput ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
    }

    private static func read<T: BitwiseCopyable>(
        _ id: AudioObjectID, _ address: AudioObjectPropertyAddress, _ initial: T
    ) -> T? {
        var address = address
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr
        else { return nil }
        return value
    }

    private static func write<T: BitwiseCopyable>(
        _ id: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: T
    ) {
        var address = address
        var value = value
        AudioObjectSetPropertyData(
            id, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value
        )
    }

    private static func isSettable(
        _ id: AudioObjectID, _ address: AudioObjectPropertyAddress
    ) -> Bool {
        var address = address
        var settable: DarwinBoolean = false
        return AudioObjectHasProperty(id, &address)
            && AudioObjectIsPropertySettable(id, &address, &settable) == noErr
            && settable.boolValue
    }

    static func uint32(
        _ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> UInt32? {
        read(id, address(selector, scope: scope), UInt32(0))
    }

    static func string(
        _ id: AudioObjectID, _ selector: AudioObjectPropertySelector
    ) -> String {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
            let text = value?.takeRetainedValue() as String?
        else { return "" }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func devices() -> [AudioObjectID] {
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr
        else { return [] }
        let stride = MemoryLayout<AudioObjectID>.size
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / stride)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr
        else { return [] }
        return Array(ids.prefix(Int(size) / stride))
    }

    static func defaultDevice(isInput: Bool) -> AudioObjectID? {
        uint32(
            system,
            isInput
                ? kAudioHardwarePropertyDefaultInputDevice
                : kAudioHardwarePropertyDefaultOutputDevice
        )
    }

    static func hasStreams(_ id: AudioObjectID, isInput: Bool) -> Bool {
        var address = address(kAudioDevicePropertyStreams, scope: scope(isInput))
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr
            && size > 0
    }

    // MARK: Volume and mute

    /// The settable addresses that hold the volume or the mute state: the one of
    /// the whole device or, without it, those of its channels.
    private static func controls(
        _ id: AudioObjectID, _ selector: AudioObjectPropertySelector, isInput: Bool
    ) -> [AudioObjectPropertyAddress] {
        let settable = elements
            .map { address(selector, scope: scope(isInput), element: $0) }
            .filter { isSettable(id, $0) }
        if let first = settable.first, first.mElement == kAudioObjectPropertyElementMain {
            return [first]
        }
        return settable
    }

    private static func volumeControls(
        _ id: AudioObjectID, isInput: Bool
    ) -> [AudioObjectPropertyAddress] {
        let main = controls(id, mainVolume, isInput: isInput)
        return main.isEmpty
            ? controls(id, kAudioDevicePropertyVolumeScalar, isInput: isInput) : main
    }

    static func volume(_ id: AudioObjectID, isInput: Bool) -> Float? {
        volumeControls(id, isInput: isInput)
            .compactMap { read(id, $0, Float32(0)) }.max()
    }

    static func setVolume(_ volume: Float, _ id: AudioObjectID, isInput: Bool) {
        for address in volumeControls(id, isInput: isInput) {
            write(id, address, Float32(min(max(volume, 0), 1)))
        }
    }

    static func isMuted(_ id: AudioObjectID, isInput: Bool) -> Bool? {
        let states = controls(id, kAudioDevicePropertyMute, isInput: isInput)
            .compactMap { read(id, $0, UInt32(0)) }
        return states.isEmpty ? nil : states.allSatisfy { $0 != 0 }
    }

    static func setMuted(_ muted: Bool, _ id: AudioObjectID, isInput: Bool) {
        for address in controls(id, kAudioDevicePropertyMute, isInput: isInput) {
            write(id, address, UInt32(muted ? 1 : 0))
        }
    }
}

// MARK: - Audio Changes

/// Signals when an audio device comes or goes, the default one changes, or a
/// volume or mute state changes (volume keys, System Settings...).
enum AudioChanges {
    /// Never deallocated: CoreAudio may still be calling back when a listener is
    /// removed.
    private final class Hub: @unchecked Sendable {
        private let queue = DispatchQueue(label: "AboutThisHack.AudioChanges")
        private var continuations: [UUID: AsyncStream<Void>.Continuation] = [:]
        private var observed: Set<AudioObjectID> = []

        private static let listener: AudioObjectPropertyListenerProc = { id, _, _, _ in
            AudioChanges.hub.changed(id)
            return noErr
        }
        private static let systemAddresses = [
            kAudioHardwarePropertyDevices,
            kAudioHardwarePropertyDefaultOutputDevice,
            kAudioHardwarePropertyDefaultInputDevice,
        ].map { AudioObjects.address($0) }
        private static let deviceAddresses = [
            AudioObjects.mainVolume, kAudioDevicePropertyVolumeScalar,
            kAudioDevicePropertyMute, kAudioDevicePropertyDataSource,
        ].map {
            AudioObjects.address(
                $0,
                scope: kAudioObjectPropertyScopeWildcard,
                element: kAudioObjectPropertyElementWildcard
            )
        }

        func add(_ id: UUID, _ continuation: AsyncStream<Void>.Continuation) {
            queue.async {
                self.continuations[id] = continuation
                self.observeDevices()
            }
        }

        func remove(_ id: UUID) {
            queue.async {
                self.continuations[id] = nil
                self.observeDevices()
            }
        }

        private func changed(_ id: AudioObjectID) {
            queue.async {
                if id == AudioObjects.system { self.observeDevices() }
                self.continuations.values.forEach { $0.yield() }
            }
        }

        /// Listens to the system object and the present devices, or to nothing
        /// when nobody is watching.
        private func observeDevices() {
            let wanted: Set<AudioObjectID> =
                continuations.isEmpty
                ? [] : Set(AudioObjects.devices() + [AudioObjects.system])
            for id in wanted.subtracting(observed) {
                for var address in Self.addresses(of: id) {
                    AudioObjectAddPropertyListener(id, &address, Self.listener, nil)
                }
            }
            for id in observed.subtracting(wanted) {
                for var address in Self.addresses(of: id) {
                    AudioObjectRemovePropertyListener(id, &address, Self.listener, nil)
                }
            }
            observed = wanted
        }

        private static func addresses(of id: AudioObjectID) -> [AudioObjectPropertyAddress] {
            id == AudioObjects.system ? systemAddresses : deviceAddresses
        }
    }

    private static let hub = Hub()

    static func stream() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let id = UUID()
            continuation.onTermination = { _ in hub.remove(id) }
            hub.add(id, continuation)
        }
    }
}
