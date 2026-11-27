import Foundation

public struct ShellError: Error, CustomStringConvertible {
    public let command: String
    public let status: Int32
    public let output: String

    public var description: String {
        let detail = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(command) failed (exit \(status))" + (detail.isEmpty ? "" : ": \(detail)")
    }
}

enum Shell {
    /// Runs a tool, waits, and returns stdout. Throws with stderr on a non-zero exit.
    @discardableResult
    static func run(_ tool: String, _ args: [String], stdin: Data? = nil) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let input = Pipe()
        process.standardInput = stdin == nil ? FileHandle.nullDevice : input
        try process.run()
        if let stdin {
            input.fileHandleForWriting.write(stdin)
            try? input.fileHandleForWriting.close()
        }
        // Read both pipes concurrently so a chatty tool can't fill one and block.
        var errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            errData = err.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let text = String(decoding: errData.isEmpty ? outData : errData, as: UTF8.self)
            throw ShellError(command: ([URL(fileURLWithPath: tool).lastPathComponent] + args).joined(separator: " "),
                             status: process.terminationStatus, output: text)
        }
        return outData
    }

    static func plist(_ tool: String, _ args: [String]) throws -> [String: Any] {
        let data = try run(tool, args)
        guard let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw ShellError(command: tool, status: 0, output: "unexpected plist output")
        }
        return dict
    }
}
