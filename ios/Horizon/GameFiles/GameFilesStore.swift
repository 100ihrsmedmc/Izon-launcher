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
        let box = MinecraftFiles.ProgressBox()
        state = .downloading(box.current)
        // The download runs off the main thread; this reads its counters for the bar.
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.state = .downloading(box.current)
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        download = Task { [weak self] in
            do {
                try await MinecraftFiles.download(into: directory, progress: box)
                self?.finish(.done(files: box.current.filesTotal))
            } catch is CancellationError {
                self?.finish(.idle)
            } catch {
                self?.finish(.failed(error.localizedDescription))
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
        self.state = state
    }
}
