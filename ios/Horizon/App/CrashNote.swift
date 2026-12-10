import Darwin
import Foundation

/// Native crashes (Metal, the driver, a bad pointer, a Swift trap) end the process without a Rust
/// panic. These handlers write the signal and the stack to Documents/logs/signal.txt first. If
/// neither this file nor panic.txt appears after the game vanished, iOS killed it (memory,
/// watchdog).
///
/// The stack comes from `backtrace_symbols_fd`, not `Thread.callStackSymbols`: the Swift runtime
/// cannot run inside a signal handler, and calling it there writes nothing at all.
enum CrashNote {
    private static var path: [CChar] = []
    /// Opened once: a signal handler cannot open a file.
    private static var fd: Int32 = -1
    /// Allocated once: a handler cannot allocate, and a Swift array read there trips the
    /// exclusivity check.
    private static let frames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 128)
    private static let scratch = UnsafeMutablePointer<CChar>.allocate(capacity: 96)

    private static var logs: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("logs", isDirectory: true)
    }

    static func install() {
        let dir = logs
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        path = Array(dir.appendingPathComponent("signal.txt").path.utf8CString)
        fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0o644)

        NSSetUncaughtExceptionHandler { exception in
            let text = "Objective-C exception: \(exception.name.rawValue): \(exception.reason ?? "")\n\n"
                + exception.callStackSymbols.joined(separator: "\n")
            CrashNote.write(text)
        }
        // A stack overflow leaves no stack for the handler: it runs on a stack of its own instead
        // (the main thread's; other threads still use their own stack).
        let altSize = 256 * 1024
        var alt = stack_t(ss_sp: UnsafeMutableRawPointer.allocate(byteCount: altSize, alignment: 16),
                          ss_size: altSize, ss_flags: 0)
        sigaltstack(&alt, nil)
        // Warm the unwinder: its first call loads what it needs, which cannot happen in a handler.
        _ = backtrace(frames, 128)
        let handler: @convention(c) (Int32) -> Void = { number in
            CrashNote.writeHeader(number)
            CrashNote.writeStack()
            signal(number, SIG_DFL)
            raise(number)
        }
        for sig in [SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP] {
            var action = sigaction(__sigaction_u: __sigaction_u(__sa_handler: handler),
                                   sa_mask: 0, sa_flags: SA_ONSTACK)
            sigaction(sig, &action, nil)
        }
    }

    /// Swift's runtime traps say why ("Fatal error: …", "Swift runtime failure: …") on stderr, which
    /// nothing keeps on a phone. This sends it to Documents/logs/stderr.log instead, so a trap
    /// leaves its reason beside its stack.
    static func redirectStderr() {
        let dir = logs
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("stderr.log")
        if let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber,
           size.uint64Value > 2 * 1024 * 1024 {
            try? FileManager.default.removeItem(at: file)
        }
        if let stream = freopen(file.path, "a", stderr) {
            setvbuf(stream, nil, _IONBF, 0)
        }
    }

    /// Built by hand: a Swift string there allocates, and the runtime is in no state to.
    private static func writeHeader(_ number: Int32) {
        guard fd >= 0 else { return }
        var i = 0
        for byte in "\nsignal ".utf8 {
            scratch[i] = CChar(bitPattern: byte)
            i += 1
        }
        if number >= 10 {
            scratch[i] = CChar(48 + (number / 10) % 10)
            i += 1
        }
        scratch[i] = CChar(48 + number % 10)
        i += 1
        let tail = pthread_main_np() == 1 ? " on thread main\n\n" : " on thread other\n\n"
        for byte in tail.utf8 {
            scratch[i] = CChar(bitPattern: byte)
            i += 1
        }
        _ = Darwin.write(fd, scratch, i)
    }

    private static func writeStack() {
        guard fd >= 0 else { return }
        let count = backtrace(frames, 128)
        guard count > 0 else {
            let text = "no stack: backtrace returned nothing\n"
            text.utf8CString.withUnsafeBufferPointer { buf in
                _ = Darwin.write(fd, buf.baseAddress, max(buf.count - 1, 0))
            }
            return
        }
        backtrace_symbols_fd(frames, count, fd)
    }

    fileprivate static func write(_ text: String) {
        let descriptor = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard descriptor >= 0 else { return }
        text.utf8CString.withUnsafeBufferPointer { buf in
            _ = Darwin.write(descriptor, buf.baseAddress, max(buf.count - 1, 0))
        }
        close(descriptor)
    }
}
