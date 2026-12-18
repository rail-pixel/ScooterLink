import Foundation

/// The diagnostics log, also kept in a text file that survives relaunches, so a ride can be
/// looked at afterwards ("Поделиться журналом"). Used from the main queue only.
final class LogFile {
    let url: URL
    private var handle: FileHandle?
    private let maxBytes: UInt64
    private let keepBytes: Int
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    init(url: URL = LogFile.defaultURL, maxBytes: UInt64 = 4_000_000, keepBytes: Int = 2_000_000) {
        self.url = url
        self.maxBytes = maxBytes
        self.keepBytes = keepBytes
    }

    static var defaultURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ScooterLink-log.txt")
    }

    func line(_ text: String, at date: Date = Date(), isError: Bool = false) -> String {
        "\(formatter.string(from: date)) \(isError ? "!! " : "")\(text)\n"
    }

    func append(_ text: String, at date: Date = Date(), isError: Bool = false) {
        guard let data = line(text, at: date, isError: isError).data(using: .utf8) else { return }
        do {
            let h = try openHandle()
            try h.seekToEnd()
            try h.write(contentsOf: data)
            if try h.offset() > maxBytes { try trim() }
        } catch {
            // Logging must never break the ride; drop the handle and try again next time.
            try? handle?.close()
            handle = nil
        }
    }

    func clear() {
        try? handle?.close()
        handle = nil
        try? FileManager.default.removeItem(at: url)
    }

    func contents() -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    private func openHandle() throws -> FileHandle {
        if let handle { return handle }
        if !FileManager.default.fileExists(atPath: url.path) {
            // Readable after the first unlock, so a ride with the phone locked still gets logged.
            FileManager.default.createFile(atPath: url.path, contents: nil,
                                           attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        }
        let h = try FileHandle(forUpdating: url)
        handle = h
        return h
    }

    /// Keeps the newest `keepBytes`, starting at a line boundary.
    private func trim() throws {
        try handle?.close()
        handle = nil
        let data = try Data(contentsOf: url)
        var tail = data.suffix(keepBytes)
        if let newline = tail.firstIndex(of: 0x0A) { tail = tail[(newline + 1)...] }
        try Data(tail).write(to: url, options: .atomic)
    }
}
