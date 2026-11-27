import Foundation
import Testing
@testable import JigKickCore

/// End-to-end runs against a raw disk image, which macOS lets the current user write
/// without administrator rights. Enable with JKMC_IMAGE_TESTS=1.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["JKMC_IMAGE_TESTS"] == "1"))
struct DiskImageTests {
    final class AttachedImage {
        let file: URL
        let id: String

        init(megabytes: Int) throws {
            file = FileManager.default.temporaryDirectory.appendingPathComponent("jkmc-\(UUID()).img")
            try Shell.run("/usr/sbin/mkfile", ["-n", "\(megabytes)m", file.path])
            let out = String(decoding: try Shell.run("/usr/bin/hdiutil", [
                "attach", "-nomount", "-imagekey", "diskimage-class=CRawDiskImage", file.path,
            ]), as: UTF8.self)
            id = String(out.split(whereSeparator: \.isWhitespace).first!.dropFirst("/dev/".count))
        }

        func disk() throws -> Disk { try DiskInventory.disk(id: id) }

        func readSectors(_ start: Int, _ count: Int) throws -> Data {
            let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: "/dev/r\(id)"))
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(start * 512))
            return try handle.read(upToCount: count * 512) ?? Data()
        }

        deinit {
            _ = try? Shell.run("/usr/bin/hdiutil", ["detach", "-force", id])
            try? FileManager.default.removeItem(at: file)
        }
    }

    static func le32(_ data: Data, _ offset: Int) -> UInt32 {
        data[offset..<offset + 4].enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * $1.offset) }
    }

    func expectWindowsLayout(_ image: AttachedImage, ipl: Data) throws {
        let mbr = try image.readSectors(0, 1)
        let sectors = UInt32(try image.disk().totalSize / 512)
        #expect(mbr[510] == 0x55 && mbr[511] == 0xAA)
        #expect(mbr[0x1BE] == 0x80, "partition 1 is active")
        #expect(mbr[0x1BE + 4] == 0x0C, "FAT32 LBA")
        #expect(Self.le32(mbr, 0x1BE + 8) == 2000)
        #expect(Self.le32(mbr, 0x1BE + 12) == sectors - 2000)
        #expect(try image.readSectors(16, (ipl.count + 511) / 512).prefix(ipl.count) == ipl)

        let bootSector = try image.readSectors(2000, 1)
        #expect(String(decoding: bootSector[0x52..<0x5A], as: UTF8.self) == "FAT32   ")
        #expect(bootSector[510] == 0x55 && bootSector[511] == 0xAA)
        #expect(Self.le32(bootSector, 0x1C) == 2000, "BPB hidden sectors match the partition offset")
    }

    func makeZip(_ files: [String: Data]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("jkmc-zip-\(UUID())")
        for (path, data) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        let zip = root.appendingPathExtension("zip")
        try Shell.run("/usr/bin/ditto", ["-c", "-k", root.path, zip.path])
        try FileManager.default.removeItem(at: root)
        return zip
    }

    func tempAssets() throws -> Assets {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("jkmc-assets-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return Assets(directory: dir)
    }

    func tempFile(_ data: Data, name: String = "ipl.bin") throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("jkmc-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    /// Stand-in for /usr/libexec/authopen: opens the path and passes the descriptor back over
    /// stdout with SCM_RIGHTS, exactly as `authopen -stdoutpipe` does after authorization.
    func fakeAuthopen(failWith message: String? = nil) throws -> URL {
        let body = message.map { "sys.stderr.write(\"authopen: \($0)\\n\"); sys.exit(1)" } ?? """
        fd = os.open(sys.argv[-1], int(sys.argv[sys.argv.index("-o") + 1]))
        socket.send_fds(socket.socket(fileno=1), [b"\\0"], [fd])
        """
        let url = try tempFile(Data("#!/usr/bin/python3 -I\nimport os, socket, sys\n\(body)\n".utf8), name: "authopen")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    func expectCleanFAT32(_ image: AttachedImage) throws {
        try Shell.run("/sbin/fsck_msdos", ["-n", "/dev/r\(image.id)s1"])
        let volume = try DiskInventory.mount("\(image.id)s1")
        let probe = volume.appendingPathComponent("probe.txt")
        try Data("ok".utf8).write(to: probe)
        #expect(try Data(contentsOf: probe) == Data("ok".utf8))
        try Shell.run("/usr/sbin/diskutil", ["unmountDisk", image.id])
    }

    @Test func writerProducesTheWindowsDiskpartLayout() throws {
        let image = try AttachedImage(megabytes: 256)
        let ipl = randomData(81_920)
        var steps: [String] = []
        try CardWriter.prepare(disk: try image.disk(), ipl: try tempFile(ipl)) { steps.append($0) }
        #expect(steps.last == "Card prepared; IPL verified")
        try expectWindowsLayout(image, ipl: ipl)
        try expectCleanFAT32(image)
    }

    @Test(arguments: [2_100, 9_000])
    func writerFormatsLargerCards(megabytes: Int) throws {
        let image = try AttachedImage(megabytes: megabytes)
        let ipl = randomData(20_480)
        try CardWriter.prepare(disk: try image.disk(), ipl: try tempFile(ipl)) { _ in }
        try expectWindowsLayout(image, ipl: ipl)
        try expectCleanFAT32(image)
    }

    @Test func authopenDescriptorIsUsedForWriting() throws {
        let image = try AttachedImage(megabytes: 256)
        let ipl = randomData(20_480)
        let saved = RawDevice.authopenPath
        RawDevice.authopenPath = try fakeAuthopen().path
        defer { RawDevice.authopenPath = saved }

        var steps: [String] = []
        try CardWriter.prepare(disk: try image.disk(), ipl: try tempFile(ipl), forceAuthopen: true) { steps.append($0) }
        #expect(steps.contains { $0.contains("authopen") })
        try expectWindowsLayout(image, ipl: ipl)
    }

    @Test func authopenDenialExplainsPrivacySettings() throws {
        let image = try AttachedImage(megabytes: 256)
        let saved = RawDevice.authopenPath
        RawDevice.authopenPath = try fakeAuthopen(failWith: "open: Operation not permitted").path
        defer { RawDevice.authopenPath = saved }

        do {
            try CardWriter.prepare(disk: try image.disk(), ipl: try tempFile(randomData(512)), forceAuthopen: true) { _ in }
            Issue.record("expected an error")
        } catch let error as BuildError {
            #expect(error.description.contains("Removable Volumes"))
        }
        #expect(try image.readSectors(0, 1).allSatisfy { $0 == 0 }, "nothing was written")
    }

    @Test func writerRefusesWhenTheDiskChanged() throws {
        let image = try AttachedImage(megabytes: 256)
        var disk = try image.disk()
        disk.totalSize -= 512
        #expect(throws: BuildError.self) {
            try CardWriter.prepare(disk: disk, ipl: try tempFile(randomData(512))) { _ in }
        }
        #expect(try image.readSectors(0, 1).allSatisfy { $0 == 0 }, "nothing was written")
    }

    @Test func builderRefusesDiskImagesUnlessAllowed() async throws {
        let image = try AttachedImage(megabytes: 256)
        let assets = try tempAssets()
        try FileManager.default.moveItem(at: try makeZip(["TM/msipl.bin": randomData(512)]), to: assets.ddc9Zip)
        await #expect(throws: BuildError.self) {
            try await MediaBuilder(assets: assets, allowVirtual: false).build(.ddc9, on: try image.disk()) { _ in }
        }
        #expect(try image.readSectors(0, 1).allSatisfy { $0 == 0 }, "nothing was written")
    }

    @Test func buildsDDC9Card() async throws {
        let image = try AttachedImage(megabytes: 256)
        let assets = try tempAssets()
        let msipl = randomData(20_480)
        let zip = try makeZip(["TM/msipl.bin": msipl, "TM/DC9/config.txt": Data("x".utf8), "TM/DC9/sub/a.prx": randomData(3000)])
        try FileManager.default.moveItem(at: zip, to: assets.ddc9Zip)

        let builder = MediaBuilder(assets: assets, allowVirtual: true)
        let volume = try await builder.build(.ddc9, on: try image.disk()) { _ in }
        #expect(FileManager.default.fileExists(atPath: volume.appendingPathComponent("TM/DC9/sub/a.prx").path))
        try expectWindowsLayout(image, ipl: msipl)
    }

    @Test(.enabled(if: RealFiles.ark4 != nil && RealFiles.firmware != nil))
    func buildsDDC10CardWithRealFiles() async throws {
        let image = try AttachedImage(megabytes: 256)
        let assets = try RealFiles.assets()
        let volume = try await MediaBuilder(assets: assets, allowVirtual: true).build(.ddc10(legacyIPL: false), on: try image.disk()) { _ in }
        #expect(try treeDigest(volume.appendingPathComponent("TM")).digest == RealFiles.cardTMDigest)

        let ipl = try Shell.run("/usr/bin/unzip", ["-p", assets.ark4Zip.path, "PC/MagicMemoryCreator/msipl.bin"])
        try Shell.run("/usr/sbin/diskutil", ["unmountDisk", image.id])
        try expectWindowsLayout(image, ipl: ipl)
        try expectCleanFAT32(image)
    }

    @Test func buildsJigKickCloneForAdapterMSID() async throws {
        let image = try AttachedImage(megabytes: 256)
        let assets = try tempAssets()
        let gold = randomData(16)
        let ipl = randomData(81_920)
        let prx = randomData(65_696)
        let zip = try makeZip([
            "dec/banner.bin": randomData(128), "dec/jigkick.prx": prx, "dec/led.prx": randomData(6908),
            "ipl.bin": ipl, "pspbtcnf.txt": Data("boot".utf8), "cygwin1.dll": Data(),
            "ID/ALL/parental_lock.bin": randomData(512), "JIG/jig.bin": randomData(1000), "VSH/vsh": randomData(5000),
            "sdmsid.bin": randomData(16), "Gold.bin": gold, "Black.bin": randomData(16),
        ])
        try assets.importJigKick(from: zip)

        let builder = MediaBuilder(assets: assets, allowVirtual: true)
        let volume = try await builder.build(.jigKick(.adapter(.smartDualGold)), on: try image.disk()) { _ in }

        let root = Set(try FileManager.default.contentsOfDirectory(atPath: volume.path).filter { !$0.hasPrefix(".") })
        #expect(root == ["ID", "JIG", "PRX", "VSH", "pspbtcnf.txt"])
        let enc = try Data(contentsOf: volume.appendingPathComponent("PRX/jigkick.prx.enc"))
        #expect(try PrxCrypto.decrypt(enc, msid: gold).prefix(prx.count) == prx)
        try expectWindowsLayout(image, ipl: ipl)
    }
}
