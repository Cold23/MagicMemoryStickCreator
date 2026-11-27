import CKirk
import Foundation

public struct PrxCryptoError: Error, CustomStringConvertible, Equatable {
    public let code: Int32

    public var description: String {
        switch code {
        case JK_ERR_ARGUMENT: return "invalid input"
        case JK_ERR_NOMEM: return "out of memory"
        case JK_ERR_TRUNCATED: return "file is truncated or not a JigKick .prx.enc"
        case JK_ERR_SHA1_MISMATCH: return "header SHA1 mismatch (wrong MSID?)"
        case JK_ERR_MSID_MISMATCH: return "file is encrypted for a different MSID"
        default: return String(format: "KIRK error 0x%X", code)
        }
    }
}

/// JigKick PRX encryption bound to a Memory Stick ID (the native decrypt_sp).
public enum PrxCrypto {
    public static let msidSize = Int(JK_MSID_SIZE)
    public static let bannerSize = Int(JK_BANNER_SIZE)

    public static func encrypt(_ plain: Data, msid: Data, banner: Data) throws -> Data {
        guard msid.count == msidSize, banner.count == bannerSize, !plain.isEmpty else {
            throw PrxCryptoError(code: JK_ERR_ARGUMENT)
        }
        var out: UnsafeMutablePointer<UInt8>?
        var outSize = 0
        let code = plain.withUnsafeBytes { p in
            msid.withUnsafeBytes { m in
                banner.withUnsafeBytes { b in
                    jk_prx_encrypt(p.bindMemory(to: UInt8.self).baseAddress, plain.count,
                                   m.bindMemory(to: UInt8.self).baseAddress,
                                   b.bindMemory(to: UInt8.self).baseAddress, &out, &outSize)
                }
            }
        }
        return try take(out, outSize, code)
    }

    /// Returns the plaintext zero-padded to 16 bytes, exactly as decrypt_sp writes it.
    public static func decrypt(_ enc: Data, msid: Data) throws -> Data {
        guard msid.count == msidSize else { throw PrxCryptoError(code: JK_ERR_ARGUMENT) }
        var out: UnsafeMutablePointer<UInt8>?
        var outSize = 0
        let code = enc.withUnsafeBytes { e in
            msid.withUnsafeBytes { m in
                jk_prx_decrypt(e.bindMemory(to: UInt8.self).baseAddress, enc.count,
                               m.bindMemory(to: UInt8.self).baseAddress, &out, &outSize, nil)
            }
        }
        return try take(out, outSize, code)
    }

    private static func take(_ out: UnsafeMutablePointer<UInt8>?, _ size: Int, _ code: Int32) throws -> Data {
        guard code == 0, let out else { throw PrxCryptoError(code: code == 0 ? JK_ERR_NOMEM : code) }
        return Data(bytesNoCopy: out, count: size, deallocator: .free)
    }

    /// Encrypts every `*.prx` in `source` into `destination/<name>.prx.enc`, then decrypts
    /// each result again to prove it round-trips before anything touches the card.
    public static func encryptDirectory(_ source: URL, to destination: URL, msid: Data, banner: Data,
                                        progress: (String) -> Void = { _ in }) throws -> Int {
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let files = try fm.contentsOfDirectory(atPath: source.path)
            .filter { $0.lowercased().hasSuffix(".prx") }
            .sorted()
        for name in files {
            progress(name)
            let plain = try Data(contentsOf: source.appendingPathComponent(name))
            let enc = try encrypt(plain, msid: msid, banner: banner)
            let check = try decrypt(enc, msid: msid)
            guard check.prefix(plain.count) == plain else {
                throw PrxCryptoError(code: JK_ERR_SHA1_MISMATCH)
            }
            try enc.write(to: destination.appendingPathComponent(name + ".enc"))
        }
        return files.count
    }
}
