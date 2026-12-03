import Foundation

/// Where the data lives: the app group's folder, shared by the app, its widgets and Siri.
enum Env {
    static let appGroup = "group.io.github.on404.worklog"
    static let bundleId = "io.github.on404.worklog"

    static var folder: URL = {
        if let dir = ProcessInfo.processInfo.environment["WORKLOG_DATA_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        if let g = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
            return g.appendingPathComponent("WorkLog", isDirectory: true)
        }
        // unsigned builds (simulator tests) have no app group: the app's own folder
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("WorkLog", isDirectory: true)
    }()

    static let data = WorkLogData(folder: folder)

    /// Is this the app itself (not a widget or another extension)?
    static var isApp: Bool { !Bundle.main.bundlePath.hasSuffix(".appex") }

    /// Applies the saved language. Call at start and after the language changes.
    static func applyLanguage() { Lang.use(data.settings.load().local.language) }
}
