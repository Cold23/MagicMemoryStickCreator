import Foundation

/// A whole external disk as reported by `diskutil`.
public struct Disk: Identifiable, Hashable, Sendable {
    public var id: String               // "disk4"
    public var mediaName: String
    public var totalSize: Int64
    public var blockSize: Int
    public var isInternal: Bool
    public var isRemovable: Bool
    public var isVirtual: Bool
    public var busProtocol: String
    public var partitionTypes: [String]  // e.g. ["DOS_FAT_32"], ["EFI", "Apple_APFS"]
    public var volumeNames: [String]

    public init(id: String, mediaName: String, totalSize: Int64, blockSize: Int = 512,
                isInternal: Bool = false, isRemovable: Bool = true, isVirtual: Bool = false,
                busProtocol: String = "USB", partitionTypes: [String] = [], volumeNames: [String] = []) {
        self.id = id
        self.mediaName = mediaName
        self.totalSize = totalSize
        self.blockSize = blockSize
        self.isInternal = isInternal
        self.isRemovable = isRemovable
        self.isVirtual = isVirtual
        self.busProtocol = busProtocol
        self.partitionTypes = partitionTypes
        self.volumeNames = volumeNames
    }

    /// Largest disk we will erase. Memory Sticks and microSD adapters sit far below this,
    /// while it keeps most external SSDs and hard drives out of reach.
    public static let maxSize: Int64 = 512 * 1_000_000_000

    public var sizeText: String {
        ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .decimal)
    }

    public var title: String {
        let volumes = volumeNames.isEmpty ? "" : " “\(volumeNames.joined(separator: "”, “"))”"
        return "\(id) · \(mediaName) · \(sizeText)\(volumes)"
    }

    /// PSP in USB mode, or a Sony Memory Stick reader.
    public var looksLikePSP: Bool {
        let name = mediaName.uppercased()
        return name.contains("PSP") || name.contains("MEMORY STICK") || name.contains("MS USB")
    }

    /// Why this disk must not be erased, or nil when it is a valid target.
    public func ineligibility(allowVirtual: Bool = false) -> String? {
        if isInternal { return "internal disk" }
        if isVirtual && !allowVirtual { return "disk image" }
        if !isRemovable && !(isVirtual && allowVirtual) { return "not removable media" }
        if totalSize <= 0 { return "no media inserted" }
        if totalSize < 32 * 1_000_000 { return "too small for FAT32" }
        if totalSize > Disk.maxSize { return "larger than any Memory Stick" }
        if blockSize != 512 { return "unsupported sector size \(blockSize)" }
        if mediaName.uppercased().contains("PSP") && mediaName.uppercased().contains(" SS") {
            return "PSPgo internal storage"
        }
        let macTypes = partitionTypes.filter { $0.hasPrefix("Apple_") }
        if !macTypes.isEmpty { return "holds a Mac volume (\(macTypes.joined(separator: ", ")))" }
        return nil
    }
}

public enum DiskInventory {
    /// External disks, physical only unless `includeVirtual` (used for disk-image tests).
    public static func externalDisks(includeVirtual: Bool = false) throws -> [Disk] {
        var args = ["list", "-plist", "external"]
        if !includeVirtual { args.append("physical") }
        let list = try Shell.plist("/usr/sbin/diskutil", args)
        let whole = list["WholeDisks"] as? [String] ?? []
        let layouts = list["AllDisksAndPartitions"] as? [[String: Any]] ?? []
        return try whole.map { id in
            let info = try Shell.plist("/usr/sbin/diskutil", ["info", "-plist", id])
            let layout = layouts.first { $0["DeviceIdentifier"] as? String == id } ?? [:]
            return disk(info: info, layout: layout)
        }
    }

    public static func disk(id: String) throws -> Disk {
        let info = try Shell.plist("/usr/sbin/diskutil", ["info", "-plist", id])
        let list = try Shell.plist("/usr/sbin/diskutil", ["list", "-plist", id])
        let layout = (list["AllDisksAndPartitions"] as? [[String: Any]])?.first ?? [:]
        return disk(info: info, layout: layout)
    }

    static func disk(info: [String: Any], layout: [String: Any]) -> Disk {
        let partitions = layout["Partitions"] as? [[String: Any]] ?? []
        var types = partitions.compactMap { $0["Content"] as? String }
        if let content = layout["Content"] as? String, partitions.isEmpty, !content.isEmpty { types.append(content) }
        var volumes = partitions.compactMap { $0["VolumeName"] as? String }
        if let name = layout["VolumeName"] as? String { volumes.append(name) }
        let removable = (info["RemovableMedia"] as? Bool ?? false) || (info["Removable"] as? Bool ?? false)
        return Disk(
            id: info["DeviceIdentifier"] as? String ?? "?",
            mediaName: (info["MediaName"] as? String ?? info["IORegistryEntryName"] as? String ?? "Unknown")
                .trimmingCharacters(in: .whitespaces),
            totalSize: (info["TotalSize"] as? NSNumber)?.int64Value ?? 0,
            blockSize: (info["DeviceBlockSize"] as? NSNumber)?.intValue ?? 512,
            isInternal: info["Internal"] as? Bool ?? true,
            isRemovable: removable,
            isVirtual: (info["VirtualOrPhysical"] as? String) == "Virtual",
            busProtocol: info["BusProtocol"] as? String ?? "",
            partitionTypes: types,
            volumeNames: volumes.filter { !$0.isEmpty }
        )
    }

    /// Mount point of a volume such as "disk4s1", mounting it as the current user if needed.
    public static func mount(_ volume: String, attempts: Int = 20) throws -> URL {
        var lastError: Error?
        for _ in 0..<attempts {
            if let info = try? Shell.plist("/usr/sbin/diskutil", ["info", "-plist", volume]),
               let point = info["MountPoint"] as? String, !point.isEmpty {
                return URL(fileURLWithPath: point)
            }
            do { try Shell.run("/usr/sbin/diskutil", ["mount", volume]) } catch { lastError = error }
            Thread.sleep(forTimeInterval: 0.5)
        }
        throw lastError ?? ShellError(command: "diskutil mount \(volume)", status: 1, output: "volume did not mount")
    }

    public static func eject(_ disk: String) throws {
        try Shell.run("/usr/sbin/diskutil", ["eject", disk])
    }
}
