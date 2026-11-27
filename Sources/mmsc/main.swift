import Foundation
import JigKickCore

let usage = """
usage:
  mmsc list [--include-images]
  mmsc create --disk diskN (--ddc10 [--legacy-ipl] | --ddc9 | --adapter generic|gold|black | --msid FILE)
              [--firmware 661.PBP] [--jigkick-zip FILE] [--cache DIR] [--yes] [--allow-disk-image]
  mmsc download jigkick|ddc9|ddc10 [--cache DIR]
  mmsc encrypt --msid FILE --banner FILE IN_DIR OUT_DIR   (decrypt_sp -e)
  mmsc decrypt --msid FILE IN_DIR OUT_DIR                 (decrypt_sp -d)
  mmsc extract-firmware EBOOT.PBP OUT_DIR                 (pspdecrypt -e)
"""

struct Arguments {
    var positional: [String] = []
    var options: [String: String] = [:]
    var flags: Set<String> = []

    init(_ raw: [String]) throws {
        let valued: Set<String> = ["--disk", "--adapter", "--msid", "--jigkick-zip", "--cache", "--banner", "--firmware"]
        var iterator = raw.makeIterator()
        while let arg = iterator.next() {
            if valued.contains(arg) {
                guard let value = iterator.next() else { throw BuildError("\(arg) needs a value") }
                options[arg] = value
            } else if arg.hasPrefix("--") {
                flags.insert(arg)
            } else {
                positional.append(arg)
            }
        }
    }

    func path(_ key: String) -> URL? { options[key].map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) } }
}

func readFile(_ url: URL?, _ what: String) throws -> Data {
    guard let url else { throw BuildError("missing \(what)") }
    return try Data(contentsOf: url)
}

/// One updating progress line on stderr, when it is a terminal.
@Sendable func showDownload(_ progress: DownloadProgress) {
    let percent = progress.fraction.map { String(format: " %3.0f%%", $0 * 100) } ?? ""
    var line = "\r\u{1B}[K  \(progress.name): \(progress.sizeText)\(percent)"
    if let total = progress.total, progress.received >= total { line += "\n" }
    FileHandle.standardError.write(Data(line.utf8))
}

let downloadProgress: DownloadProgressHandler? = isatty(STDERR_FILENO) == 0 ? nil : showDownload

func run() async throws {
    var raw = Array(CommandLine.arguments.dropFirst())
    guard !raw.isEmpty else { print(usage); exit(2) }
    let command = raw.removeFirst()
    let args = try Arguments(raw)
    let assets = Assets(directory: args.path("--cache"))

    switch command {
    case "list":
        let includeImages = args.flags.contains("--include-images")
        let disks = try DiskInventory.externalDisks(includeVirtual: includeImages)
        if disks.isEmpty { print("No external disks found.") }
        for disk in disks {
            let status = disk.ineligibility(allowVirtual: includeImages).map { "not usable: \($0)" } ?? "OK"
            print("\(disk.title)  [\(status)]\(disk.looksLikePSP ? "  ← PSP" : "")")
        }

    case "extract-firmware":
        guard args.positional.count == 2 else { throw BuildError("extract-firmware needs EBOOT.PBP and OUT_DIR") }
        let output = URL(fileURLWithPath: args.positional[1])
        try Firmware.extract(URL(fileURLWithPath: args.positional[0]), to: output)
        print("Extracted to \(output.path)")

    case "download":
        switch args.positional.first {
        case "jigkick":
            try await assets.downloadJigKick(progress: downloadProgress)
            print("Saved \(assets.jigKickZip.path)")
        case "ddc9":
            let tag = try await assets.downloadDDC9(progress: downloadProgress)
            print("Saved DDCv9 \(tag) to \(assets.ddc9Zip.path)")
        case "ddc10":
            try await assets.downloadARK4(progress: downloadProgress)
            print("Saved ARK-4 \(Assets.ark4Version) to \(assets.ark4Zip.path)")
            try await assets.downloadFirmware661(progress: downloadProgress)
            print("Saved the 6.61 update to \(assets.firmware661.path)")
        default: throw BuildError("download what? jigkick, ddc9 or ddc10")
        }

    case "create":
        guard let id = args.options["--disk"] else { throw BuildError("--disk is required (see `mmsc list`)") }
        let mode: InstallMode
        if args.flags.contains("--ddc10") {
            mode = .ddc10(legacyIPL: args.flags.contains("--legacy-ipl"))
        } else if args.flags.contains("--ddc9") {
            mode = .ddc9
        } else if let name = args.options["--adapter"] {
            guard let adapter = Adapter(argument: name) else { throw BuildError("unknown adapter \(name)") }
            mode = .jigKick(.adapter(adapter))
        } else if let msid = args.path("--msid") {
            mode = .jigKick(.file(msid))
        } else {
            throw BuildError("pick one of --ddc10, --ddc9, --adapter, --msid")
        }
        if let firmware = args.path("--firmware") { try assets.importFirmware661(from: firmware) }
        if let zip = args.path("--jigkick-zip") { try assets.importJigKick(from: zip) }
        if case .jigKick = mode, !assets.hasJigKick {
            print("Downloading jigkick620.zip…")
            try await assets.downloadJigKick(progress: downloadProgress)
        }

        let allowImages = args.flags.contains("--allow-disk-image")
        let disk = try DiskInventory.disk(id: id)
        if let reason = disk.ineligibility(allowVirtual: allowImages) {
            throw BuildError("refusing to use \(id): \(reason)")
        }
        print("Target: \(disk.title)\nInstall: \(mode.title)")
        if !args.flags.contains("--yes") {
            print("ALL DATA on \(disk.id) will be erased. Type \(disk.id) to continue: ", terminator: "")
            guard readLine()?.trimmingCharacters(in: .whitespaces) == disk.id else { throw BuildError("aborted") }
        }
        let builder = MediaBuilder(assets: assets, allowVirtual: allowImages)
        try await builder.build(mode, on: disk, downloads: downloadProgress) { print("• \($0)") }

    case "encrypt", "decrypt":
        guard args.positional.count == 2 else { throw BuildError("need IN_DIR and OUT_DIR") }
        let msid = try readFile(args.path("--msid"), "--msid")
        let input = URL(fileURLWithPath: args.positional[0]), output = URL(fileURLWithPath: args.positional[1])
        if command == "encrypt" {
            let banner = try readFile(args.path("--banner"), "--banner")
            let count = try PrxCrypto.encryptDirectory(input, to: output, msid: msid, banner: banner) { print("Encrypting \($0)") }
            print("Encrypted \(count) files.")
        } else {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            var failed = 0
            for name in try FileManager.default.contentsOfDirectory(atPath: input.path).sorted() where name.hasSuffix(".enc") {
                do {
                    let plain = try PrxCrypto.decrypt(try Data(contentsOf: input.appendingPathComponent(name)), msid: msid)
                    try plain.write(to: output.appendingPathComponent(String(name.dropLast(4))))
                    print("Decrypted \(name)")
                } catch {
                    failed += 1
                    print("Error decrypting \(name): \(error)")
                }
            }
            if failed > 0 { exit(1) }
        }

    default:
        print(usage)
        exit(2)
    }
}

do {
    try await run()
} catch {
    FileHandle.standardError.write(Data("mmsc: \(error)\n".utf8))
    exit(1)
}
