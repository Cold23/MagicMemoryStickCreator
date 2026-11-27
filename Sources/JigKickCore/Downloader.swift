import Foundation

public struct DownloadProgress: Sendable, Equatable {
    /// What is being downloaded, for example "ARK-4 v42069r206".
    public let name: String
    public let received: Int64
    /// nil when the server does not send the file's size.
    public let total: Int64?

    public var fraction: Double? {
        guard let total, total > 0 else { return nil }
        return min(1, Double(received) / Double(total))
    }

    public var sizeText: String {
        let received = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
        guard let total else { return received }
        return "\(received) of \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))"
    }
}

public typealias DownloadProgressHandler = @Sendable (DownloadProgress) -> Void

/// Downloads one file to a temporary location, reporting progress at most ten times a second.
final class Downloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    // The session calls the delegate methods one at a time on its own queue.
    private let name: String
    private let onProgress: DownloadProgressHandler?
    private var continuation: CheckedContinuation<URL, Error>?
    private var file: URL?
    private var failure: Error?
    private var lastReport = Date.distantPast
    private var reportedCompletion = false

    private init(name: String, onProgress: DownloadProgressHandler?) {
        self.name = name
        self.onProgress = onProgress
    }

    static func download(_ url: URL, name: String, progress: DownloadProgressHandler?) async throws -> URL {
        let downloader = Downloader(name: name, onProgress: progress)
        let session = URLSession(configuration: .default, delegate: downloader, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        // Sony's server gzips on the fly when allowed, and then sends no file size.
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                downloader.continuation = continuation
                session.downloadTask(with: request).resume()
            }
        } onCancel: {
            session.invalidateAndCancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil
        let now = Date()
        let complete = totalBytesWritten == total
        guard now.timeIntervalSince(lastReport) >= 0.1 || complete else { return }
        lastReport = now
        reportedCompletion = complete
        onProgress?(DownloadProgress(name: name, received: totalBytesWritten, total: total))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let host = downloadTask.originalRequest?.url?.host ?? "the server"
            failure = BuildError("Downloading \(name) failed: HTTP \(http.statusCode) from \(host).")
            return
        }
        // URLSession deletes `location` when this method returns.
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("mmsc-download-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            file = destination
            if !reportedCompletion, let size = try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int64 {
                onProgress?(DownloadProgress(name: name, received: size, total: size))
            }
        } catch {
            failure = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let result: Result<URL, Error>
        if let error {
            result = .failure(BuildError("Downloading \(name) failed: \(error.localizedDescription)"))
        } else if let failure {
            result = .failure(failure)
        } else if let file {
            result = .success(file)
        } else {
            result = .failure(BuildError("Downloading \(name) failed."))
        }
        continuation?.resume(with: result)
        continuation = nil
    }
}
