import Foundation
import Testing
@testable import JigKickCore

func randomData(_ count: Int) -> Data {
    Data((0..<count).map { _ in UInt8.random(in: 0...255) })
}

@Suite struct PrxCryptoTests {
    let msid = randomData(16)
    let banner = randomData(128)

    @Test(arguments: [1, 15, 16, 4856, 65696, 141_800])
    func roundTripRestoresPlaintextWithZeroPadding(size: Int) throws {
        let plain = randomData(size)
        let enc = try PrxCrypto.encrypt(plain, msid: msid, banner: banner)
        let padded = 0x10 - size % 0x10 + size
        #expect(enc.count == 0x150 + padded)
        #expect(enc.prefix(4) == Data([0, 0, 0, 0]))

        let dec = try PrxCrypto.decrypt(enc, msid: msid)
        #expect(dec.count == padded)
        #expect(dec.prefix(size) == plain)
        #expect(dec.dropFirst(size).allSatisfy { $0 == 0 })
    }

    @Test func otherMSIDCannotDecrypt() throws {
        let enc = try PrxCrypto.encrypt(randomData(4096), msid: msid, banner: banner)
        var other = msid
        other[0] ^= 0xFF
        #expect(throws: PrxCryptoError.self) { try PrxCrypto.decrypt(enc, msid: other) }
    }

    @Test func rejectsBadInput() {
        #expect(throws: PrxCryptoError.self) { try PrxCrypto.encrypt(randomData(64), msid: randomData(15), banner: banner) }
        #expect(throws: PrxCryptoError.self) { try PrxCrypto.encrypt(randomData(64), msid: msid, banner: randomData(127)) }
        #expect(throws: PrxCryptoError.self) { try PrxCrypto.decrypt(randomData(0x100), msid: msid) }
    }

    /// Runs against the real JigKick 6.20 files when JKMC_JIGKICK_ZIP points at jigkick620.zip.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["JKMC_JIGKICK_ZIP"] != nil))
    func realJigKickFilesRoundTripForEveryAdapterMSID() throws {
        let zip = ProcessInfo.processInfo.environment["JKMC_JIGKICK_ZIP"]!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("jkmc-real-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        try Shell.run("/usr/bin/ditto", ["-x", "-k", zip, dir.path])
        let dec = dir.appendingPathComponent("dec")
        let realBanner = try Data(contentsOf: dec.appendingPathComponent("banner.bin"))
        for adapter in Adapter.allCases {
            let adapterMSID = try Data(contentsOf: dir.appendingPathComponent(adapter.msidFile))
            let out = dir.appendingPathComponent("enc-\(adapter.rawValue)")
            let count = try PrxCrypto.encryptDirectory(dec, to: out, msid: adapterMSID, banner: realBanner)
            #expect(count == 35)
        }
    }
}
