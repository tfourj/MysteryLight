import Foundation
import os

nonisolated enum LogLevel: Int, Sendable, Comparable, CaseIterable {
    case debug, info, warning, error

    var label: String {
        switch self {
        case .debug: "DEBUG"
        case .info: "INFO"
        case .warning: "WARN"
        case .error: "ERROR"
        }
    }

    init(label: String) {
        self = Self.allCases.first { $0.label == label } ?? .info
    }

    /// Maps zerolog levels from the Go node.
    init(zerolog level: Int) {
        switch level {
        case ...0: self = .debug
        case 2: self = .warning
        case 3...5: self = .error
        default: self = .info
        }
    }

    static func < (a: LogLevel, b: LogLevel) -> Bool { a.rawValue < b.rawValue }

    fileprivate var osType: OSLogType {
        switch self {
        case .debug: .debug
        case .info: .info
        case .warning: .default
        case .error: .error
        }
    }
}

/// One parsed log line.
nonisolated struct LogEntry: Identifiable, Sendable, Equatable {
    var id: Int
    var time: String
    var level: LogLevel
    var source: String
    var message: String
}

/// Log of one process. Each line goes to the unified log, which Xcode's console and Console.app
/// show, and is appended to a file in the App Group that the console screen reads and exports.
/// Files are plain appends without locks, so a suspended app is never killed for holding one.
nonisolated final class AppLog: @unchecked Sendable {
    static let app = AppLog(process: "app")
    static let tunnel = AppLog(process: "tunnel")

    static let subsystem = "com.tfourj.MysteryLight"
    private static let maxFileSize: UInt64 = 1_000_000
    private static let processes = ["app", "tunnel"]

    let process: String
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var loggers: [String: Logger] = [:]
    private var handle: FileHandle?
    private var writesSinceSizeCheck = 0

    private init(process: String) {
        self.process = process
        queue = DispatchQueue(label: "\(Self.subsystem).log.\(process)")
    }

    // MARK: Writing

    func debug(_ message: String, category: String = "main") { log(.debug, message, category: category) }
    func info(_ message: String, category: String = "main") { log(.info, message, category: category) }
    func warning(_ message: String, category: String = "main") { log(.warning, message, category: category) }
    func error(_ message: String, category: String = "main") { log(.error, message, category: category) }

    func log(_ level: LogLevel, _ message: String, category: String = "main") {
        let source = "\(process)/\(category)"
        logger(for: source).log(level: level.osType, "\(message, privacy: .public)")

        let date = Date()
        let flat = message.replacingOccurrences(of: "\n", with: " | ")
        queue.async { [self] in
            let line = "\(Self.timeFormatter.string(from: date))\t\(level.label)\t\(source)\t\(flat)\n"
            append(Data(line.utf8))
        }
    }

    private func logger(for source: String) -> Logger {
        lock.withLock {
            if let logger = loggers[source] { return logger }
            let logger = Logger(subsystem: Self.subsystem, category: source)
            loggers[source] = logger
            return logger
        }
    }

    private func append(_ data: Data) {
        let url = Self.fileURL(process)
        if handle == nil {
            try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            handle = try? FileHandle(forWritingTo: url)
        }
        guard let handle else { return }
        // Seek every time: the app may have cleared the file under this handle.
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)

        writesSinceSizeCheck += 1
        if writesSinceSizeCheck >= 100 {
            writesSinceSizeCheck = 0
            rotateIfNeeded(url)
        }
    }

    /// Keeps the current file and one older one.
    private func rotateIfNeeded(_ url: URL) {
        guard let size = try? handle?.offset(), size > Self.maxFileSize else { return }
        try? handle?.close()
        handle = nil
        let old = Self.oldFileURL(process)
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: url, to: old)
    }

    // MARK: Reading

    private static var directory: URL {
        AppGroup.container.appending(path: "logs", directoryHint: .isDirectory)
    }

    private static func fileURL(_ process: String) -> URL {
        directory.appending(path: "\(process).log")
    }

    private static func oldFileURL(_ process: String) -> URL {
        directory.appending(path: "\(process).1.log")
    }

    private static var allFiles: [URL] {
        processes.flatMap { [oldFileURL($0), fileURL($0)] }
    }

    /// Size and change time of every log file, to skip reading files that did not change.
    static func filesStamp() -> [Double] {
        allFiles.flatMap { url -> [Double] in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return [Double(values?.fileSize ?? 0), values?.contentModificationDate?.timeIntervalSince1970 ?? 0]
        }
    }

    /// The newest `limit` lines of all processes, oldest first. Each process gives at most `limit`
    /// lines, so only the end of its files is read.
    static func entries(limit: Int = 3000) -> [LogEntry] {
        var lines: [Substring] = []
        for process in processes {
            let current = tailLines(fileURL(process), limit: limit)
            if current.count < limit {
                lines.append(contentsOf: tailLines(oldFileURL(process), limit: limit - current.count))
            }
            lines.append(contentsOf: current)
        }
        // Lines start with a sortable timestamp; a stable sort keeps each file's order.
        let sorted = lines.enumerated()
            .sorted { a, b in
                let ta = a.element.prefix(23), tb = b.element.prefix(23)
                return ta == tb ? a.offset < b.offset : ta < tb
            }
            .suffix(limit)

        return sorted.enumerated().map { index, item in
            let parts = item.element.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count == 4 else {
                return LogEntry(id: index, time: "", level: .info, source: "", message: String(item.element))
            }
            return LogEntry(
                id: index,
                time: String(parts[0]),
                level: LogLevel(label: String(parts[1])),
                source: String(parts[2]),
                message: String(parts[3])
            )
        }
    }

    /// Up to `limit` last lines of a file. Reads about 400 bytes a line from the end, not the whole file.
    private static func tailLines(_ url: URL, limit: Int) -> [Substring] {
        guard limit > 0, let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return [] }
        let budget = limit == .max ? size : UInt64(min(limit, Int.max / 400) * 400)
        let start = size > budget ? size - budget : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd() else { return [] }
        var lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        // A read from the middle starts inside a line.
        if start > 0, !lines.isEmpty { lines.removeFirst() }
        return Array(lines.suffix(limit))
    }

    /// Writes all logs into one text file for sharing and returns its URL.
    static func exportFile() throws -> URL {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        var text = "MysteryLight \(version) (\(build)), iOS \(system)\n"
        text += "Exported \(timeFormatter.string(from: Date()))\n\n"
        for entry in entries(limit: .max) {
            text += "\(entry.time)  \(entry.level.label.padding(toLength: 5, withPad: " ", startingAt: 0))  "
            text += "\(entry.source)  \(entry.message)\n"
        }

        let stamp = fileStampFormatter.string(from: Date())
        let url = FileManager.default.temporaryDirectory.appending(path: "MysteryLight-logs-\(stamp).txt")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Empties all log files. Writers keep their handles and continue at the new end.
    static func clear() {
        for url in allFiles {
            if let handle = try? FileHandle(forWritingTo: url) {
                try? handle.truncate(atOffset: 0)
                try? handle.close()
            }
        }
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    private static let fileStampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()
}
