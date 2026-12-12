//
//  HCVersion.swift
//  About This Hack
//

import Darwin
import Foundation

class HCVersion {
    nonisolated(unsafe) static let shared = HCVersion()
    private init() {}

    var osNumber: String = ""
    var osVersion: MacOSVersion = .unknown
    var osName: String = ""
    var osBuildNumber: String = ""
    var osPrefix: String = "macOS"
    var dataHasBeenSet: Bool = false

    func getVersion() {
        guard !dataHasBeenSet else { return }

        osPrefix = "macOS"
        osBuildNumber = getOSBuild()
        osNumber = getOSNumber()
        if Self.isCompatVersion(osNumber) {
            // SYSTEM_VERSION_COMPAT=1 (set globally by some OCLP users for
            // old apps) makes macOS report 10.16 for any release from Big
            // Sur on. Ask a child process without that variable, or fall
            // back on the build number, which is never spoofed.
            osNumber =
                Self.productVersionIgnoringCompat(
                    plistPath: Self.systemVersionPlistPath
                )
                ?? Self.darwinMajor(ofBuild: osBuildNumber)
                .flatMap(Self.macOSMajor(forDarwinMajor:))
                .map(String.init)
                ?? osNumber
        }
        setOSVersion(osNumber: osNumber)
        osName = macOSVersionToString()
        dataHasBeenSet = true
    }

    private func getOSNumber() -> String {
        let osVersion = ProcessInfo.processInfo.operatingSystemVersion
        var versionString = ""
        if osVersion.patchVersion == 0 {
            versionString =
                "\(osVersion.majorVersion).\(osVersion.minorVersion)"
        } else {
            versionString =
                "\(osVersion.majorVersion).\(osVersion.minorVersion).\(osVersion.patchVersion)"
        }
        return versionString
    }

    private func getOSBuild() -> String {
        getSysctlValueByKey(inputKey: "kern.osversion") ?? ""
    }

    private func setOSVersion(osNumber: String) {
        osVersion =
            Self.isCompatVersion(osNumber)
            ? Self.macOSVersion(forBuild: osBuildNumber)
            : Self.macOSVersion(forProductVersion: osNumber)
    }

    /// Major version of the running macOS (15 for "15.4.1").
    var osMajorVersion: Int {
        Int(osNumber.split(separator: ".").first ?? "") ?? 0
    }

    static let systemVersionPlistPath =
        "/System/Library/CoreServices/SystemVersion.plist"

    /// "10.16" is what macOS reports, from Big Sur on, to processes running
    /// with SYSTEM_VERSION_COMPAT=1: it then reads SystemVersionCompat.plist
    /// in place of SystemVersion.plist (also on other volumes) and returns
    /// 10.16 from ProcessInfo and kern.osproductversion.
    static func isCompatVersion(_ version: String) -> Bool {
        let parts = version.split(separator: ".")
        return parts.count >= 2 && parts[0] == "10" && parts[1] == "16"
    }

    /// ProductVersion of a SystemVersion.plist read by a child process
    /// without SYSTEM_VERSION_COMPAT, so it is not redirected to
    /// SystemVersionCompat.plist. Nil when it can't be read or is still
    /// 10.16. Runs a shell command: never call it on the main thread.
    static func productVersionIgnoringCompat(plistPath: String) -> String? {
        let quoted = "'" + plistPath.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let version = run(
            "/usr/bin/env -u SYSTEM_VERSION_COMPAT /usr/bin/plutil -extract ProductVersion raw -o - \(quoted) 2>/dev/null"
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            !version.isEmpty, !isCompatVersion(version),
            version.allSatisfy({ $0.isNumber || $0 == "." })
        else { return nil }
        return version
    }

    /// Darwin major version at the start of a build number ("24H232" → 24).
    static func darwinMajor(ofBuild build: String) -> Int? {
        Int(build.prefix(while: \.isNumber))
    }

    /// macOS major version of a Darwin release, from Big Sur (Darwin 20 →
    /// 11) on. Darwin 25 is macOS 26 (Tahoe): the numbers jumped to the year.
    static func macOSMajor(forDarwinMajor darwin: Int) -> Int? {
        switch darwin {
        case 20...24: darwin - 9
        case 25...: darwin + 1
        default: nil
        }
    }

    /// Release for a build number such as "24H232", used when the version
    /// reads 10.16 because of SYSTEM_VERSION_COMPAT.
    static func macOSVersion(forBuild build: String) -> MacOSVersion {
        guard let darwin = darwinMajor(ofBuild: build),
            let major = macOSMajor(forDarwinMajor: darwin)
        else { return .unknown }
        return macOSVersion(forProductVersion: String(major))
    }

    /// Release for a ProductVersion such as "15.4.1" (also used for the
    /// macOS installed on other volumes, see the Storage tab).
    static func macOSVersion(forProductVersion osNumber: String) -> MacOSVersion {
        switch osNumber.prefix(2) {
        case "27": .goldengate
        case "26": .tahoe
        case "15": .sequoia
        case "14": .sonoma
        case "13": .ventura
        case "12": .monterey
        case "11": .bigSur
        case "10": osNumber.prefix(5) == "10.16" ? .bigSur : .unknown
        default: .unknown
        }
    }

    private func macOSVersionToString() -> String {
        Self.name(of: osVersion)
    }

    /// Release name used in the asset names ("Sequoia", "Golden Gate"),
    /// empty for .unknown.
    static func name(of version: MacOSVersion) -> String {
        switch version {
        case .bigSur: "Big Sur"
        case .monterey: "Monterey"
        case .ventura: "Ventura"
        case .sonoma: "Sonoma"
        case .sequoia: "Sequoia"
        case .tahoe: "Tahoe"
        case .goldengate: "Golden Gate"
        case .unknown: ""
        }
    }

    func getOSBuildInfo() -> String {
        let kernelVersion = getKernelVersion()
        let sipInfo = getSIPInfo()
        let oclpInfo = getOCLPInfo()

        return [kernelVersion, sipInfo, oclpInfo]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    private func getKernelVersion() -> String {
        var size = 0
        sysctlbyname("kern.version", nil, &size, nil, 0)
        var kernel = [CChar](repeating: 0, count: size)
        sysctlbyname("kern.version", &kernel, &size, nil, 0)
        let trimmed = kernel.prefix(while: { $0 != 0 }).map(UInt8.init)
        return String(decoding: trimmed, as: UTF8.self)
    }

    private func getSIPInfo() -> String {
        let csrConfig = csrActiveConfig()
        let sipStatus = (csrConfig == 0) ? "Enabled" : "Disabled"

        // If Enabled, Apple Silicon may display only "Enabled", hex value is missing
        // If Disabled, both platforms Intel and Silicon display "sipStatus + hex value"
        var sipValue = ""

        if sipStatus == "Enabled" {
            sipValue = "System Integrity Protection: \(sipStatus) (0x00000000)"
        } else {
            sipValue =
                "System Integrity Protection: \(sipStatus) (0x\(String(format: "%08x", csrConfig)))"
        }
        return sipValue
    }

    private func csrActiveConfig() -> UInt32 {
        // libSystem.dylib is always loaded in every macOS process, so RTLD_DEFAULT
        // reliably resolves csr_get_active_config without needing an explicit dlopen.
        typealias CSRGetActiveConfig =
            @convention(c) (UnsafeMutablePointer<UInt32>) -> Int32
        guard let symbol = dlsym(RTLD_DEFAULT, "csr_get_active_config") else {
            return 0
        }

        var config: UInt32 = 0
        let status = unsafeBitCast(symbol, to: CSRGetActiveConfig.self)(&config)
        return status == 0 ? config : 0
    }

    func getOSImageName() -> String {
        switch osVersion {
        case .bigSur: "Big Sur"
        case .monterey: "Monterey"
        case .ventura: "Ventura"
        case .sonoma: "Sonoma"
        case .sequoia: "Sequoia"
        case .tahoe: "Tahoe"
        case .goldengate: "Golden Gate"
        case .unknown: "Unknown"
        }
    }

    private func getOCLPInfo() -> String {
        guard
            let xmlString = HardwareCollector.shared.getCachedFileContent(
                InitGlobVar.oclpXmlFilePath
            )
        else {
            return ""
        }

        let version =
            xmlString.captureGroup(
                for:
                    "<key>OpenCore Legacy Patcher</key>\\s*<string>([^<]+)</string>"
            ) ?? ""
        let commit =
            xmlString.captureGroup(
                for: "<key>Commit URL</key>\\s*<string>[^/]+/([^<]+)</string>"
            )?.split(separator: "/").last?.prefix(7) ?? ""
        let date =
            xmlString.captureGroup(
                for: "<key>Time Patched</key>\\s*<string>([^<]+)</string>"
            )?.replacingOccurrences(of: "@", with: "") ?? ""

        if !version.isEmpty {
            return "OCLP \(version) (\(commit)) (\(date))"
        }

        return ""
    }
}

extension String {
    func captureGroup(for pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(
                in: self,
                range: NSRange(startIndex..., in: self)
            ),
            let range = Range(match.range(at: 1), in: self)
        else {
            return nil
        }
        return String(self[range])
    }
}

enum MacOSVersion {
    case bigSur, monterey, ventura, sonoma, sequoia, tahoe, goldengate, unknown
}
