import SwiftUI

/// The game files: Minecraft 26.3's own files from Mojang, which `horizon-prepare` turns into
/// the resources the game plays with.
struct GameFilesView: View {
    /// Passed in, not read from the environment: a sheet does not inherit the objects a view adds
    /// inside its body (only the ones the app puts at the root), and looking for it there trapped
    /// the launcher as the sheet opened.
    @ObservedObject var files: GameFilesStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            HZ.page.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Game files").font(HZ.sans(20, .medium)).foregroundStyle(HZ.ink)
                    Spacer()
                    // Closing keeps the download going: reopening shows where it got to.
                    Button("Close") { dismiss() }.buttonStyle(HZButton(kind: .pill))
                }
                Text("The Minecraft client, libraries and assets download from Mojang's servers into Documents/minecraft. Every file is checked against Mojang's SHA-1, whole files are not downloaded again, and an interrupted one resumes.")
                    .font(HZ.sans(13)).foregroundStyle(HZ.muted).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)

                switch files.state {
                case .idle:
                    Button("Download") { files.start() }.buttonStyle(HZButton(kind: .accent))
                case .downloading(let progress):
                    ProgressView(value: fraction(progress))
                        .tint(HZ.accent)
                    Text(line(progress)).font(HZ.mono(12)).foregroundStyle(HZ.muted)
                    Button("Cancel") { files.cancel() }.buttonStyle(HZButton(kind: .text))
                case .done(let count):
                    Label("Downloaded files: \(count)", systemImage: "checkmark.circle.fill")
                        .font(HZ.sans(14, .medium)).foregroundStyle(HZ.ready)
                    Text("Next, horizon-prepare prepares these files on a computer (it needs a JDK): import the 26.3 folder it makes here, in Game files.")
                        .font(HZ.sans(12)).foregroundStyle(HZ.muted).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Download again") { files.start() }.buttonStyle(HZButton(kind: .text))
                case .failed(let why):
                    Text(why).font(HZ.sans(13)).foregroundStyle(HZ.danger)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Retry") { files.start() }.buttonStyle(HZButton(kind: .accent))
                }
                Spacer(minLength: 0)
            }
            .padding(24)
            .glassCard(cornerRadius: 28)
        }
        .preferredColorScheme(.dark)
    }

    private func fraction(_ progress: MinecraftFiles.Progress) -> Double {
        if progress.bytesTotal > 0 { return Double(progress.bytesDone) / Double(progress.bytesTotal) }
        guard progress.filesTotal > 0 else { return 0 }
        return Double(progress.filesDone) / Double(progress.filesTotal)
    }

    private func line(_ progress: MinecraftFiles.Progress) -> String {
        let bytes = ByteCountFormatter.string(fromByteCount: progress.bytesDone, countStyle: .file)
        let total = ByteCountFormatter.string(fromByteCount: progress.bytesTotal, countStyle: .file)
        return "\(progress.filesDone) of \(progress.filesTotal) files · \(bytes) of \(total)"
    }
}
