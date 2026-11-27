import Foundation
import Testing
@testable import JigKickCore

/// Runs Downloader against a local HTTP server: /file sends Content-Length, /stream sends none
/// (like a server that compresses on the fly), anything else is a 404.
@Suite(.serialized) struct DownloaderTests {
    final class Server {
        let process = Process()
        let port: Int
        let payload: Data

        init(payload: Data) throws {
            self.payload = payload
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("mmsc-payload-\(UUID())")
            try payload.write(to: file)
            let script = """
            import http.server, sys
            data = open(sys.argv[1], 'rb').read()
            class Handler(http.server.BaseHTTPRequestHandler):
                protocol_version = 'HTTP/1.0'
                def log_message(self, *args): pass
                def do_GET(self):
                    if self.path not in ('/file', '/stream'):
                        self.send_error(404); return
                    self.send_response(200)
                    if self.path == '/file': self.send_header('Content-Length', str(len(data)))
                    self.end_headers()
                    for i in range(0, len(data), 65536): self.wfile.write(data[i:i + 65536])
            server = http.server.HTTPServer(('127.0.0.1', 0), Handler)
            print(server.server_address[1], flush=True)
            server.serve_forever()
            """
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = ["-I", "-c", script, file.path]
            process.standardOutput = output
            try process.run()
            let line = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
            port = Int(line.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        }

        func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(port)\(path)")! }

        deinit { process.terminate() }
    }

    final class Reports: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [DownloadProgress] = []
        func add(_ progress: DownloadProgress) { lock.withLock { items.append(progress) } }
        var all: [DownloadProgress] { lock.withLock { items } }
    }

    static let payload = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })

    @Test(arguments: ["/file", "/stream"])
    func downloadsAndReportsProgressToTheEnd(path: String) async throws {
        let server = try Server(payload: Self.payload)
        let reports = Reports()
        let file = try await Downloader.download(server.url(path), name: "test") { reports.add($0) }
        defer { try? FileManager.default.removeItem(at: file) }

        #expect(try Data(contentsOf: file) == Self.payload)
        let all = reports.all
        #expect(all.last == DownloadProgress(name: "test", received: Int64(Self.payload.count), total: Int64(Self.payload.count)))
        #expect(all.filter { $0.received == $0.total }.count == 1, "completion is reported once")
        #expect(zip(all, all.dropFirst()).allSatisfy { $0.received <= $1.received })
        if path == "/file" { #expect(all.allSatisfy { $0.total == Int64(Self.payload.count) }) }
    }

    @Test func reportsHTTPErrors() async throws {
        let server = try Server(payload: Data("x".utf8))
        await #expect(throws: BuildError("Downloading test failed: HTTP 404 from 127.0.0.1.")) {
            _ = try await Downloader.download(server.url("/missing"), name: "test", progress: nil)
        }
    }
}
