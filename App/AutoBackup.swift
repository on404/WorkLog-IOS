import Foundation

/// The weekly automatic backup, into the app's Documents folder (Files › On My iPhone › Work Log).
/// Keeps the last 4; protected with the backup password when one is set.
enum AutoBackup {
    static let keep = 4
    static let every: Int64 = 7 * 24 * hourMs

    static var folder: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Backups", isDirectory: true) }

    static func runIfDue(force: Bool = false, now: Int64 = nowMs()) {
        let s = Env.data.settings.load().local
        guard !Env.data.isLocked, s.autoBackup, force || now - s.lastAutoBackup >= every else { return }
        DispatchQueue.global(qos: .utility).async {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                SafeFile.keepOutOfDeviceBackup(folder)          // it has the payslip numbers
                let url = folder.appendingPathComponent(DataBackup.fileName(LocalDate(ms: now)))
                try BackupFile.bytes().write(to: url, options: .atomic)
                let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
                let old = files.filter { $0.lastPathComponent.hasPrefix("worklog-backup-") }.sorted { $0.lastPathComponent > $1.lastPathComponent }.dropFirst(keep)
                old.forEach { try? FileManager.default.removeItem(at: $0) }
                Env.data.settings.edit { $0.local.lastAutoBackup = now }
            } catch {}
        }
    }
}
