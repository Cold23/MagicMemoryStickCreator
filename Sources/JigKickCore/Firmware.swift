import CPSPDecrypt
import Foundation

/// Sony's official PSP firmware updaters, which DDCv10 needs: its Memory Stick boots the stock
/// 6.61 flash files straight from the card.
public enum Firmware {
    /// The 6.61 updater for every PSP except the PSPgo, from Sony's update server.
    public static let url661 = URL(string:
        "http://du01.psp.update.playstation.org/update/psp/image/us/2014_1212_6be8878f475ac5b1a499b95ab2f7d301/EBOOT.PBP")!
    /// MD5 of that file (it is also in Sony's URL). Checked because the server only offers HTTP.
    public static let md5661 = "6be8878f475ac5b1a499b95ab2f7d301"

    /// Extracts the updater's flash0 and flash1 files, still encrypted as they are on a PSP's
    /// flash, into `directory`/F0 and `directory`/F1. Same as `pspdecrypt -e`.
    public static func extract(_ updater: URL, to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var log = [CChar](repeating: 0, count: 2048)
        let result = jk_psar_extract(updater.path, directory.path, &log, log.count)
        guard result == 0 else {
            let detail = String(cString: log).trimmingCharacters(in: .whitespacesAndNewlines)
            throw BuildError("Could not extract the firmware updater \(updater.lastPathComponent): \(detail)")
        }
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("F0/kd").path) else {
            throw BuildError("\(updater.lastPathComponent) did not contain the PSP's flash files.")
        }
    }
}
