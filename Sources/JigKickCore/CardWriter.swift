import Foundation

/// Erases the card and lays it out like the Windows tool's diskpart script ("clean",
/// "create partition primary offset 1000", "active", "format fs=fat32"): an MBR with one
/// active FAT32 partition at sector 2000 (1000 KiB), and the IPL written raw at byte
/// 0x2000 (sector 16) in the gap before it.
public enum CardWriter {
    public static let partitionStart: Int64 = 2000
    public static let iplSector: Int64 = 16

    /// Whether writing `disk` will ask for an administrator password.
    public static func needsAuthorization(_ disk: Disk) -> Bool {
        RawDevice.needsAuthorization("/dev/r\(disk.id)")
    }

    public static func prepare(disk: Disk, ipl iplURL: URL, forceAuthopen: Bool = false,
                               progress: (String) -> Void) throws {
        let ipl = try Data(contentsOf: iplURL)
        let iplSectors = Int64((ipl.count + 511) / 512)
        guard !ipl.isEmpty, iplSector + iplSectors <= partitionStart else {
            throw BuildError("The IPL (\(ipl.count) bytes) does not fit before sector \(partitionStart).")
        }

        progress("Unmounting \(disk.id)")
        try Shell.run("/usr/sbin/diskutil", ["unmountDisk", "force", disk.id])

        if forceAuthopen || needsAuthorization(disk) {
            progress("Asking for administrator access to \(disk.id) (the password dialog is from macOS’s “authopen”)")
        }
        let device = try RawDevice(path: "/dev/r\(disk.id)", forceAuthopen: forceAuthopen)
        defer { device.close() }

        // The descriptor itself must be the disk the user picked.
        guard device.blockSize == RawDevice.sectorSize else {
            throw BuildError("\(disk.id) uses \(device.blockSize)-byte sectors; only 512 is supported.")
        }
        guard device.blockCount * Int64(device.blockSize) == disk.totalSize else {
            throw BuildError("\(disk.id) changed since it was selected; not erasing it.")
        }
        let sectors = device.blockCount
        let fat = try FAT32Layout(hiddenSectors: partitionStart, totalSectors: sectors - partitionStart)

        progress("Erasing old partition tables")
        try device.writeZeros(atSector: 0, count: 2048)
        try device.writeZeros(atSector: sectors - 2048, count: 2048)

        progress("Writing IPL (\(ipl.count) bytes) at sector \(iplSector)")
        var paddedIPL = ipl
        paddedIPL.append(Data(count: Int(iplSectors) * 512 - ipl.count))
        try device.write(paddedIPL, atSector: iplSector)

        let clusterBytes = fat.sectorsPerCluster * 512
        progress("Formatting FAT32 (\(clusterBytes < 1024 ? "512-byte" : "\(clusterBytes / 1024) KB") clusters)")
        try fat.write(to: device)

        progress("Writing MBR: one active FAT32 partition at sector \(partitionStart)")
        let mbr = MBR.make(partitionStart: partitionStart, partitionSectors: sectors - partitionStart)
        try device.write(mbr, atSector: 0)
        try device.synchronize()

        guard try device.read(atSector: 0, count: 1) == mbr,
              try device.read(atSector: iplSector, count: Int(iplSectors)) == paddedIPL,
              try device.read(atSector: partitionStart, count: 1)[0x52..<0x5A] == Data("FAT32   ".utf8) else {
            throw BuildError("Read-back of the card did not match what was written.")
        }
        device.close()
        progress("Card prepared; IPL verified")
    }
}
