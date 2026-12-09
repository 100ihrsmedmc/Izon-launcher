import Foundation

/// The two folders every launcher writes into. What lives inside them is decided by
/// `RuntimeProfile`, so IZON and AIR never share a game folder, a settings file or a control layout.
/// Documents is visible in the Files app and in Finder (UIFileSharingEnabled), so the prepared
/// resources can be copied there by hand too.
enum Paths {
    static let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]

    static func ensure(_ kind: LauncherKind) {
        RuntimeProfile.of(kind).ensure()
    }
}
