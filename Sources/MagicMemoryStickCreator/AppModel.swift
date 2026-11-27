import AppKit
import JigKickCore
import Observation
import UniformTypeIdentifiers

enum ModeKind: String, CaseIterable, Identifiable {
    case ddc10, customMSID, adapter, ddc9
    var id: String { rawValue }

    var title: String {
        switch self {
        case .ddc10: return "Despertar del Cementerio v10 (DDCv10): every PSP-1000, 2000, 3000"
        case .customMSID: return "JigKick clone with your MSID (msid.bin)"
        case .adapter: return "JigKick clone with a microSD adapter's preset MSID"
        case .ddc9: return "Despertar del Cementerio v9 (DDCv9)"
        }
    }
}

@MainActor
@Observable
final class AppModel {
    var disks: [Disk] = []
    var hiddenDisks: [(Disk, String)] = []
    var selectedDiskID: String?
    var modeKind: ModeKind = ModeKind(rawValue: UserDefaults.standard.string(forKey: "installMode") ?? "") ?? .ddc10 {
        didSet { UserDefaults.standard.set(modeKind.rawValue, forKey: "installMode") }
    }
    var legacyIPL = UserDefaults.standard.bool(forKey: "legacyIPL") {
        didSet { UserDefaults.standard.set(legacyIPL, forKey: "legacyIPL") }
    }
    var msidFile: URL? = UserDefaults.standard.url(forKey: "msidFile") {
        didSet { UserDefaults.standard.set(msidFile, forKey: "msidFile") }
    }
    var adapter: Adapter = Adapter(rawValue: UserDefaults.standard.string(forKey: "adapter") ?? "") ?? .generic {
        didSet { UserDefaults.standard.set(adapter.rawValue, forKey: "adapter") }
    }
    var log: [String] = []
    var status = "Looking for a Memory Stick…"
    var busy = false
    var confirming = false
    var errorMessage: String?
    var finishedDiskID: String?
    /// The download in progress, shown as a progress bar.
    private(set) var downloadProgress: DownloadProgress?
    private(set) var jigKickReady = false
    private(set) var ddc9Version: String?
    private(set) var ddc10Ready = false

    let assets = Assets()
    @ObservationIgnored private var watcher: DiskWatcher?

    init() {
        refreshAssets()
        refreshDisks()
        watcher = DiskWatcher { [weak self] in
            MainActor.assumeIsolated { self?.refreshDisks() }
        }
    }

    var selectedDisk: Disk? { disks.first { $0.id == selectedDiskID } }

    var mode: InstallMode? {
        switch modeKind {
        case .ddc10: return .ddc10(legacyIPL: legacyIPL)
        case .ddc9: return .ddc9
        case .adapter: return .jigKick(.adapter(adapter))
        case .customMSID: return msidFile.map { .jigKick(.file($0)) }
        }
    }

    var needsJigKick: Bool { modeKind == .customMSID || modeKind == .adapter }

    var startBlocker: String? {
        if busy { return "Working…" }
        if selectedDisk == nil { return "Choose the Memory Stick to erase." }
        if modeKind == .customMSID && msidFile == nil { return "Choose your msid.bin file." }
        if needsJigKick && !jigKickReady { return "Get jigkick620.zip first." }
        return nil
    }

    func refreshAssets() {
        jigKickReady = assets.hasJigKick
        ddc9Version = assets.hasDDC9 ? (assets.ddc9Version ?? "cached") : nil
        ddc10Ready = assets.hasARK4 && assets.hasFirmware661
    }

    func refreshDisks() {
        guard !busy else { return }
        do {
            let all = try DiskInventory.externalDisks()
            disks = all.filter { $0.ineligibility() == nil }
            hiddenDisks = all.compactMap { disk in disk.ineligibility().map { (disk, $0) } }
        } catch {
            disks = []
            hiddenDisks = []
            status = "Could not list disks: \(error)"
            return
        }
        if selectedDiskID.map({ id in !disks.contains { $0.id == id } }) ?? true {
            selectedDiskID = disks.first(where: \.looksLikePSP)?.id
        }
        if let disk = selectedDisk, disk.looksLikePSP {
            status = "PSP Memory Stick found!"
        } else if disks.isEmpty {
            status = "Waiting for a Memory Stick. Insert it into a card reader."
        } else if selectedDisk == nil {
            status = "Choose the card reader that holds your Memory Stick."
        } else {
            status = "Ready."
        }
    }

    func chooseMSID() {
        let panel = NSOpenPanel()
        panel.title = "Choose your Memory Stick's MSID dump"
        panel.allowedContentTypes = [UTType(filenameExtension: "bin") ?? .data]
        panel.allowsOtherFileTypes = true
        if panel.runModal() == .OK { msidFile = panel.url }
    }

    func chooseJigKickZip() {
        let panel = NSOpenPanel()
        panel.title = "Choose jigkick620.zip"
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let assets = assets
        runInBackground("Checking \(url.lastPathComponent)…", done: "Imported \(url.lastPathComponent)") {
            try assets.importJigKick(from: url)
        }
    }

    func chooseFirmware() {
        let panel = NSOpenPanel()
        panel.title = "Choose Sony's PSP 6.61 update (EBOOT.PBP)"
        panel.allowedContentTypes = [UTType(filenameExtension: "PBP") ?? .data]
        panel.allowsOtherFileTypes = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let assets = assets
        runInBackground("Checking \(url.lastPathComponent)…", done: "Imported \(url.lastPathComponent) as the 6.61 update") {
            try assets.importFirmware661(from: url)
        }
    }

    func downloadJigKick() {
        let assets = assets, report = downloadReporter()
        runInBackground("Downloading jigkick620.zip from the original project's GitHub…", done: "Downloaded jigkick620.zip") {
            try await assets.downloadJigKick(progress: report)
        }
    }

    /// Runs file work off the main thread so the window stays responsive.
    private func runInBackground(_ start: String, done: String, _ work: @escaping @Sendable () async throws -> Void) {
        busy = true
        append(start)
        Task {
            do {
                try await Task.detached(operation: work).value
                append(done)
            } catch {
                append("Error: \(error)")
                errorMessage = "\(error)"
            }
            downloadProgress = nil
            busy = false
            refreshAssets()
        }
    }

    private func downloadReporter() -> DownloadProgressHandler {
        { [weak self] progress in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.downloadProgress = progress } }
        }
    }

    func start() {
        guard startBlocker == nil, let disk = selectedDisk, let mode else { return }
        busy = true
        finishedDiskID = nil
        log = []
        append("*** Begin installation: \(mode.title) on \(disk.title) ***")
        let builder = MediaBuilder(assets: assets)
        let report = downloadReporter()
        Task {
            do {
                _ = try await Task.detached {
                    try await builder.build(mode, on: disk, downloads: report) { line in
                        Task { @MainActor in self.append(line) }
                    }
                }.value
                finishedDiskID = disk.id
                status = "Done! Eject the card, then boot the PSP with Baryon Sweeper."
            } catch {
                append("Error: \(error)")
                status = "Failed. See the log below."
                errorMessage = "\(error)"
            }
            downloadProgress = nil
            busy = false
            refreshAssets()
            refreshDisks()
        }
    }

    func eject() {
        guard let id = finishedDiskID else { return }
        do {
            try DiskInventory.eject(id)
            append("Ejected \(id). You can remove the card.")
            finishedDiskID = nil
        } catch {
            errorMessage = "Could not eject \(id): \(error)"
        }
    }

    private func append(_ line: String) {
        log.append(line)
        status = line
        // A new step has started, so any download before it is finished.
        downloadProgress = nil
    }
}
