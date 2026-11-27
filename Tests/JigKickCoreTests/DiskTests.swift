import Foundation
import Testing
@testable import JigKickCore

@Suite struct DiskTests {
    let card = Disk(id: "disk4", mediaName: "Generic MS Reader", totalSize: 8_000_000_000)

    @Test func memoryStickInCardReaderIsEligible() {
        #expect(card.ineligibility() == nil)
    }

    @Test func refusesAnythingThatIsNotAMemoryStick() {
        var disk = card
        disk.isInternal = true
        #expect(disk.ineligibility() == "internal disk")

        disk = card
        disk.isRemovable = false
        #expect(disk.ineligibility() == "not removable media")

        disk = card
        disk.totalSize = 1_000_000_000_000
        #expect(disk.ineligibility() == "larger than any Memory Stick")

        disk = card
        disk.partitionTypes = ["EFI", "Apple_APFS"]
        #expect(disk.ineligibility()?.hasPrefix("holds a Mac volume") == true)

        disk = card
        disk.totalSize = 0
        #expect(disk.ineligibility() == "no media inserted")

        disk = card
        disk.blockSize = 4096
        #expect(disk.ineligibility() == "unsupported sector size 4096")
    }

    @Test func diskImagesOnlyWhenAllowed() {
        var disk = card
        disk.isVirtual = true
        disk.isRemovable = false
        #expect(disk.ineligibility() == "disk image")
        #expect(disk.ineligibility(allowVirtual: true) == nil)
    }

    @Test func recognisesPSPInUSBMode() {
        #expect(Disk(id: "disk5", mediaName: "Sony PSP", totalSize: 1).looksLikePSP)
        #expect(!card.looksLikePSP)
    }

    @Test func parsesDiskutilInfo() {
        let info: [String: Any] = [
            "DeviceIdentifier": "disk6", "MediaName": "SanDisk SDDR-B531 ", "TotalSize": NSNumber(value: 7_948_206_080),
            "DeviceBlockSize": NSNumber(value: 512), "Internal": false, "RemovableMedia": true,
            "VirtualOrPhysical": "Physical", "BusProtocol": "USB",
        ]
        let layout: [String: Any] = [
            "DeviceIdentifier": "disk6",
            "Partitions": [["Content": "DOS_FAT_32", "VolumeName": "PSP"]],
        ]
        let disk = DiskInventory.disk(info: info, layout: layout)
        #expect(disk.id == "disk6")
        #expect(disk.mediaName == "SanDisk SDDR-B531")
        #expect(disk.totalSize == 7_948_206_080)
        #expect(disk.isRemovable && !disk.isInternal && !disk.isVirtual)
        #expect(disk.partitionTypes == ["DOS_FAT_32"])
        #expect(disk.volumeNames == ["PSP"])
        #expect(disk.ineligibility() == nil)
    }

    @Test func missingInternalFlagCountsAsInternal() {
        let disk = DiskInventory.disk(info: ["DeviceIdentifier": "disk7", "TotalSize": NSNumber(value: 1_000_000_000)], layout: [:])
        #expect(disk.isInternal)
    }

    @Test func mbrDescribesOneActiveFAT32PartitionAtSector2000() {
        let mbr = MBR.make(partitionStart: 2000, partitionSectors: 7_845_936, diskSignature: 0x1234_5678)
        #expect(mbr.count == 512 && mbr[510] == 0x55 && mbr[511] == 0xAA)
        #expect(Array(mbr[0x1BE..<0x1CE]) == [0x80, 31, 48, 0, 0x0C, 130, 90, 232,
                                              0xD0, 0x07, 0, 0, 0x30, 0xB8, 0x77, 0])
        #expect(MBR.chs(0) == [0, 1, 0])
        #expect(MBR.chs(100_000_000) == [254, 0xFF, 0xFF], "clamped past cylinder 1023")
    }

    @Test func fat32LayoutForA4GBMemoryStick() throws {
        let fat = try FAT32Layout(hiddenSectors: 2000, totalSectors: 7_847_936 - 2000)
        #expect(fat.sectorsPerCluster == 8)
        #expect(fat.fatSectors == 7655)
        #expect(fat.clusterCount == 978_824)
        #expect(fat.fatSectors * 512 / 4 >= fat.clusterCount + 2, "FAT covers every cluster")
        let boot = fat.bootSector(volumeID: 1, label: "PSP")
        #expect(String(decoding: boot[0x47..<0x5A], as: UTF8.self) == "PSP        FAT32   ")
    }

    @Test(arguments: [(Int64(200_000), Int64(1)), (16_000_000, 8), (31_000_000, 16), (62_000_000, 32), (250_000_000, 64)])
    func fat32ClusterSizesMatchWindows(sectors: Int64, perCluster: Int64) throws {
        #expect(try FAT32Layout(hiddenSectors: 2000, totalSectors: sectors).sectorsPerCluster == perCluster)
    }

    @Test func fat32RefusesTinyPartitions() {
        #expect(throws: BuildError.self) { try FAT32Layout(hiddenSectors: 2000, totalSectors: 40_000) }
    }
}
