import SwiftUI

/// The game files: Minecraft 26.3's own files from Mojang, which `horizon-prepare` turns into
/// the resources the game plays with.
struct GameFilesView: View {
    @EnvironmentObject var files: GameFilesStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            HZ.page.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Файлы игры").font(HZ.sans(20, .medium)).foregroundStyle(HZ.ink)
                    Spacer()
                    // Closing keeps the download going: reopening shows where it got to.
                    Button("Закрыть") { dismiss() }.buttonStyle(HZButton(kind: .pill))
                }
                Text("Клиент, библиотеки и ресурсы Minecraft \(MinecraftFiles.pinned.version) скачиваются с серверов Mojang в Documents/minecraft. Каждый файл сверяется с SHA-1 Mojang, целые файлы не скачиваются снова, прерванное продолжается.")
                    .font(HZ.sans(13)).foregroundStyle(HZ.muted).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)

                switch files.state {
                case .idle:
                    Button("Скачать") { files.start() }.buttonStyle(HZButton(kind: .accent))
                case .downloading(let progress):
                    ProgressView(value: fraction(progress))
                        .tint(HZ.accent)
                    Text(line(progress)).font(HZ.mono(12)).foregroundStyle(HZ.muted)
                    Button("Отменить") { files.cancel() }.buttonStyle(HZButton(kind: .text))
                case .done(let count):
                    Label("Скачано: \(count) файлов", systemImage: "checkmark.circle.fill")
                        .font(HZ.sans(14, .medium)).foregroundStyle(HZ.ready)
                    Text("Дальше эти файлы готовит horizon-prepare на компьютере (ему нужен JDK): импортируй полученную папку 26.3 здесь, в «Файлах игры».")
                        .font(HZ.sans(12)).foregroundStyle(HZ.muted).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Скачать заново") { files.start() }.buttonStyle(HZButton(kind: .text))
                case .failed(let why):
                    Text(why).font(HZ.sans(13)).foregroundStyle(HZ.danger)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Повторить") { files.start() }.buttonStyle(HZButton(kind: .accent))
                }
                Spacer(minLength: 0)
            }
            .padding(24)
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
        return "\(progress.filesDone) из \(progress.filesTotal) файлов · \(bytes) из \(total)"
    }
}
