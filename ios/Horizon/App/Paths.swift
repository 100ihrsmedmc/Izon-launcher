import Foundation

/// The two folders IZON writes into. What lives inside them is decided by `RuntimeProfile`, so a
/// game folder, a settings file and a control layout have one owner.
/// Documents is visible in the Files app and in Finder (UIFileSharingEnabled), so the prepared
/// resources can be copied there by hand too.
enum Paths {
    static let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
    /// Launcher breadcrumbs, where the Files app shows them (Documents/logs).
    static let home = documents.appendingPathComponent("logs", isDirectory: true)

    static func ensure(_ kind: LauncherKind) {
        RuntimeProfile.of(kind).ensure()
    }
}
