import Foundation

/// The backup file, the same JSON as the Android app writes, so a backup moves between phones.
/// Restoring checks every value; anything that doesn't make sense is skipped, never trusted.
public enum DataBackup {
    public static let format = "worklog-backup"
    public static let version = 1
    public static let maxBytes = 10 * 1024 * 1024
    static let maxEntries = 200_000
    static let maxSpanMs: Int64 = 72 * 60 * 60 * 1000
    static var earliest: Int64 { LocalDate(2000, 1, 1).startMs }

    public static func fileName(_ today: LocalDate = .today()) -> String { "worklog-backup-\(today).json" }

    public struct Contents {
        public var sessions: [WorkSession]
        public var settings: GoalSettings?
        public var skipped: Int
        public var profile: Profile?
        public var payslips: PayslipData?
        /// The auto check-in workplaces (nil: the backup is from a version without them).
        public var workplaces: [Workplace]? = nil
    }

    /// Why a file could not be read: a string key shown to the user.
    public struct BadBackup: Error, Equatable { public let reason: String }

    static let weekDays = ["MONDAY", "TUESDAY", "WEDNESDAY", "THURSDAY", "FRIDAY", "SATURDAY", "SUNDAY"]
    public static func dayName(_ d: Int) -> String { weekDays[min(max(d, 1), 7) - 1] }
    public static func dayNumber(_ s: String) -> Int? { weekDays.firstIndex(of: s).map { $0 + 1 } }

    public static func sessionJson(_ s: WorkSession) -> [String: Any] {
        var o: [String: Any] = [:]
        if let i = s.checkIn { o["in"] = i }
        if let x = s.checkOut { o["out"] = x }
        if let n = s.note, !n.trimmingCharacters(in: .whitespaces).isEmpty { o["note"] = n }
        if s.job != 0 { o["job"] = s.job }
        return o
    }

    public static func settingsJson(_ s: GoalSettings) -> [String: Any] {
        ["weeklyMinutes": s.weeklyTargetMinutes, "workDays": s.workDaysPerWeek, "weekStart": dayName(s.weekStart),
         "goalNotification": s.notifications, "timerNotification": s.ongoingNotification,
         "reminderHours": s.reminderHours, "daysOff": DayOff.encode(s.daysOff), "israeliHolidays": s.israeliHolidays]
    }

    public static func profileJson(_ p: Profile) -> [String: Any] {
        ["name": p.name, "employer": p.employer, "hourlyRate": p.hourlyRate, "weeklyTotals": p.weeklyTotals,
         "jobs": p.jobs.map { ["id": $0.id, "name": $0.name, "rate": $0.hourlyRate] as [String: Any] },
         "jobScope": p.jobScope, "fullWeekHours": p.fullWeekHours, "dayLimitHours": p.dayLimitHours,
         "restDay": p.restDay, "travelFare": p.travelFare, "vacationPerYear": p.vacationPerYear,
         "sickPerMonth": p.sickPerMonth, "leaveFrom": p.leaveFrom, "vacationStart": p.vacationStart,
         "sickStart": p.sickStart, "monthly": p.monthly, "monthlySalary": p.monthlySalary,
         "globalOvertime": p.globalOvertime, "shiftPercent": p.shiftPercent,
         "eveningFrom": p.eveningFrom, "eveningTo": p.eveningTo, "eveningRate": p.eveningRate,
         "nightFrom": p.nightFrom, "nightTo": p.nightTo, "nightRate": p.nightRate]
    }

    public static func toJson(_ sessions: [WorkSession], _ settings: GoalSettings, _ profile: Profile?,
                              _ pay: PayslipData?, workplaces: [Workplace]? = nil, now: Int64 = nowMs()) -> Data {
        var root: [String: Any] = [
            "format": format, "version": version, "exported": now,
            "settings": settingsJson(settings),
            "sessions": sessions.sorted { $0.time < $1.time }.map(sessionJson)
        ]
        if let p = profile { root["profile"] = profileJson(p) }
        if let pay = pay { root["pay"] = pay.toJson() }
        if let w = workplaces { root["workplaces"] = placesJson(w) }
        return (try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    /// Workplaces, the same way in the settings file and in a backup.
    public static func placesJson(_ list: [Workplace]) -> [[String: Any]] {
        list.map { w in
            ["id": w.id, "name": w.name, "radius": w.radius, "job": w.job,
             "spots": w.spots.map { ["lat": $0.lat, "lng": $0.lng] }] as [String: Any]
        }
    }

    public static func parsePlaces(_ a: [Any]) -> [Workplace] {
        var ids = Set<Int>()
        return a.prefix(Workplace.maxPlaces).compactMap { item -> Workplace? in
            guard let w = item as? [String: Any], let id = J.int(w["id"]), id > 0, ids.insert(id).inserted else { return nil }
            let spots = (w["spots"] as? [Any] ?? []).prefix(Workplace.maxSpots).compactMap { x -> Workplace.Spot? in
                guard let sp = x as? [String: Any], let lat = J.double(sp["lat"]), let lng = J.double(sp["lng"]),
                      Workplace.validLatLng(lat, lng) else { return nil }
                return Workplace.Spot(lat: lat, lng: lng)
            }
            let job = J.int(w["job"]) ?? 0
            return Workplace(id: id, name: String((w["name"] as? String ?? "").prefix(40)), spots: spots,
                             radius: min(max(J.int(w["radius"]) ?? 200, Workplace.minRadius), Workplace.maxRadius),
                             job: (0...1000).contains(job) ? job : 0)
        }
    }

    /// A real backup nests 4 levels deep; a hostile file nested thousands deep would crash a parser.
    static func tooDeep(_ data: Data, limit: Int = 16) -> Bool {
        var depth = 0, inString = false, escaped = false
        for b in data {
            if inString {
                if escaped { escaped = false } else if b == 0x5C { escaped = true } else if b == 0x22 { inString = false }
                continue
            }
            switch b {
            case 0x22: inString = true
            case 0x7B, 0x5B: depth += 1; if depth > limit { return true }
            case 0x7D, 0x5D: depth -= 1
            default: break
            }
        }
        return false
    }

    public static func parse(_ data: Data, now: Int64 = nowMs()) throws -> Contents {
        if data.count > maxBytes { throw BadBackup(reason: "backup_err_too_big") }
        if tooDeep(data) { throw BadBackup(reason: "backup_err_not_backup") }
        guard let any = try? JSONSerialization.jsonObject(with: data), let root = any as? [String: Any] else {
            throw BadBackup(reason: "backup_err_not_backup")
        }
        guard root["format"] as? String == format else { throw BadBackup(reason: "backup_err_not_backup") }
        if (J.int(root["version"]) ?? 0) > version { throw BadBackup(reason: "backup_err_newer") }
        guard let arr = root["sessions"] as? [Any] else { throw BadBackup(reason: "backup_err_not_backup") }
        if arr.count > maxEntries { throw BadBackup(reason: "backup_err_too_big") }

        let latest = now + 24 * 60 * 60 * 1000
        let first = earliest
        var skipped = 0
        var sessions: [WorkSession] = []
        sessions.reserveCapacity(arr.count)
        for (i, item) in arr.enumerated() {
            guard let o = item as? [String: Any] else { skipped += 1; continue }
            func time(_ key: String) -> Int64?? {
                guard let v = o[key], !(v is NSNull) else { return .some(nil) }
                guard let t = J.int64(v), t >= first, t <= latest else { return nil }
                return .some(t)
            }
            guard let cin = time("in"), let cout = time("out"), cin != nil || cout != nil else { skipped += 1; continue }
            if let a = cin, let b = cout, !(b > a && b - a <= maxSpanMs) { skipped += 1; continue }
            var note: String? = String((o["note"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(SessionLimits.maxNote))
            if note?.isEmpty == true { note = nil }
            var job = J.int(o["job"]) ?? 0
            if !(0...1000).contains(job) { job = 0 }
            sessions.append(WorkSession(id: Int64(i + 1), checkIn: cin, checkOut: cout, note: note, job: job))
        }
        return Contents(sessions: sessions,
                        settings: (root["settings"] as? [String: Any]).flatMap(parseSettings),
                        skipped: skipped,
                        profile: (root["profile"] as? [String: Any]).map(parseProfile),
                        payslips: (root["pay"] as? [String: Any]).map(PayslipData.parse),
                        workplaces: (root["workplaces"] as? [Any]).map(parsePlaces))
    }

    public static func parseSettings(_ o: [String: Any]) -> GoalSettings? {
        let minutes = J.int(o["weeklyMinutes"]) ?? -1
        let days = J.int(o["workDays"]) ?? -1
        guard (60...6000).contains(minutes), (1...7).contains(days) else { return nil }
        var s = GoalSettings()
        s.weeklyTargetMinutes = minutes
        s.workDaysPerWeek = days
        if let d = dayNumber(o["weekStart"] as? String ?? "") { s.weekStart = d }
        s.notifications = J.bool(o["goalNotification"], s.notifications)
        s.ongoingNotification = J.bool(o["timerNotification"], s.ongoingNotification)
        s.reminderHours = min(max(J.int(o["reminderHours"]) ?? s.reminderHours, 0), 20)
        s.daysOff = DayOff.decode(o["daysOff"] as? String ?? "")
        s.israeliHolidays = J.bool(o["israeliHolidays"], false)
        return s
    }

    public static func parseProfile(_ o: [String: Any]) -> Profile {
        var p = Profile()
        func num(_ key: String, _ def: Double, _ range: ClosedRange<Double>) -> Double {
            guard let v = J.double(o[key]), range.contains(v) else { return def }
            return v
        }
        p.name = String((o["name"] as? String ?? "").prefix(80))
        p.employer = String((o["employer"] as? String ?? "").prefix(80))
        p.hourlyRate = num("hourlyRate", 0, 0...100_000)
        p.weeklyTotals = J.bool(o["weeklyTotals"], false)
        p.jobs = (o["jobs"] as? [Any] ?? []).compactMap { item -> Job? in
            guard let j = item as? [String: Any], let id = J.int(j["id"]), (1...1000).contains(id) else { return nil }
            let rate = J.double(j["rate"]).flatMap { (0...100_000).contains($0) ? $0 : nil } ?? 0
            return Job(id: id, name: String((j["name"] as? String ?? "").prefix(40)), hourlyRate: rate)
        }.prefix(20).map { $0 }
        p.jobScope = min(max(J.int(o["jobScope"]) ?? 100, 1), 100)
        p.fullWeekHours = num("fullWeekHours", p.fullWeekHours, 1...80)
        p.dayLimitHours = num("dayLimitHours", p.dayLimitHours, 1...16)
        p.restDay = min(max(J.int(o["restDay"]) ?? p.restDay, 1), 7)
        p.travelFare = num("travelFare", 0, 0...1000)
        p.vacationPerYear = num("vacationPerYear", 0, 0...60)
        p.sickPerMonth = num("sickPerMonth", p.sickPerMonth, 0...5)
        let lf = o["leaveFrom"] as? String ?? ""
        p.leaveFrom = LocalDate.parse(lf) != nil ? lf : ""
        p.vacationStart = num("vacationStart", 0, -365...365)
        p.sickStart = num("sickStart", 0, -365...365)
        p.monthly = J.bool(o["monthly"], false)
        p.monthlySalary = num("monthlySalary", 0, 0...10_000_000)
        p.globalOvertime = num("globalOvertime", 0, 0...1_000_000)
        p.shiftPercent = J.bool(o["shiftPercent"], true)
        func minutes(_ key: String, _ def: Int) -> Int { min(max(J.int(o[key]) ?? def, 0), 1439) }
        p.eveningFrom = minutes("eveningFrom", p.eveningFrom)
        p.eveningTo = minutes("eveningTo", p.eveningTo)
        p.eveningRate = num("eveningRate", 0, 0...100_000)
        p.nightFrom = minutes("nightFrom", p.nightFrom)
        p.nightTo = minutes("nightTo", p.nightTo)
        p.nightRate = num("nightRate", 0, 0...100_000)
        return p
    }

    /// Copies the backup's profile into [current], keeping this phone's own choices (current job, lock…).
    public static func merged(_ current: Profile, with b: Profile) -> Profile {
        var p = current
        p.name = b.name; p.employer = b.employer; p.hourlyRate = b.hourlyRate; p.weeklyTotals = b.weeklyTotals
        p.jobs = b.jobs; p.jobScope = b.jobScope; p.fullWeekHours = b.fullWeekHours; p.dayLimitHours = b.dayLimitHours
        p.restDay = b.restDay; p.travelFare = b.travelFare; p.vacationPerYear = b.vacationPerYear
        p.sickPerMonth = b.sickPerMonth; p.leaveFrom = b.leaveFrom; p.vacationStart = b.vacationStart
        p.sickStart = b.sickStart; p.monthly = b.monthly; p.monthlySalary = b.monthlySalary; p.globalOvertime = b.globalOvertime
        p.shiftPercent = b.shiftPercent; p.eveningFrom = b.eveningFrom; p.eveningTo = b.eveningTo; p.eveningRate = b.eveningRate
        p.nightFrom = b.nightFrom; p.nightTo = b.nightTo; p.nightRate = b.nightRate
        if p.currentJob != 0 && !p.jobs.contains(where: { $0.id == p.currentJob }) { p.currentJob = 0 }
        return p
    }
}

public enum SessionLimits {
    public static let maxNote = 200
}
