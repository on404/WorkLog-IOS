import Foundation

/// All entries in one JSON file, written atomically. Read once and kept in memory until the file changes
/// (the widgets and the app share the file through the app group).
public final class WorkStore {
    public let url: URL
    private let lock = NSLock()
    private var cache: [WorkSession]?
    private var stamp = ""

    public init(url: URL) { self.url = url }

    private func fileStamp() -> String {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path) else { return "none" }
        let m = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let s = (a[.size] as? NSNumber)?.intValue ?? 0
        return "\(m):\(s)"
    }

    public func all() -> [WorkSession] {
        lock.lock(); defer { lock.unlock() }
        let s = fileStamp()
        if let c = cache, s == stamp { return c }
        let list = load()
        cache = list
        stamp = fileStamp()
        return list
    }

    private func load() -> [WorkSession] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        guard let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            // never silently lose data: keep a copy of an unreadable file
            let copy = url.deletingLastPathComponent().appendingPathComponent("entries_unreadable.json")
            if !FileManager.default.fileExists(atPath: copy.path) { try? data.write(to: copy) }
            return []
        }
        return arr.compactMap { o in
            guard let id = J.int64(o["id"]) else { return nil }
            let cin = J.int64(o["in"]), cout = J.int64(o["out"])
            if cin == nil && cout == nil { return nil }
            return WorkSession(id: id, checkIn: cin, checkOut: cout, note: o["note"] as? String, job: J.int(o["job"]) ?? 0)
        }.sorted { $0.time < $1.time }
    }

    private func write(_ list: [WorkSession]) {
        let sorted = list.sorted { $0.time < $1.time }
        let arr: [[String: Any]] = sorted.map { s in
            var o = DataBackup.sessionJson(s)
            o["id"] = s.id
            return o
        }
        if let data = try? JSONSerialization.data(withJSONObject: arr) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
        cache = sorted
        stamp = fileStamp()
    }

    private func mutate<T>(_ f: (inout [WorkSession]) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        if fileStamp() != stamp || cache == nil { cache = load(); stamp = fileStamp() }
        var list = cache ?? []
        let r = f(&list)
        write(list)
        return r
    }

    private static func nextId(_ list: [WorkSession]) -> Int64 { (list.map { $0.id }.max() ?? 0) + 1 }

    public func activeSession(_ now: Int64 = nowMs()) -> WorkSession? { all().activeSession(now) }

    /// Check in now, for a job. Nil if already checked in.
    @discardableResult
    public func checkIn(_ now: Int64 = nowMs(), job: Int = 0) -> WorkSession? {
        mutate { list in
            if list.activeSession(now) != nil { return nil }
            let s = WorkSession(id: WorkStore.nextId(list), checkIn: now, checkOut: nil, job: job)
            list.append(s)
            return s
        }
    }

    /// Closes the current session. Nil if not checked in.
    @discardableResult
    public func checkOut(_ now: Int64 = nowMs()) -> WorkSession? {
        mutate { list in
            guard let open = list.activeSession(now), let i = list.firstIndex(where: { $0.id == open.id }) else { return nil }
            list[i].checkOut = max(now, (open.checkIn ?? now) + 1)
            return list[i]
        }
    }

    /// New (id 0) gets the next id; an existing id is replaced (or put back, for undo).
    @discardableResult
    public func put(_ s: WorkSession) -> WorkSession {
        mutate { list in
            var saved = s
            if saved.id == 0 { saved.id = WorkStore.nextId(list) }
            list.removeAll { $0.id == saved.id }
            list.append(saved)
            return saved
        }
    }

    public func update(_ s: WorkSession) { mutate { list in if let i = list.firstIndex(where: { $0.id == s.id }) { list[i] = s } } }

    public func delete(_ id: Int64) { mutate { list in list.removeAll { $0.id == id } } }

    /// Adds a check-in only; joined with a later check-out-only entry of the same day. True when joined.
    @discardableResult
    public func addCheckInOnly(_ time: Int64, job: Int = 0) -> Bool {
        mutate { list in
            let day = LocalDate(ms: time)
            if let p = list.filter({ $0.hasOnlyCheckOut && LocalDate(ms: $0.checkOut!) == day && $0.checkOut! > time })
                .min(by: { $0.checkOut! < $1.checkOut! }), let i = list.firstIndex(where: { $0.id == p.id }) {
                list[i].checkIn = time
                return true
            }
            list.append(WorkSession(id: WorkStore.nextId(list), checkIn: time, checkOut: nil, job: job))
            return false
        }
    }

    /// Adds a check-out only; joined with a check-in-only entry up to 24 hours before. True when joined.
    @discardableResult
    public func addCheckOutOnly(_ time: Int64, job: Int = 0) -> Bool {
        mutate { list in
            if let p = list.filter({ $0.hasOnlyCheckIn && time - $0.checkIn! > 0 && time - $0.checkIn! < activeWindowMs })
                .max(by: { $0.checkIn! < $1.checkIn! }), let i = list.firstIndex(where: { $0.id == p.id }) {
                list[i].checkOut = time
                return true
            }
            list.append(WorkSession(id: WorkStore.nextId(list), checkIn: nil, checkOut: time, job: job))
            return false
        }
    }

    /// Replaces every entry (restore). Ids are given again in order.
    public func replaceAll(_ newList: [WorkSession]) {
        mutate { list in
            list = newList.sorted { $0.time < $1.time }.enumerated().map { i, s in var x = s; x.id = Int64(i + 1); return x }
        }
    }

    /// Adds entries that are not already there (same check-in and check-out). Returns how many were added.
    @discardableResult
    public func merge(_ more: [WorkSession]) -> Int {
        mutate { list in
            struct Key: Hashable { let a: Int64?; let b: Int64? }
            var known = Set(list.map { Key(a: $0.checkIn, b: $0.checkOut) })
            var id = WorkStore.nextId(list)
            var added = 0
            for s in more where known.insert(Key(a: s.checkIn, b: s.checkOut)).inserted {
                var x = s; x.id = id; id += 1
                list.append(x); added += 1
            }
            return added
        }
    }

    public func sessions(in month: YearMonth) -> [WorkSession] { all().sessions(in: month) }
}

/// The app's settings beyond the backup: this phone's own choices and small state.
public struct LocalState: Equatable, Sendable {
    /// "" follows the phone, "en" or "he".
    public var language = ""
    public var autoEnabled = false
    public var workplaces: [Workplace] = []
    /// Spot ids ("w1_0") the phone is inside right now.
    public var autoInside: Set<String> = []
    /// The last automatic action, for Undo and the "between buildings" resume.
    public var autoLastAt: Int64 = 0
    public var autoUndoId: Int64 = -1
    public var autoUndoKind = ""
    /// The day the goal notification was shown ("" = none).
    public var goalNotifiedDay = ""
    /// Months whose report was exported ("2026-11").
    public var exportedMonths: [String] = []
    public var notificationsAsked = false
    public var lastAutoBackup: Int64 = 0
    public var autoBackup = false
    /// Snoozed "forgot to check out" reminder: remind at this time for this session.
    public var reminderAt: Int64 = 0
    public var reminderFor: Int64 = 0
    public init() {}
}

/// Settings, profile and local state in one JSON file (the same settings/profile JSON as a backup).
public final class SettingsStore {
    public let url: URL
    private let lock = NSLock()
    public init(url: URL) { self.url = url }

    public struct Snapshot: Equatable {
        public var goal = GoalSettings()
        public var profile = Profile()
        public var local = LocalState()
        public init() {}
    }

    public func load() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        return read()
    }

    private func read() -> Snapshot {
        var s = Snapshot()
        guard let data = try? Data(contentsOf: url),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return s }
        if let g = (o["settings"] as? [String: Any]).flatMap(DataBackup.parseSettings) { s.goal = g }
        if let p = o["profile"] as? [String: Any] {
            s.profile = DataBackup.parseProfile(p)
            s.profile.currentJob = J.int(p["currentJob"]) ?? 0
            if s.profile.currentJob != 0 && !s.profile.jobs.contains(where: { $0.id == s.profile.currentJob }) { s.profile.currentJob = 0 }
            s.profile.onBreak = J.bool(p["onBreak"], false)
            s.profile.smartReminders = J.bool(p["smartReminders"], false)
            s.profile.appLock = J.bool(p["appLock"], false)
            s.profile.tipsSeen = J.bool(p["tipsSeen"], false)
        }
        if let l = o["local"] as? [String: Any] {
            var x = LocalState()
            let lang = l["language"] as? String ?? ""
            x.language = ["en", "he"].contains(lang) ? lang : ""
            x.autoEnabled = J.bool(l["autoEnabled"], false)
            x.workplaces = (l["workplaces"] as? [[String: Any]] ?? []).compactMap { w in
                guard let id = J.int(w["id"]) else { return nil }
                let spots = (w["spots"] as? [[String: Any]] ?? []).compactMap { sp -> Workplace.Spot? in
                    guard let lat = J.double(sp["lat"]), let lng = J.double(sp["lng"]), Workplace.validLatLng(lat, lng) else { return nil }
                    return Workplace.Spot(lat: lat, lng: lng)
                }
                return Workplace(id: id, name: String((w["name"] as? String ?? "").prefix(40)), spots: Array(spots.prefix(Workplace.maxRegions)),
                                 radius: min(max(J.int(w["radius"]) ?? 200, Workplace.minRadius), Workplace.maxRadius),
                                 job: J.int(w["job"]) ?? 0)
            }
            x.autoInside = Set(l["autoInside"] as? [String] ?? [])
            x.autoLastAt = J.int64(l["autoLastAt"]) ?? 0
            x.autoUndoId = J.int64(l["autoUndoId"]) ?? -1
            x.autoUndoKind = l["autoUndoKind"] as? String ?? ""
            x.goalNotifiedDay = l["goalNotifiedDay"] as? String ?? ""
            x.exportedMonths = l["exportedMonths"] as? [String] ?? []
            x.notificationsAsked = J.bool(l["notificationsAsked"], false)
            x.lastAutoBackup = J.int64(l["lastAutoBackup"]) ?? 0
            x.autoBackup = J.bool(l["autoBackup"], false)
            x.reminderAt = J.int64(l["reminderAt"]) ?? 0
            x.reminderFor = J.int64(l["reminderFor"]) ?? 0
            s.local = x
        }
        return s
    }

    public func save(_ s: Snapshot) {
        lock.lock(); defer { lock.unlock() }
        write(s)
    }

    private func write(_ s: Snapshot) {
        var p = DataBackup.profileJson(s.profile)
        p["currentJob"] = s.profile.currentJob
        p["onBreak"] = s.profile.onBreak
        p["smartReminders"] = s.profile.smartReminders
        p["appLock"] = s.profile.appLock
        p["tipsSeen"] = s.profile.tipsSeen
        let l = s.local
        let local: [String: Any] = [
            "language": l.language, "autoEnabled": l.autoEnabled,
            "workplaces": l.workplaces.map { w in
                ["id": w.id, "name": w.name, "radius": w.radius, "job": w.job,
                 "spots": w.spots.map { ["lat": $0.lat, "lng": $0.lng] }] as [String: Any]
            },
            "autoInside": Array(l.autoInside).sorted(), "autoLastAt": l.autoLastAt, "autoUndoId": l.autoUndoId,
            "autoUndoKind": l.autoUndoKind, "goalNotifiedDay": l.goalNotifiedDay,
            "exportedMonths": Array(l.exportedMonths.suffix(6)), "notificationsAsked": l.notificationsAsked,
            "lastAutoBackup": l.lastAutoBackup, "autoBackup": l.autoBackup,
            "reminderAt": l.reminderAt, "reminderFor": l.reminderFor
        ]
        var goal = s.goal
        // keep two years back: older marks change nothing shown
        let oldest = LocalDate.today().minusYears(2)
        goal.daysOff = goal.daysOff.filter { $0.key >= oldest }
        let root: [String: Any] = ["settings": DataBackup.settingsJson(goal), "profile": p, "local": local]
        if let data = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Read, change and save in one step.
    @discardableResult
    public func edit(_ f: (inout Snapshot) -> Void) -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        var s = read()
        f(&s)
        write(s)
        return s
    }
}

/// Payslip numbers and tax-year answers, in one JSON file (pictures live next to it).
public final class PayslipStore {
    public let url: URL
    public init(url: URL) { self.url = url }
    public var folder: URL { url.deletingLastPathComponent().appendingPathComponent("payslips", isDirectory: true) }

    public func load() -> PayslipData {
        guard let data = try? Data(contentsOf: url),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return PayslipData() }
        return PayslipData.parse(o)
    }

    public func save(_ d: PayslipData) {
        guard let data = try? JSONSerialization.data(withJSONObject: d.toJson(), options: [.sortedKeys]) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    @discardableResult
    public func put(_ p: Payslip) -> Payslip {
        var d = load()
        var saved = p
        if saved.id == 0 { saved.id = (d.slips.map { $0.id }.max() ?? 0) + 1 }
        d.slips.removeAll { $0.id == saved.id }
        d.slips.append(saved)
        save(d)
        return saved
    }

    public func remove(_ id: Int64) {
        var d = load()
        if let f = d.slips.first(where: { $0.id == id })?.file, !f.isEmpty {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(f))
        }
        d.slips.removeAll { $0.id == id }
        save(d)
    }

    public func putYear(_ y: TaxYear) { var d = load(); d.years[y.year] = y; save(d) }

    /// Restore: replace everything, or add the months not already there.
    public func apply(_ b: PayslipData, replace: Bool) {
        if replace {
            save(PayslipData(slips: b.slips.map { var x = $0; x.file = ""; return x }, years: b.years))
            return
        }
        var d = load()
        struct K: Hashable { let y: Int; let m: Int; let e: String }
        let have = Set(d.slips.map { K(y: $0.year, m: $0.month, e: $0.employer.trimmingCharacters(in: .whitespaces).lowercased()) })
        var id = (d.slips.map { $0.id }.max() ?? 0) + 1
        for s in b.slips where !have.contains(K(y: s.year, m: s.month, e: s.employer.trimmingCharacters(in: .whitespaces).lowercased())) {
            var x = s; x.id = id; x.file = ""; id += 1
            d.slips.append(x)
        }
        for (y, v) in b.years where d.years[y] == nil { d.years[y] = v }
        save(d)
    }
}
