import Foundation

private extension Data {
    mutating func put16(_ value: Int, at offset: Int) {
        self[offset] = UInt8(value & 0xFF)
        self[offset + 1] = UInt8((value >> 8) & 0xFF)
    }

    mutating func put32(_ value: Int64, at offset: Int) {
        for i in 0..<4 { self[offset + i] = UInt8((value >> (8 * Int64(i))) & 0xFF) }
    }

    mutating func putASCII(_ text: String, at offset: Int, width: Int) {
        let bytes = Array(text.utf8.prefix(width)) + Array(repeating: UInt8(ascii: " "), count: Swift.max(0, width - text.utf8.count))
        replaceSubrange(offset..<offset + width, with: bytes)
    }

    mutating func signSector() {
        self[510] = 0x55
        self[511] = 0xAA
    }
}

/// Master boot record with a single active FAT32 (LBA, type 0x0C) partition, like
/// `diskpart`'s "create partition primary offset=1000" + "active" + "format fs=fat32".
enum MBR {
    static func make(partitionStart: Int64, partitionSectors: Int64, diskSignature: UInt32 = .random(in: 1...UInt32.max)) -> Data {
        var sector = Data(count: 512)
        sector.put32(Int64(diskSignature), at: 0x1B8)
        let entry = 0x1BE
        sector[entry] = 0x80                                   // active
        sector.replaceSubrange(entry + 1..<entry + 4, with: chs(partitionStart))
        sector[entry + 4] = 0x0C                               // FAT32 LBA
        sector.replaceSubrange(entry + 5..<entry + 8, with: chs(partitionStart + partitionSectors - 1))
        sector.put32(partitionStart, at: entry + 8)
        sector.put32(partitionSectors, at: entry + 12)
        sector.signSector()
        return sector
    }

    /// CHS address for 255 heads / 63 sectors, clamped to the 1023/254/63 maximum.
    static func chs(_ lba: Int64) -> [UInt8] {
        var cylinder = lba / (255 * 63)
        var head = (lba / 63) % 255
        var sector = lba % 63 + 1
        if cylinder > 1023 { cylinder = 1023; head = 254; sector = 63 }
        return [UInt8(head), UInt8((sector & 0x3F) | ((cylinder >> 2) & 0xC0)), UInt8(cylinder & 0xFF)]
    }
}

/// FAT32 volume layout following Microsoft's FAT specification (fatgen103), with the
/// cluster sizes Windows' format uses by default.
struct FAT32Layout: Equatable {
    static let reservedSectors: Int64 = 32
    static let fatCount: Int64 = 2
    static let minClusters: Int64 = 65_525

    let hiddenSectors: Int64
    let totalSectors: Int64
    let sectorsPerCluster: Int64
    let fatSectors: Int64

    var dataStart: Int64 { Self.reservedSectors + Self.fatCount * fatSectors }
    var clusterCount: Int64 { (totalSectors - dataStart) / sectorsPerCluster }

    init(hiddenSectors: Int64, totalSectors: Int64) throws {
        var perCluster = Self.defaultSectorsPerCluster(totalSectors)
        while true {
            let fat = Self.fatSectors(totalSectors: totalSectors, sectorsPerCluster: perCluster)
            let clusters = (totalSectors - Self.reservedSectors - Self.fatCount * fat) / perCluster
            if clusters >= Self.minClusters || perCluster == 1 {
                guard clusters >= Self.minClusters, clusters < 0x0FFF_FFF5 else {
                    throw BuildError("The partition is too small for FAT32.")
                }
                self.hiddenSectors = hiddenSectors
                self.totalSectors = totalSectors
                self.sectorsPerCluster = perCluster
                self.fatSectors = fat
                return
            }
            perCluster /= 2
        }
    }

    /// Windows defaults for FAT32: 512 B up to 260 MB, 4 KB to 8 GB, 8 KB to 16 GB, 16 KB to 32 GB, then 32 KB.
    static func defaultSectorsPerCluster(_ sectors: Int64) -> Int64 {
        switch sectors {
        case ...532_480: return 1
        case ...16_777_216: return 8
        case ...33_554_432: return 16
        case ...67_108_864: return 32
        default: return 64
        }
    }

    static func fatSectors(totalSectors: Int64, sectorsPerCluster: Int64) -> Int64 {
        let tmp1 = totalSectors - reservedSectors
        let tmp2 = (256 * sectorsPerCluster + fatCount) / 2
        return (tmp1 + tmp2 - 1) / tmp2
    }

    func bootSector(volumeID: UInt32, label: String) -> Data {
        var s = Data(count: 512)
        s.replaceSubrange(0..<3, with: [0xEB, 0x58, 0x90])
        s.putASCII("MSWIN4.1", at: 0x03, width: 8)
        s.put16(512, at: 0x0B)
        s[0x0D] = UInt8(sectorsPerCluster)
        s.put16(Int(Self.reservedSectors), at: 0x0E)
        s[0x10] = UInt8(Self.fatCount)
        s[0x15] = 0xF8                       // fixed media
        s.put16(63, at: 0x18)                // sectors per track
        s.put16(255, at: 0x1A)               // heads
        s.put32(hiddenSectors, at: 0x1C)
        s.put32(totalSectors, at: 0x20)
        s.put32(fatSectors, at: 0x24)
        s.put32(2, at: 0x2C)                 // root directory cluster
        s.put16(1, at: 0x30)                 // FSInfo sector
        s.put16(6, at: 0x32)                 // backup boot sector
        s[0x40] = 0x80                       // drive number
        s[0x42] = 0x29                       // extended boot signature
        s.put32(Int64(volumeID), at: 0x43)
        s.putASCII(label.uppercased(), at: 0x47, width: 11)
        s.putASCII("FAT32", at: 0x52, width: 8)
        s.signSector()
        return s
    }

    func fsInfoSector() -> Data {
        var s = Data(count: 512)
        s.put32(0x4161_5252, at: 0)
        s.put32(0x6141_7272, at: 0x1E4)
        s.put32(clusterCount - 1, at: 0x1E8)  // free clusters (root directory uses one)
        s.put32(3, at: 0x1EC)                 // next free cluster
        s.signSector()
        return s
    }

    /// First sector of each FAT: media descriptor, end-of-chain marker, root directory end of chain.
    func fatHeadSector() -> Data {
        var s = Data(count: 512)
        s.put32(0x0FFF_FFF8, at: 0)
        s.put32(0x0FFF_FFFF, at: 4)
        s.put32(0x0FFF_FFFF, at: 8)
        return s
    }

    /// Writes the empty file system at `hiddenSectors` on the whole-disk device.
    func write(to device: RawDevice, label: String = "PSP", volumeID: UInt32 = .random(in: 1...UInt32.max)) throws {
        let base = hiddenSectors
        try device.writeZeros(atSector: base, count: dataStart + sectorsPerCluster)

        var third = Data(count: 512)
        third.signSector()
        let boot = bootSector(volumeID: volumeID, label: label)
        for start in [Int64(0), 6] {
            try device.write(boot + fsInfoSector() + third, atSector: base + start)
        }
        for fat in 0..<Self.fatCount {
            try device.write(fatHeadSector(), atSector: base + Self.reservedSectors + fat * fatSectors)
        }
        var root = Data(count: 512)
        root.putASCII(label.uppercased(), at: 0, width: 11)
        root[11] = 0x08                      // volume label entry
        try device.write(root, atSector: base + dataStart)
    }
}
