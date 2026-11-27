import CKirk
import Darwin
import Foundation

/// A raw disk device (/dev/rdiskN) open for reading and writing.
///
/// When the current user cannot open it (any real card), it is opened through
/// /usr/libexec/authopen, Apple's tool for this: it asks for an administrator password,
/// opens the device as root and passes the descriptor back. Because authopen runs as our
/// child, macOS attributes the removable-volume access to this app, so the Privacy prompt
/// can appear. (A "do shell script … with administrator privileges" root shell runs under
/// Apple's authtrampoline instead, and macOS denies it removable-volume access outright.)
final class RawDevice {
    static let sectorSize = 512
    /// Overridable in tests.
    static var authopenPath = "/usr/libexec/authopen"

    let path: String
    let blockSize: Int
    let blockCount: Int64
    private var fd: Int32

    static func needsAuthorization(_ path: String) -> Bool {
        access(path, R_OK | W_OK) != 0
    }

    init(path: String, forceAuthopen: Bool = false) throws {
        self.path = path
        if forceAuthopen || Self.needsAuthorization(path) {
            fd = try Self.openWithAuthopen(path)
        } else {
            fd = open(path, O_RDWR)
            guard fd >= 0 else { throw Self.posixError("Could not open \(path)") }
        }
        var size: UInt32 = 0
        var count: UInt64 = 0
        guard jk_disk_geometry(fd, &size, &count) == 0 else {
            let error = Self.posixError("Could not read the size of \(path)")
            Darwin.close(fd)
            throw error
        }
        blockSize = Int(size)
        blockCount = Int64(count)
    }

    deinit { close() }

    func close() {
        if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
    }

    func write(_ data: Data, atSector sector: Int64) throws {
        precondition(data.count % Self.sectorSize == 0, "raw writes must be whole sectors")
        let offset = off_t(sector) * off_t(Self.sectorSize)
        var done = 0
        try data.withUnsafeBytes { raw in
            while done < raw.count {
                let n = pwrite(fd, raw.baseAddress! + done, raw.count - done, offset + off_t(done))
                if n < 0 {
                    if errno == EINTR { continue }
                    throw Self.posixError("Writing \(path) at sector \(sector)")
                }
                done += n
            }
        }
    }

    func writeZeros(atSector sector: Int64, count: Int64) throws {
        let chunkSectors: Int64 = 2048
        let zeros = Data(count: Int(chunkSectors) * Self.sectorSize)
        var written: Int64 = 0
        while written < count {
            let n = min(chunkSectors, count - written)
            try write(n == chunkSectors ? zeros : zeros.prefix(Int(n) * Self.sectorSize), atSector: sector + written)
            written += n
        }
    }

    func read(atSector sector: Int64, count: Int) throws -> Data {
        var data = Data(count: count * Self.sectorSize)
        let offset = off_t(sector) * off_t(Self.sectorSize)
        let n = data.withUnsafeMutableBytes { pread(fd, $0.baseAddress!, $0.count, offset) }
        guard n == data.count else { throw Self.posixError("Reading \(path) at sector \(sector)") }
        return data
    }

    func synchronize() throws {
        if fcntl(fd, F_FULLFSYNC) != 0 && fsync(fd) != 0 {
            throw Self.posixError("Flushing \(path)")
        }
    }

    private static func openWithAuthopen(_ path: String) throws -> Int32 {
        var sockets: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0 else { throw posixError("socketpair") }
        defer { Darwin.close(sockets[0]) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: authopenPath)
        process.arguments = ["-stdoutpipe", "-o", String(O_RDWR), path]
        let childEnd = FileHandle(fileDescriptor: sockets[1], closeOnDealloc: true)
        let stderr = Pipe()
        process.standardOutput = childEnd
        process.standardError = stderr
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            try? childEnd.close()
            throw error
        }
        try? childEnd.close()   // so we see EOF if authopen exits without sending a descriptor

        let fd = jk_receive_fd(sockets[0])
        let message = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        process.waitUntilExit()
        if fd >= 0 && process.terminationStatus == 0 { return fd }
        if fd >= 0 { Darwin.close(fd) }

        if message.localizedCaseInsensitiveContains("not permitted") {
            throw BuildError("macOS blocked access to the card. Open System Settings → Privacy & Security → "
                             + "Files & Folders, turn on Removable Volumes for Magic Memory Stick Creator, and try again. (\(message))")
        }
        throw BuildError("Could not open \(path) for writing: administrator access was cancelled or denied"
                         + (message.isEmpty ? "." : " (\(message))."))
    }

    static func posixError(_ what: String) -> BuildError {
        BuildError("\(what): \(String(cString: strerror(errno)))")
    }
}
