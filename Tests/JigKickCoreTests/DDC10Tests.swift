import CryptoKit
import Foundation
import Testing
@testable import JigKickCore

/// SHA-256 over "relative path<TAB>sha256 of file" lines, sorted, for every file under `root`.
/// The same digest as the Python script used to record the expected values.
func treeDigest(_ root: URL) throws -> (files: Int, digest: String) {
    let base = root.resolvingSymlinksInPath().path
    var lines: [String] = []
    for case let url as URL in FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) ?? .init() {
        guard (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true else { continue }
        let relative = String(url.resolvingSymlinksInPath().path.dropFirst(base.count + 1))
        let hash = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
        lines.append("\(relative)\t\(hash)\n")
    }
    lines.sort { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
    let digest = SHA256.hash(data: Data(lines.joined().utf8)).map { String(format: "%02x", $0) }.joined()
    return (lines.count, digest)
}

func scratchDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("jkmc-\(UUID())")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Real ARK-4 and 6.61 files, when the environment provides them:
/// JKMC_ARK4_ZIP=…/ARK4.zip (v42069r206) and JKMC_661_PBP=…/EBOOT.PBP (Sony's 6.61 updater).
enum RealFiles {
    static let ark4 = ProcessInfo.processInfo.environment["JKMC_ARK4_ZIP"].map(URL.init(fileURLWithPath:))
    static let firmware = ProcessInfo.processInfo.environment["JKMC_661_PBP"].map(URL.init(fileURLWithPath:))

    static func assets() throws -> Assets {
        let assets = Assets(directory: try scratchDirectory())
        try FileManager.default.copyItem(at: ark4!, to: assets.ark4Zip)
        try FileManager.default.copyItem(at: firmware!, to: assets.firmware661)
        return assets
    }

    /// pspdecrypt 1.0 (c156627) `-e` on the 6.61 updater: 425 files.
    static let firmwareDigest = "50517489f6d956951600bcb443513aea1c7a51944e085bbd0792778d2d0cba45"
    /// ARK-4 v42069r206's DC-ARK Maker: its TM folder with the 6.61 F0 and F1 files merged into
    /// TM/DCARK by shutil.copytree. 499 files.
    static let cardTMDigest = "06aa109773bf20b9d3fb90c638a2069a80f5f804868e0026bdd70e52eabf6831"
}

@Suite struct DDC10Tests {
    @Test func firmwareExtractionRejectsOtherFiles() throws {
        let file = try scratchDirectory().appendingPathComponent("EBOOT.PBP")
        try Data(repeating: 0x41, count: 4096).write(to: file)
        #expect(throws: BuildError.self) { try Firmware.extract(file, to: try scratchDirectory()) }
    }

    @Test func mergeAddsAndReplacesFilesLikeCopytree() throws {
        let source = try scratchDirectory(), destination = try scratchDirectory()
        let fm = FileManager.default
        try fm.createDirectory(at: source.appendingPathComponent("kd"), withIntermediateDirectories: true)
        try fm.createDirectory(at: source.appendingPathComponent("dic"), withIntermediateDirectories: true)
        try Data("new".utf8).write(to: source.appendingPathComponent("kd/a.prx"))
        try Data("fw".utf8).write(to: source.appendingPathComponent("kd/b.prx"))
        try fm.createDirectory(at: destination.appendingPathComponent("kd"), withIntermediateDirectories: true)
        try Data("old".utf8).write(to: destination.appendingPathComponent("kd/a.prx"))
        try Data("ark".utf8).write(to: destination.appendingPathComponent("kd/ark.prx"))

        #expect(try MediaBuilder.merge(source, into: destination) == 2)
        #expect(try Data(contentsOf: destination.appendingPathComponent("kd/a.prx")) == Data("new".utf8))
        #expect(try Data(contentsOf: destination.appendingPathComponent("kd/ark.prx")) == Data("ark".utf8))
        #expect(fm.fileExists(atPath: destination.appendingPathComponent("dic").path), "empty folders are kept")
        #expect(try MediaBuilder.merge(source.appendingPathComponent("missing"), into: destination) == 0)
    }

    @Test(.enabled(if: RealFiles.firmware != nil))
    func firmwareExtractionMatchesPspdecrypt() throws {
        let output = try scratchDirectory()
        try Firmware.extract(RealFiles.firmware!, to: output)
        let tree = try treeDigest(output)
        #expect(tree.files == 425)
        #expect(tree.digest == RealFiles.firmwareDigest)
    }

    @Test(.enabled(if: RealFiles.ark4 != nil && RealFiles.firmware != nil), arguments: [false, true])
    func stagesTheSameFilesAsARK4sMaker(legacyIPL: Bool) async throws {
        let assets = try RealFiles.assets()
        let staged = try await MediaBuilder(assets: assets).stage(.ddc10(legacyIPL: legacyIPL), in: try scratchDirectory()) { _ in }
        #expect(try FileManager.default.contentsOfDirectory(atPath: staged.payload.path) == ["TM"])
        let tree = try treeDigest(staged.payload.appendingPathComponent("TM"))
        #expect(tree.files == 499)
        #expect(tree.digest == RealFiles.cardTMDigest)
        #expect(staged.ipl.lastPathComponent == (legacyIPL ? "tm_msipl_legacy.bin" : "msipl.bin"))
        #expect(try Data(contentsOf: staged.ipl).count == 16_384)
    }
}
