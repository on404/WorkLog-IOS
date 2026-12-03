import Foundation

/// The app's data: entries, settings and payslips, in one folder (the app group's, shared with widgets).
public final class WorkLogData {
    public let folder: URL
    public let work: WorkStore
    public let settings: SettingsStore
    public let pay: PayslipStore

    public init(folder: URL) {
        self.folder = folder
        work = WorkStore(url: folder.appendingPathComponent("entries.json"))
        settings = SettingsStore(url: folder.appendingPathComponent("settings.json"))
        pay = PayslipStore(url: folder.appendingPathComponent("payslips.json"))
    }

    public enum Result: Equatable {
        case checkedIn(WorkSession)
        case checkedOut(WorkSession)
        /// Nothing to do, e.g. "check out" when not checked in.
        case unchanged
    }

    public func toggle(_ now: Int64 = nowMs()) -> Result {
        work.activeSession(now) == nil ? checkIn(now) : checkOut(now)
    }

    public func checkIn(_ now: Int64 = nowMs()) -> Result {
        let s = settings.load()
        guard let session = work.checkIn(now, job: s.profile.currentJob) else { return .unchanged }
        if s.profile.onBreak { settings.edit { $0.profile.onBreak = false } }
        return .checkedIn(session)
    }

    public func checkOut(_ now: Int64 = nowMs()) -> Result {
        guard let s = work.checkOut(now) else { return .unchanged }
        settings.edit { $0.local.reminderAt = 0; $0.local.reminderFor = 0 }
        return .checkedOut(s)
    }

    /// A break: check out now and show "End break" (ending it checks in again).
    public func startBreak(_ now: Int64 = nowMs()) -> Result {
        let r = checkOut(now)
        if case .checkedOut = r { settings.edit { $0.profile.onBreak = true } }
        return r
    }

    // ---------------- automatic check-in ----------------

    /// Ignore leaving right after an automatic check-in (GPS jitter at the edge).
    public static let debounceMs: Int64 = 3 * 60_000
    /// Walking between buildings can leave the zone briefly: the same entry goes on.
    public static let resumeMs: Int64 = 10 * 60_000

    public enum AutoKind: String { case checkedIn = "in", checkedOut = "out", resumed = "resume" }

    /// Arrived at (enter) or left (exit) the spots [ids]. Checks in when inside any spot,
    /// out when outside all of them. Returns what changed.
    public func autoTransition(enter: Bool, ids: [String], now: Int64 = nowMs()) -> (AutoKind, WorkSession)? {
        var snap = settings.load()
        if enter { snap.local.autoInside.formUnion(ids) } else { snap.local.autoInside.subtract(ids) }
        settings.edit { $0.local.autoInside = snap.local.autoInside }
        let active = work.activeSession(now)
        let l = snap.local
        var result: (AutoKind, WorkSession)?
        if enter && active == nil {
            if l.autoUndoKind == "out", now - l.autoLastAt >= 0, now - l.autoLastAt < WorkLogData.resumeMs,
               var last = work.all().first(where: { $0.id == l.autoUndoId }), last.checkOut == l.autoLastAt {
                last.checkOut = nil
                work.update(last)
                result = (.resumed, last)
            } else {
                let job = l.workplaces.first { w in ids.contains { $0.hasPrefix("w\(w.id)_") } }?.job ?? 0
                if let s = work.checkIn(now, job: job) { result = (.checkedIn, s) }
            }
        } else if !enter, snap.local.autoInside.isEmpty, let a = active, now - (a.checkIn ?? now) >= WorkLogData.debounceMs {
            if case .checkedOut(let s) = checkOut(now) { result = (.checkedOut, s) }
        }
        guard let r = result else { return nil }
        settings.edit {
            $0.local.autoLastAt = now
            $0.local.autoUndoId = r.1.id
            $0.local.autoUndoKind = r.0.rawValue
        }
        return r
    }

    /// Undo the last automatic check-in / check-out, if it is still as it was.
    public func autoUndo() -> Bool {
        let l = settings.load().local
        settings.edit { $0.local.autoUndoId = -1; $0.local.autoUndoKind = "" }
        guard var s = work.all().first(where: { $0.id == l.autoUndoId }) else { return false }
        switch l.autoUndoKind {
        case "in":
            guard s.checkIn == l.autoLastAt, s.checkOut == nil else { return false }
            work.delete(s.id)
        case "out":
            guard s.checkOut == l.autoLastAt else { return false }
            s.checkOut = nil
            work.update(s)
        default: return false
        }
        return true
    }

    /// Everything as backup JSON.
    public func backupJson(now: Int64 = nowMs()) -> Data {
        let s = settings.load()
        return DataBackup.toJson(work.all(), s.goal, s.profile, pay.load(), now: now)
    }

    /// Restore: [replace] = the backup replaces everything; otherwise its entries are added. Returns entries added.
    @discardableResult
    public func apply(_ c: DataBackup.Contents, replace: Bool) -> Int {
        // keep the current data so a restore can be undone
        try? backupJson().write(to: folder.appendingPathComponent("before_restore.json"), options: .atomic)
        if let p = c.payslips { pay.apply(p, replace: replace) }
        guard replace else { return work.merge(c.sessions) }
        work.replaceAll(c.sessions)
        settings.edit { s in
            if let g = c.settings { s.goal = g }
            if let p = c.profile { s.profile = DataBackup.merged(s.profile, with: p) }
        }
        return c.sessions.count
    }

    public var canUndoRestore: Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent("before_restore.json").path) }

    public func undoRestore() -> Bool {
        let f = folder.appendingPathComponent("before_restore.json")
        guard let data = try? Data(contentsOf: f), let c = try? DataBackup.parse(data) else { return false }
        work.replaceAll(c.sessions)
        settings.edit { s in
            if let g = c.settings { s.goal = g }
            if let p = c.profile { s.profile = DataBackup.merged(s.profile, with: p) }
        }
        if let p = c.payslips { pay.apply(p, replace: true) }
        try? FileManager.default.removeItem(at: f)
        return true
    }
}
