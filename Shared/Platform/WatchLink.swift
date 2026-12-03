import Foundation

/// What the iPhone and the Apple Watch send each other.
/// iPhone → watch: the recent entries and the work-week settings (application context).
/// Watch → iPhone: "check in / out / break at this moment" (a message, or queued when the iPhone is away).
enum WatchLink {
    static let daysSent = 45

    static func context(_ data: WorkLogData, now: Int64 = nowMs()) -> [String: Any] {
        let from = LocalDate(ms: now).minusDays(daysSent)
        let s = data.settings.load()
        let recent = data.work.all().filter { $0.day >= from }.map { x -> [String: Any] in
            var o = DataBackup.sessionJson(x); o["id"] = x.id; return o
        }
        return ["sessions": recent, "settings": DataBackup.settingsJson(s.goal), "lang": s.local.language,
                "onBreak": s.profile.onBreak, "sent": now]
    }

    /// The watch keeps what the iPhone sent as its own copy.
    static func apply(_ ctx: [String: Any], to data: WorkLogData) {
        if let arr = ctx["sessions"] as? [[String: Any]] {
            let list = arr.compactMap { o -> WorkSession? in
                guard let id = J.int64(o["id"]) else { return nil }
                let a = J.int64(o["in"]), b = J.int64(o["out"])
                if a == nil && b == nil { return nil }
                return WorkSession(id: id, checkIn: a, checkOut: b, note: o["note"] as? String, job: J.int(o["job"]) ?? 0)
            }
            data.work.replaceAll(list)
        }
        data.settings.edit { s in
            if let g = (ctx["settings"] as? [String: Any]).flatMap(DataBackup.parseSettings) { s.goal = g }
            if let l = ctx["lang"] as? String { s.local.language = l }
            s.profile.onBreak = J.bool(ctx["onBreak"], false)
        }
    }

    static func action(_ kind: String, at: Int64) -> [String: Any] { ["action": kind, "at": at] }

    /// The iPhone does what the watch asked, at the moment it was asked.
    @discardableResult
    static func perform(_ msg: [String: Any], on data: WorkLogData, now: Int64 = nowMs()) -> Bool {
        guard let kind = msg["action"] as? String else { return false }
        let at = min(J.int64(msg["at"]) ?? now, now)
        switch kind {
        case "in": if case .checkedIn = data.checkIn(at) { return true }
        case "out": if case .checkedOut = data.checkOut(at) { return true }
        case "break": if case .checkedOut = data.startBreak(at) { return true }
        default: break
        }
        return false
    }
}
