import Foundation

// Native crashes leave a note in Documents/logs/signal.txt (CrashNote.swift), and Swift's own
// trap messages go to Documents/logs/stderr.log.
CrashNote.install()
CrashNote.redirectStderr()

// The game files' download says where it got to in Documents/logs/launcher.log (LauncherLog.swift).
MinecraftFiles.log.set { LauncherLog.note($0) }

// The app starts in Rust: winit runs UIApplicationMain and calls back
// hz_swift_show_launcher (AppBridge.swift) once the app is up.
exit(hz_run())
