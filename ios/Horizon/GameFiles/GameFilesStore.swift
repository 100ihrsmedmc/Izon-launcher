import Foundation

/// The pinned version's files, downloaded from Mojang into Documents/minecraft: what
/// `horizon-prepare` reads to build the resources the game plays with.
@MainActor
final class GameFilesStore: ObservableObject {
    enum State: Equatable {
        case idle
        case downloading(MinecraftFiles.Progress)
        case done(files: Int)
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    /// Minecraft's own files for this launcher (`--minecraft-dir` for horizon-prepare).
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    var isDownloading: Bool {
        if case .downloading = state { return true }
        return false
    }

    private var download: Task<Void, Never>?
    private var ticker: Task<Void, Never>?

    func start() {
        start(into: directory)
    }

    func start(into directory: URL) {
        guard !isDownloading else { return }
        LauncherLog.note("ui: download pressed")
        let box = MinecraftFiles.ProgressBox()
        state = .downloading(box.current)
        LauncherLog.note("ui: progress view shown")
        // The download runs off the main thread; this reads its counters for the bar.
        ticker = Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                self?.state = .downloading(box.current)
                ticks += 1
                if ticks % 16 == 0 {
                    let now = box.current
                    LauncherLog.note("ui: alive, \(now.filesDone)/\(now.filesTotal) files, "
                                     + "\(now.bytesDone) bytes")
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        LauncherLog.note("game files: start into \(directory.path)")
        // Off the main actor and off the main thread: the download reads and writes gigabytes.
        download = Task.detached(priority: .utility) { [weak self] in
            do {
                // `natives: false`: iOS never runs the desktop game's native libraries, and
                // `horizon-prepare` reads only the jars.
                try await MinecraftFiles.download(into: directory, natives: false, progress: box)
                LauncherLog.note("game files: done, \(box.current.filesTotal) files")
                await self?.finish(.done(files: box.current.filesTotal))
            } catch is CancellationError {
                LauncherLog.note("game files: cancelled")
                await self?.finish(.idle)
            } catch {
                LauncherLog.note("game files: failed, \(error.localizedDescription)")
                await self?.finish(.failed(error.localizedDescription))
            }
        }
    }

    func cancel() {
        download?.cancel()
        download = nil
        ticker?.cancel()
        ticker = nil
    }

    private func finish(_ state: State) {
        ticker?.cancel()
        ticker = nil
        download = nil
        LauncherLog.note("ui: finished, \(state)")
        self.state = state
    }
}
