import CryptoKit
import Foundation

/// Downloaded payloads, cached in ~/Library/Application Support/Magic Memory Stick Creator.
public struct Assets: Sendable {
    /// JigKick 6.20 + common SD-adapter MSIDs, as linked from the original project's README.
    public static let jigKickURL = URL(string: "https://github.com/khubik2/JigKick-Media-Creator/files/6975291/jigkick620.zip")!
    public static let ddc9ReleasesURL = URL(string: "https://api.github.com/repos/balika011/DC-M33/releases")!
    /// The final ARK-4 release. Its PC/MagicMemoryCreator folder holds DDCv10 (DC-ARK).
    public static let ark4Version = "v42069r206"
    public static let ark4URL = URL(string: "https://github.com/PSP-Archive/ARK-4/releases/download/\(ark4Version)/ARK4.zip")!
    static let dcArkFolder = "PC/MagicMemoryCreator"

    public let directory: URL

    public init(directory: URL? = nil) {
        self.directory = directory ?? Self.defaultDirectory()
    }

    /// The app was called JigKick Media Creator before; its downloads move to the new folder.
    private static func defaultDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let current = support.appendingPathComponent("Magic Memory Stick Creator", isDirectory: true)
        let previous = support.appendingPathComponent("JigKick Media Creator", isDirectory: true)
        if !FileManager.default.fileExists(atPath: current.path), FileManager.default.fileExists(atPath: previous.path) {
            try? FileManager.default.moveItem(at: previous, to: current)
        }
        return current
    }

    public var jigKickZip: URL { directory.appendingPathComponent("jigkick620.zip") }
    public var ddc9Zip: URL { directory.appendingPathComponent("TM.zip") }
    private var ddc9VersionFile: URL { directory.appendingPathComponent("TM.version") }

    public var ark4Zip: URL { directory.appendingPathComponent("ARK4.zip") }
    public var firmware661: URL { directory.appendingPathComponent("661.PBP") }

    public var hasJigKick: Bool { FileManager.default.fileExists(atPath: jigKickZip.path) }
    public var hasARK4: Bool { FileManager.default.fileExists(atPath: ark4Zip.path) }
    public var hasFirmware661: Bool { FileManager.default.fileExists(atPath: firmware661.path) }
    public var hasDDC9: Bool { FileManager.default.fileExists(atPath: ddc9Zip.path) }
    public var ddc9Version: String? {
        (try? String(contentsOf: ddc9VersionFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Copies a user-chosen jigkick620.zip into the cache.
    public func importJigKick(from source: URL) throws {
        try validateJigKickZip(source)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: jigKickZip)
        try FileManager.default.copyItem(at: source, to: jigKickZip)
    }

    public func downloadJigKick(progress: DownloadProgressHandler? = nil) async throws {
        let file = try await Downloader.download(Assets.jigKickURL, name: "jigkick620.zip", progress: progress)
        try validateJigKickZip(file)
        try install(file, at: jigKickZip)
    }

    /// Downloads the newest DDCv9 TM.zip release (pre-releases included, like the original).
    @discardableResult
    public func downloadDDC9(progress: DownloadProgressHandler? = nil) async throws -> String {
        var request = URLRequest(url: Assets.ddc9ReleasesURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response, Assets.ddc9ReleasesURL)
        struct Release: Decodable {
            struct Asset: Decodable { let name: String; let browser_download_url: URL }
            let tag_name: String
            let assets: [Asset]
        }
        let releases = try JSONDecoder().decode([Release].self, from: data)
        guard let release = releases.first(where: { $0.assets.contains { $0.name == "TM.zip" } }),
              let asset = release.assets.first(where: { $0.name == "TM.zip" }) else {
            throw BuildError("No DDCv9 release with TM.zip found on GitHub.")
        }
        let file = try await Downloader.download(asset.browser_download_url, name: "DDCv9 \(release.tag_name)", progress: progress)
        try install(file, at: ddc9Zip)
        try release.tag_name.write(to: ddc9VersionFile, atomically: true, encoding: .utf8)
        return release.tag_name
    }

    public func downloadARK4(progress: DownloadProgressHandler? = nil) async throws {
        let file = try await Downloader.download(Assets.ark4URL, name: "ARK-4 \(Assets.ark4Version)", progress: progress)
        try validateARK4Zip(file)
        try install(file, at: ark4Zip)
    }

    /// Downloads Sony's 6.61 updater and checks it against the MD5 Sony publishes in its URL.
    public func downloadFirmware661(progress: DownloadProgressHandler? = nil) async throws {
        let file = try await Downloader.download(Firmware.url661, name: "the PSP 6.61 update", progress: progress)
        let digest = Insecure.MD5.hash(data: try Data(contentsOf: file, options: .mappedIfSafe))
        let md5 = digest.map { String(format: "%02x", $0) }.joined()
        guard md5 == Firmware.md5661 else {
            throw BuildError("The 6.61 update from Sony's server is damaged (MD5 \(md5)). Try again.")
        }
        try install(file, at: firmware661)
    }

    /// Copies a user-chosen 6.61 EBOOT.PBP into the cache, after checking that it extracts.
    public func importFirmware661(from source: URL) throws {
        let check = FileManager.default.temporaryDirectory.appendingPathComponent("mmsc-fw-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: check) }
        try Firmware.extract(source, to: check)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: firmware661)
        try FileManager.default.copyItem(at: source, to: firmware661)
    }

    private func check(_ response: URLResponse, _ url: URL) throws {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw BuildError("Download failed: HTTP \(http.statusCode) from \(url.host ?? url.absoluteString)")
        }
    }

    private func install(_ file: URL, at destination: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: file, to: destination)
    }

    func validateARK4Zip(_ zip: URL) throws {
        let listing = String(decoding: try Shell.run("/usr/bin/unzip", ["-Z1", zip.path]), as: UTF8.self)
        let entries = Set(listing.split(separator: "\n").map(String.init))
        let required = ["msipl.bin", "tm_msipl_legacy.bin", "TM/config.txt", "TM/DCARK/tm_mloader.bin"]
            .map { "\(Assets.dcArkFolder)/\($0)" }
        let missing = required.filter { !entries.contains($0) }
        guard missing.isEmpty else {
            throw BuildError("\(zip.lastPathComponent) has no DDCv10 Magic Memory Stick files (missing \(missing.joined(separator: ", "))).")
        }
    }

    private func validateJigKickZip(_ zip: URL) throws {
        let listing = String(decoding: try Shell.run("/usr/bin/unzip", ["-Z1", zip.path]), as: UTF8.self)
        let entries = Set(listing.split(separator: "\n").map(String.init))
        let required = ["ipl.bin", "pspbtcnf.txt", "dec/banner.bin", "dec/jigkick.prx"]
        let missing = required.filter { !entries.contains($0) }
        guard missing.isEmpty else {
            throw BuildError("\(zip.lastPathComponent) is not the JigKick 6.20 archive (missing \(missing.joined(separator: ", "))).")
        }
    }
}
