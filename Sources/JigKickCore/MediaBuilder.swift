import Foundation

/// Builds a Magic Memory Stick: stage files, prepare the card, copy, verify.
public struct MediaBuilder: Sendable {
    public var assets: Assets
    public var allowVirtual: Bool
    /// Tests: open the device through authopen even when it is directly writable.
    var forceAuthopen = false

    public init(assets: Assets = Assets(), allowVirtual: Bool = false) {
        self.assets = assets
        self.allowVirtual = allowVirtual
    }

    public struct Staged {
        /// Folder whose contents go to the root of the card.
        public let payload: URL
        /// Raw boot code for sector 16.
        public let ipl: URL
    }

    /// Erases `disk` and installs `mode`. Returns the card's mount point. Blocking; call off the main thread.
    @discardableResult
    public func build(_ mode: InstallMode, on disk: Disk, downloads: DownloadProgressHandler? = nil,
                      progress: @escaping (String) -> Void) async throws -> URL {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("mmsc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        // Everything that can fail without touching the card happens first.
        let staged = try await stage(mode, in: work, downloads: downloads, progress: progress)
        let payloadSize = try Self.size(of: staged.payload)
        guard payloadSize < disk.totalSize - CardWriter.partitionStart * 512 - 16_000_000 else {
            throw BuildError("\(disk.sizeText) is too small for \(ByteCountFormatter.string(fromByteCount: payloadSize, countStyle: .decimal)) of files.")
        }
        let target = try confirmSameDisk(disk)

        try CardWriter.prepare(disk: target, ipl: staged.ipl, forceAuthopen: forceAuthopen, progress: progress)

        progress("Mounting \(target.id)s1")
        let volume = try DiskInventory.mount("\(target.id)s1")

        let items = try FileManager.default.contentsOfDirectory(atPath: staged.payload.path).sorted()
        for item in items {
            progress("Copying \(item) to Memory Stick" + (item == "VSH" || item == "TM" ? ", this may take a while…" : ""))
            try Shell.run("/bin/cp", ["-RX", staged.payload.appendingPathComponent(item).path, volume.path + "/"])
        }
        _ = try? Shell.run("/usr/sbin/dot_clean", ["-m", volume.path])
        Shell.syncDisks()

        progress("Verifying copied files")
        try Self.verify(staged.payload, against: volume)
        progress("Done! \(mode.title) installed on \(target.id).")
        return volume
    }

    /// Prepares the card's files in `work` without touching any disk.
    public func stage(_ mode: InstallMode, in work: URL, downloads: DownloadProgressHandler? = nil,
                      progress: (String) -> Void) async throws -> Staged {
        let fm = FileManager.default
        let payload = work.appendingPathComponent("payload", isDirectory: true)
        try fm.createDirectory(at: payload, withIntermediateDirectories: true)

        switch mode {
        case .ddc10(let legacyIPL):
            if !assets.hasARK4 {
                progress("Downloading ARK-4 \(Assets.ark4Version) (40 MB) from GitHub")
                try await assets.downloadARK4(progress: downloads)
            }
            if !assets.hasFirmware661 {
                progress("Downloading the PSP 6.61 update (33 MB) from Sony")
                try await assets.downloadFirmware661(progress: downloads)
            }
            progress("Unpacking DDCv10 from ARK-4 \(Assets.ark4Version)")
            let ark = work.appendingPathComponent("ark4", isDirectory: true)
            try assets.validateARK4Zip(assets.ark4Zip)
            try Shell.run("/usr/bin/unzip", ["-q", assets.ark4Zip.path, "\(Assets.dcArkFolder)/*", "-d", ark.path])
            let maker = ark.appendingPathComponent(Assets.dcArkFolder, isDirectory: true)
            try fm.moveItem(at: maker.appendingPathComponent("TM"), to: payload.appendingPathComponent("TM"))

            // Like ARK-4's DC-ARK Maker: the 6.61 flash0 and flash1 files go into TM/DCARK.
            progress("Extracting the 6.61 flash files")
            let firmware = work.appendingPathComponent("661", isDirectory: true)
            try Firmware.extract(assets.firmware661, to: firmware)
            let dcark = payload.appendingPathComponent("TM/DCARK", isDirectory: true)
            let added = try Self.merge(firmware.appendingPathComponent("F0"), into: dcark)
                + Self.merge(firmware.appendingPathComponent("F1"), into: dcark)
            progress("Added \(added) firmware files to TM/DCARK")

            let ipl = maker.appendingPathComponent(legacyIPL ? "tm_msipl_legacy.bin" : "msipl.bin")
            return Staged(payload: payload, ipl: ipl)

        case .ddc9:
            if !assets.hasDDC9 {
                progress("Downloading DDCv9 latest release from balika011's GitHub")
                let tag = try await assets.downloadDDC9(progress: downloads)
                progress("Downloaded DDCv9 \(tag)")
            }
            progress("Extracting DDCv9")
            try Shell.run("/usr/bin/ditto", ["-x", "-k", assets.ddc9Zip.path, payload.path])
            let ipl = payload.appendingPathComponent("TM/msipl.bin")
            guard fm.fileExists(atPath: ipl.path) else { throw BuildError("TM.zip has no TM/msipl.bin.") }
            return Staged(payload: payload, ipl: ipl)

        case .jigKick(let source):
            guard assets.hasJigKick else {
                throw BuildError("jigkick620.zip is missing. Download it or choose the file first.")
            }
            progress("Unpacking JigKick 6.20")
            let extract = work.appendingPathComponent("extract", isDirectory: true)
            try Shell.run("/usr/bin/ditto", ["-x", "-k", assets.jigKickZip.path, extract.path])
            let dec = extract.appendingPathComponent("dec", isDirectory: true)
            let ipl = extract.appendingPathComponent("ipl.bin")
            let bootConfig = extract.appendingPathComponent("pspbtcnf.txt")
            let banner = try Data(contentsOf: dec.appendingPathComponent("banner.bin"))
            guard banner.count == PrxCrypto.bannerSize, fm.fileExists(atPath: ipl.path),
                  fm.fileExists(atPath: bootConfig.path) else {
                throw BuildError("jigkick620.zip is incomplete.")
            }

            let msidURL: URL
            switch source {
            case .file(let url): msidURL = url
            case .adapter(let adapter): msidURL = extract.appendingPathComponent(adapter.msidFile)
            }
            let msid = try Data(contentsOf: msidURL)
            guard msid.count == PrxCrypto.msidSize else {
                throw BuildError("\(msidURL.lastPathComponent) is \(msid.count) bytes; an MSID dump is exactly 16 bytes.")
            }

            progress("Re-encrypting JigKick PRX files for MSID \(msid.map { String(format: "%02X", $0) }.joined())")
            let count = try PrxCrypto.encryptDirectory(dec, to: payload.appendingPathComponent("PRX"),
                                                       msid: msid, banner: banner)
            guard count > 0 else { throw BuildError("No PRX files found in jigkick620.zip.") }
            progress("Encrypted and verified \(count) PRX files")

            // Same selection as the Windows tool: every folder except dec/, plus pspbtcnf.txt.
            for name in try fm.contentsOfDirectory(atPath: extract.path).sorted() {
                var isDir: ObjCBool = false
                let url = extract.appendingPathComponent(name)
                guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue,
                      name != "dec", name != "__MACOSX", !name.hasPrefix(".") else { continue }
                try fm.moveItem(at: url, to: payload.appendingPathComponent(name))
            }
            try fm.copyItem(at: bootConfig, to: payload.appendingPathComponent("pspbtcnf.txt"))
            return Staged(payload: payload, ipl: ipl)
        }
    }

    /// Copies the tree at `source` into `destination`, replacing files that exist in both, like
    /// Python's shutil.copytree(dirs_exist_ok=True). Returns the number of files copied.
    static func merge(_ source: URL, into destination: URL) throws -> Int {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else { return 0 }
        let base = source.resolvingSymlinksInPath().path
        var copied = 0
        for case let url as URL in fm.enumerator(at: source, includingPropertiesForKeys: [.isDirectoryKey]) ?? .init() {
            let relative = String(url.resolvingSymlinksInPath().path.dropFirst(base.count + 1))
            let target = destination.appendingPathComponent(relative)
            if (try url.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
            } else {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.removeItem(at: target)
                try fm.copyItem(at: url, to: target)
                copied += 1
            }
        }
        return copied
    }

    /// Re-reads the disk and refuses if it is no longer the one the user picked.
    private func confirmSameDisk(_ chosen: Disk) throws -> Disk {
        let current = try DiskInventory.disk(id: chosen.id)
        guard current.totalSize == chosen.totalSize, current.mediaName == chosen.mediaName else {
            throw BuildError("\(chosen.id) changed since it was selected. Refresh the device list and try again.")
        }
        if let reason = current.ineligibility(allowVirtual: allowVirtual) {
            throw BuildError("Refusing to erase \(chosen.id): \(reason).")
        }
        return current
    }

    static func size(of directory: URL) throws -> Int64 {
        var total: Int64 = 0
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        for case let url as URL in FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys) ?? .init() {
            let values = try url.resourceValues(forKeys: Set(keys))
            if values.isRegularFile == true { total += Int64(values.fileSize ?? 0) }
        }
        return total
    }

    /// Every staged file must exist on the card with the same size.
    static func verify(_ payload: URL, against volume: URL) throws {
        let base = payload.resolvingSymlinksInPath().path
        var checked = 0
        for case let url as URL in FileManager.default.enumerator(at: payload, includingPropertiesForKeys: [.isRegularFileKey]) ?? .init() {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let relative = String(url.resolvingSymlinksInPath().path.dropFirst(base.count + 1))
            let expected = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64
            let copied = try? FileManager.default.attributesOfItem(atPath: volume.appendingPathComponent(relative).path)[.size] as? Int64
            guard copied != nil, copied == expected else { throw BuildError("Verification failed: \(relative) did not copy correctly.") }
            checked += 1
        }
        guard checked > 0 else { throw BuildError("Verification failed: nothing was copied.") }
    }
}

extension Shell {
    static func syncDisks() { _ = try? run("/bin/sync", []) }
}
