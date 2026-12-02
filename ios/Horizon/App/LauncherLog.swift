import Foundation

/// The launcher's own breadcrumbs, in `Documents/logs/launcher.log`, where the Files app shows
/// them: when the game files' download ends badly, the last line says how far it got — whether the
/// app crashed (CrashNote.swift writes the stack), or iOS ended it for memory (no stack at all).
enum LauncherLog {
    private static let lock = NSLock()
    private static let url = Paths.home.appendingPathComponent("launcher.log")
    /// Older lines go before the file is cut back, so it cannot grow without bound.
    private static let limit: UInt64 = 512 * 1024

    static func note(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        let manager = FileManager.default
        try? manager.createDirectory(at: Paths.home, withIntermediateDirectories: true)
        if let size = (try? manager.attributesOfItem(atPath: url.path))?[.size] as? NSNumber,
           size.uint64Value > limit {
            try? manager.removeItem(at: url)
        }
        let stamp = ISO8601DateFormatter().string(from: Date())
        guard let data = "\(stamp) \(line)\n".data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}
