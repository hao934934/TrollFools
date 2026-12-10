//
//  InjectedPlugIn.swift
//  TrollFools
//
//  Created by 82Flex on 2024/10/30.
//

import Foundation

struct InjectedPlugIn: Equatable, Identifiable, Hashable {
    let id: String
    let url: URL
    let createdAt: Date
    let isEnabled: Bool

    init(url: URL, isEnabled: Bool) {
        self.id = url.absoluteString
        self.url = url
        self.createdAt = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
        self.isEnabled = isEnabled
    }
}

// MARK: - Version observations (read-only; never changes a plug-in)

struct PlugInVersionObservation: Codable, Identifiable {
    var id: UUID = UUID()
    let version: String
    let build: String?
    let observedAt: Date
}

enum PlugInVersionHistory {
    private static let storageKey = "PlugInVersionObservations.v1"
    private static let lock = NSLock()

    static func observe(_ url: URL, details: PlugInDetails) -> [PlugInVersionObservation] {
        guard let version = details.version, !version.isEmpty else { return [] }
        lock.lock()
        defer { lock.unlock() }
        let defaults = UserDefaults.standard
        var records: [String: [PlugInVersionObservation]] = [:]
        if let data = defaults.data(forKey: storageKey) {
            // Preserve unreadable data instead of silently erasing it.
            guard let decoded = try? JSONDecoder().decode([String: [PlugInVersionObservation]].self, from: data) else { return [] }
            records = decoded
        }
        let host = url.deletingLastPathComponent().path
        let identity = details.identifier ?? url.lastPathComponent
        let key = host + "|" + identity
        var history = records[key] ?? []
        if history.first?.version != version || history.first?.build != details.buildVersion {
            history.insert(PlugInVersionObservation(version: version, build: details.buildVersion, observedAt: Date()), at: 0)
            history = Array(history.prefix(30))
            records[key] = history
            if let encoded = try? JSONEncoder().encode(records) { defaults.set(encoded, forKey: storageKey) }
        }
        return history
    }
}

// MARK: - Metadata

struct PlugInDetails {
    let url: URL
    let kind: String
    var fileSize: Int64 = 0
    var architectures: [String] = []
    var minimumOS: String?
    var uuid: String?
    var isEncrypted = false
    var isSigned = false
    var identifier: String?
    var displayName: String?
    var version: String?
    var buildVersion: String?
    var author: String?
    var copyright: String?
    var dependencies: [String] = []

    init(url: URL) {
        self.url = url

        switch url.pathExtension.lowercased() {
        case "dylib": kind = NSLocalizedString("Dynamic Library", comment: "")
        case "framework": kind = NSLocalizedString("Framework", comment: "")
        case "bundle": kind = NSLocalizedString("Resource Bundle", comment: "")
        default: kind = "Unknown"
        }
    }

    var sizeDescription: String? {
        guard fileSize > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }
}

/// Reads the parts of a Mach-O that matter when a plug-in misbehaves: which
/// architectures it carries, how old a system it targets, what it links against,
/// and — for Theos-built tweaks — the `Info.plist` embedded in `__TEXT`.
///
/// This deliberately does not go through MachOKit. The inspector needs a header,
/// a load-command walk and one section, and doing that here keeps the read-only
/// display path independent from the parsing the injector relies on.
enum PlugInInspector {
    static func inspect(_ url: URL) -> PlugInDetails {
        var details = PlugInDetails(url: url)
        details.fileSize = sizeOfItem(url)

        let ext = url.pathExtension.lowercased()

        if ext == "framework", let bundle = Bundle(url: url) {
            details.identifier = bundle.bundleIdentifier
            details.displayName = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            details.version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            details.buildVersion = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            details.author = authorFromBundle(bundle)
            details.copyright = copyrightFromBundle(bundle)
        }

        let machOURL: URL
        if ext == "framework" || ext == "bundle" {
            guard let executable = Bundle(url: url)?.executableURL else { return details }
            machOURL = executable
        } else {
            machOURL = url
        }

        guard let handle = try? FileHandle(forReadingFrom: machOURL) else {
            return details
        }
        defer { try? handle.close() }

        let slices = machOSlices(in: handle)
        guard !slices.isEmpty else { return details }

        for slice in slices {
            parse(slice: slice, in: handle, into: &details)
        }

        return details
    }

    // MARK: - File size

    private static func sizeOfItem(_ url: URL) -> Int64 {
        if let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey]),
           values.isDirectory == true
        {
            var total: Int64 = 0
            if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
                for case let item as URL in enumerator {
                    total += fileSize(of: item)
                }
            }
            return total
        }

        return fileSize(of: url)
    }

    private static func fileSize(of url: URL) -> Int64 {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize
        else {
            return 0
        }
        return Int64(size)
    }

    // MARK: - Slices

    private struct Slice {
        let offset: UInt64
        let cpuType: UInt32
        let cpuSubType: UInt32
    }

    private static func machOSlices(in handle: FileHandle) -> [Slice] {
        guard let magic = readUInt32(handle, at: 0) else {
            return []
        }

        switch magic {
        case 0xCAFE_BABE, 0xCAFE_BABF:
            let is64 = magic == 0xCAFE_BABF
            let count = Int(readUInt32BigEndian(handle, at: 4) ?? 0)
            let entrySize: UInt64 = is64 ? 32 : 20
            var slices: [Slice] = []

            for index in 0 ..< min(count, 16) {
                let base = 8 + UInt64(index) * entrySize
                guard let cpu = readUInt32BigEndian(handle, at: base),
                      let sub = readUInt32BigEndian(handle, at: base + 4)
                else {
                    continue
                }

                let offset = is64
                    ? (readUInt64BigEndian(handle, at: base + 8) ?? 0)
                    : UInt64(readUInt32BigEndian(handle, at: base + 8) ?? 0)

                slices.append(Slice(offset: offset, cpuType: cpu, cpuSubType: sub))
            }

            return slices

        case 0xFEED_FACF, 0xFEED_FACE:
            let cpu = readUInt32(handle, at: 4) ?? 0
            let sub = readUInt32(handle, at: 8) ?? 0
            return [Slice(offset: 0, cpuType: cpu, cpuSubType: sub)]

        default:
            return []
        }
    }

    private static func parse(slice: Slice, in handle: FileHandle, into details: inout PlugInDetails) {
        let arch = architectureName(cpuType: slice.cpuType, cpuSubType: slice.cpuSubType)
        if !details.architectures.contains(arch) {
            details.architectures.append(arch)
        }

        guard let magic = readUInt32(handle, at: slice.offset),
              magic == 0xFEED_FACF || magic == 0xFEED_FACE
        else {
            return
        }

        let is64 = magic == 0xFEED_FACF
        let headerSize: UInt64 = is64 ? 32 : 28

        guard let commandCount = readUInt32(handle, at: slice.offset + 16),
              let commandBytes = readUInt32(handle, at: slice.offset + 20)
        else {
            return
        }

        var cursor = slice.offset + headerSize
        let end = cursor + UInt64(commandBytes)

        for _ in 0 ..< commandCount {
            guard cursor + 8 <= end,
                  let command = readUInt32(handle, at: cursor),
                  let commandSize = readUInt32(handle, at: cursor + 4),
                  commandSize >= 8
            else {
                break
            }

            switch command {
            case 0x1B: // LC_UUID
                if details.uuid == nil, let data = readData(handle, at: cursor + 8, count: 16) {
                    details.uuid = uuidString(from: data)
                }

            case 0x32: // LC_BUILD_VERSION
                if let raw = readUInt32(handle, at: cursor + 12) {
                    details.minimumOS = details.minimumOS ?? versionString(from: raw)
                }

            case 0x25: // LC_VERSION_MIN_IPHONEOS
                if let raw = readUInt32(handle, at: cursor + 8) {
                    details.minimumOS = details.minimumOS ?? versionString(from: raw)
                }

            case 0x1D: // LC_CODE_SIGNATURE
                details.isSigned = true

            case 0x2C: // LC_ENCRYPTION_INFO_64
                if let cryptID = readUInt32(handle, at: cursor + 16), cryptID != 0 {
                    details.isEncrypted = true
                }

            case 0x0C, 0x8000_0018, 0x8000_001F: // LC_LOAD_DYLIB / WEAK / REEXPORT
                if let name = dylibName(in: handle, commandOffset: cursor, commandSize: commandSize),
                   !isSystemLibrary(name),
                   !details.dependencies.contains(name)
                {
                    details.dependencies.append(name)
                }

            case 0x19: // LC_SEGMENT_64
                parseSegment(handle, commandOffset: cursor, sliceOffset: slice.offset, into: &details)

            default:
                break
            }

            cursor += UInt64(commandSize)
        }
    }

    private static func parseSegment(_ handle: FileHandle, commandOffset: UInt64, sliceOffset: UInt64, into details: inout PlugInDetails) {
        guard let sectionCount = readUInt32(handle, at: commandOffset + 64) else {
            return
        }

        for index in 0 ..< sectionCount {
            let sectionOffset = commandOffset + 72 + UInt64(index) * 80

            guard let nameData = readData(handle, at: sectionOffset, count: 16),
                  let sectionName = string(fromFixedWidth: nameData),
                  sectionName == "__info_plist"
            else {
                continue
            }

            guard let size = readUInt64(handle, at: sectionOffset + 40),
                  let offset = readUInt32(handle, at: sectionOffset + 48),
                  size > 0, size < 1 << 20
            else {
                return
            }

            if let data = readData(handle, at: sliceOffset + UInt64(offset), count: Int(size)),
               let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
               let plist = object as? [String: Any]
            {
                details.displayName = plist["CFBundleName"] as? String
                details.identifier = plist["CFBundleIdentifier"] as? String
                details.version = plist["CFBundleShortVersionString"] as? String
                details.buildVersion = plist["CFBundleVersion"] as? String
                details.author = authorFromPlist(plist)
                details.copyright = copyrightFromPlist(plist)
            }

            return
        }
    }

    // MARK: - Helpers

    /// Plug-ins are plain Mach-O files, so the only author information that can
    /// survive packaging is whatever the build put into the embedded Info.plist.
    /// Theos writes `Author` into `control`, not into the binary, so a tweak that
    /// only filled in its DEBIAN control file will legitimately have nothing
    /// here — in that case the details sheet says so instead of guessing.
    private static let authorKeys = [
        "Author", "AuthorName", "author", "Maintainer", "SellerName", "Vendor", "Developer",
    ]

    private static let copyrightKeys = [
        "Copyright", "NSHumanReadableCopyright", "copyright", "CFBundleGetInfoString",
    ]

    private static func authorFromBundle(_ bundle: Bundle) -> String? {
        for key in authorKeys {
            if let value = bundle.object(forInfoDictionaryKey: key) as? String,
               let cleaned = cleanedValue(value)
            {
                return cleaned
            }
        }
        return nil
    }

    private static func copyrightFromBundle(_ bundle: Bundle) -> String? {
        for key in copyrightKeys {
            if let value = bundle.object(forInfoDictionaryKey: key) as? String,
               let cleaned = cleanedValue(value)
            {
                return cleaned
            }
        }
        return nil
    }

    private static func authorFromPlist(_ plist: [String: Any]) -> String? {
        for key in authorKeys {
            if let value = plist[key] as? String, let cleaned = cleanedValue(value) {
                return cleaned
            }
        }
        return nil
    }

    private static func copyrightFromPlist(_ plist: [String: Any]) -> String? {
        for key in copyrightKeys {
            if let value = plist[key] as? String, let cleaned = cleanedValue(value) {
                return cleaned
            }
        }
        return nil
    }

    private static func cleanedValue(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func dylibName(in handle: FileHandle, commandOffset: UInt64, commandSize: UInt32) -> String? {
        guard let nameOffset = readUInt32(handle, at: commandOffset + 8),
              nameOffset < commandSize
        else {
            return nil
        }

        let length = Int(commandSize - nameOffset)
        guard length > 0,
              let data = readData(handle, at: commandOffset + UInt64(nameOffset), count: min(length, 512))
        else {
            return nil
        }

        guard let name = data.split(separator: 0).first else { return nil }
        return String(decoding: name, as: UTF8.self)
    }

    private static func isSystemLibrary(_ path: String) -> Bool {
        path.hasPrefix("/usr/lib/")
            || path.hasPrefix("/System/Library/")
            || path.hasPrefix("@rpath/libswift")
    }

    private static func architectureName(cpuType: UInt32, cpuSubType: UInt32) -> String {
        let subtype = cpuSubType & 0x00FF_FFFF

        switch cpuType {
        case 0x0100_000C, 0x0000_000C:
            return subtype == 2 ? "arm64e" : "arm64"
        case 0x0200_000C:
            return "arm64_32"
        case 0x0100_0007:
            return "x86_64"
        case 0x0000_0007:
            return "i386"
        default:
            return String(format: "cpu %u/%u", cpuType, subtype)
        }
    }

    private static func versionString(from raw: UInt32) -> String {
        let major = (raw >> 16) & 0xFFFF
        let minor = (raw >> 8) & 0xFF
        let patch = raw & 0xFF
        return patch != 0 ? "\(major).\(minor).\(patch)" : "\(major).\(minor)"
    }

    private static func uuidString(from data: Data) -> String {
        guard data.count == 16 else { return "" }
        let hex = [UInt8](data).map { String(format: "%02X", $0) }
        return [
            hex[0 ... 3].joined(),
            hex[4 ... 5].joined(),
            hex[6 ... 7].joined(),
            hex[8 ... 9].joined(),
            hex[10 ... 15].joined(),
        ].joined(separator: "-")
    }

    private static func string(fromFixedWidth data: Data) -> String? {
        let bytes = data.prefix { $0 != 0 }
        guard !bytes.isEmpty else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }

    // MARK: - Raw reads

    private static func readData(_ handle: FileHandle, at offset: UInt64, count: Int) -> Data? {
        guard count > 0 else { return nil }
        do {
            try handle.seek(toOffset: offset)
            let data = handle.readData(ofLength: count)
            return data.count == count ? data : nil
        } catch {
            return nil
        }
    }

    private static func readUInt32(_ handle: FileHandle, at offset: UInt64) -> UInt32? {
        guard let data = readData(handle, at: offset, count: 4) else { return nil }
        let bytes = [UInt8](data)
        return UInt32(bytes[0])
            | UInt32(bytes[1]) << 8
            | UInt32(bytes[2]) << 16
            | UInt32(bytes[3]) << 24
    }

    private static func readUInt64(_ handle: FileHandle, at offset: UInt64) -> UInt64? {
        guard let low = readUInt32(handle, at: offset),
              let high = readUInt32(handle, at: offset + 4)
        else {
            return nil
        }
        return UInt64(low) | UInt64(high) << 32
    }

    private static func readUInt32BigEndian(_ handle: FileHandle, at offset: UInt64) -> UInt32? {
        guard let data = readData(handle, at: offset, count: 4) else { return nil }
        let bytes = [UInt8](data)
        return UInt32(bytes[0]) << 24
            | UInt32(bytes[1]) << 16
            | UInt32(bytes[2]) << 8
            | UInt32(bytes[3])
    }

    private static func readUInt64BigEndian(_ handle: FileHandle, at offset: UInt64) -> UInt64? {
        guard let high = readUInt32BigEndian(handle, at: offset),
              let low = readUInt32BigEndian(handle, at: offset + 4)
        else {
            return nil
        }
        return UInt64(high) << 32 | UInt64(low)
    }
}
extension PlugInInspector {
    /// 只读 load command，不统计文件大小、不解析 `__info_plist`。
    /// 扫描一个 App 的全部框架时，这两步才是真正慢的地方。
    static func dependencies(of url: URL) -> [String] {
        let ext = url.pathExtension.lowercased()
        let machOURL: URL
        if ext == "framework" || ext == "bundle" {
            guard let executable = Bundle(url: url)?.executableURL else { return [] }
            machOURL = executable
        } else {
            machOURL = url
        }

        guard let handle = try? FileHandle(forReadingFrom: machOURL) else { return [] }
        defer { try? handle.close() }

        let slices = machOSlices(in: handle)
        guard !slices.isEmpty else { return [] }

        var details = PlugInDetails(url: machOURL)
        for slice in slices {
            parse(slice: slice, in: handle, into: &details)
        }
        return details.dependencies
    }
}

