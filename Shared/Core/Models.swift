import Foundation

/// A check-in older than this without a check-out is a "missing check-out", not "at work".
public let activeWindowMs: Int64 = 24 * 60 * 60 * 1000
public let hourMs: Int64 = 3_600_000

/// One work entry. Normally it has both times, but either one may be missing. At least one is always set.
public struct WorkSession: Hashable, Identifiable, Sendable {
    public var id: Int64
    public var checkIn: Int64?
    public var checkOut: Int64?
    /// Optional note (in the app and in Excel/CSV, never in the PDF).
    public var note: String?
    /// Which job this time belongs to (0 = the main job).
    public var job: Int

    public init(id: Int64, checkIn: Int64?, checkOut: Int64?, note: String? = nil, job: Int = 0) {
        self.id = id; self.checkIn = checkIn; self.checkOut = checkOut; self.note = note; self.job = job
    }

    /// The moment that places this entry on a day: check-in, or check-out if there is no check-in.
    public var time: Int64 { checkIn ?? checkOut ?? 0 }
    public var day: LocalDate { LocalDate(ms: time) }
    public var isComplete: Bool { checkIn != nil && checkOut != nil }
    public var hasOnlyCheckIn: Bool { checkIn != nil && checkOut == nil }
    public var hasOnlyCheckOut: Bool { checkIn == nil && checkOut != nil }

    /// Worked time: the full span if complete, the running time if checked in, else 0.
    public func duration(_ now: Int64 = nowMs()) -> Int64 {
        if let a = checkIn, let b = checkOut { return b - a }
        if let a = checkIn { return now - a }
        return 0
    }

    /// True while at work: check-in only, started within the last 24 hours.
    public func isActive(_ now: Int64 = nowMs()) -> Bool {
        guard let a = checkIn, checkOut == nil else { return false }
        let d = now - a
        return d >= 0 && d < activeWindowMs
    }
}

public struct MonthSummary: Equatable, Sendable {
    public let workDays: Int
    public let totalMillis: Int64
    public let incomplete: Int
}

public extension Array where Element == WorkSession {
    /// Work days = distinct dates with a complete entry. Total = sum of complete entries.
    func summarize() -> MonthSummary {
        let done = filter { $0.isComplete }
        return MonthSummary(workDays: Set(done.map { $0.day }).count,
                            totalMillis: done.reduce(0) { $0 + $1.duration() },
                            incomplete: filter { !$0.isComplete }.count)
    }

    func activeSession(_ now: Int64 = nowMs()) -> WorkSession? {
        filter { $0.isActive(now) }.max { $0.time < $1.time }
    }

    func sessions(in month: YearMonth) -> [WorkSession] { filter { $0.day.yearMonth == month } }

    /// Entries that overlap [s] in time (an open one runs until now).
    func overlapping(_ s: WorkSession, now: Int64 = nowMs()) -> [WorkSession] {
        guard let a = s.checkIn else { return [] }
        let b = s.checkOut ?? now
        return filter { o in
            if o.id == s.id { return false }
            guard let c = o.checkIn else { return false }
            let d: Int64
            if let out = o.checkOut { d = out } else if o.isActive(now) { d = now } else { return false }
            return a < d && c < b
        }
    }
}

/// Why a work day needs no work.
public enum DayOff: String, CaseIterable, Sendable {
    case vacation = "V", sick = "S", holiday = "H"

    /// "2026-12-24:V;2026-12-25:H"
    public static func encode(_ map: [LocalDate: DayOff]) -> String {
        map.keys.sorted().map { "\($0):\(map[$0]!.rawValue)" }.joined(separator: ";")
    }

    public static func decode(_ s: String) -> [LocalDate: DayOff] {
        var out: [LocalDate: DayOff] = [:]
        for item in s.split(separator: ";") {
            let p = item.split(separator: ":")
            guard p.count == 2, let d = LocalDate.parse(String(p[0])), let k = DayOff(rawValue: String(p[1])) else { continue }
            out[d] = k
        }
        return out
    }
}

/// A job (or project) the time is for. Job 0 always exists.
public struct Job: Hashable, Identifiable, Sendable {
    public var id: Int
    public var name: String
    public var hourlyRate: Double
    public init(id: Int, name: String, hourlyRate: Double = 0) { self.id = id; self.name = name; self.hourlyRate = hourlyRate }
}

/// The weekly goal. Work days are the first [workDaysPerWeek] days from [weekStart].
public struct GoalSettings: Equatable, Sendable {
    public var weeklyTargetMinutes: Int = 42 * 60
    public var workDaysPerWeek: Int = 5
    /// 1 = Monday … 7 = Sunday.
    public var weekStart: Int = GoalSettings.defaultWeekStart()
    public var notifications: Bool = true
    /// Live Activity (timer on the Lock Screen) while checked in.
    public var ongoingNotification: Bool = true
    /// Remind me to check out after this many hours at work (0 = never).
    public var reminderHours: Int = 10
    public var daysOff: [LocalDate: DayOff] = [:]
    public var israeliHolidays: Bool = GoalSettings.isIsraeli()

    public init() {}

    public func isOff(_ date: LocalDate) -> Bool {
        daysOff[date] != nil || (israeliHolidays && IsraeliHolidays.isHoliday(date))
    }

    public func offKind(_ date: LocalDate) -> DayOff? {
        daysOff[date] ?? (israeliHolidays && IsraeliHolidays.isHoliday(date) ? .holiday : nil)
    }

    public var weeklyTargetMillis: Int64 { Int64(weeklyTargetMinutes) * 60_000 }
    /// e.g. Sunday + 5 days -> Sun..Thu
    public var workDays: [Int] { (0..<workDaysPerWeek).map { LocalDate.floorMod(weekStart - 1 + $0, 7) + 1 } }
    /// One work day's share of the weekly goal, e.g. 42h / 5 = 8h 24m.
    public var dailyShareMillis: Int64 { weeklyTargetMillis / Int64(max(1, workDaysPerWeek)) }

    /// Israel works Sunday–Thursday; most other places Monday–Friday.
    public static func defaultWeekStart(_ locale: Locale = .current) -> Int { isIsraeli(locale) ? 7 : 1 }

    public static func isIsraeli(_ locale: Locale = .current) -> Bool {
        let id = locale.identifier.lowercased()
        return id.hasPrefix("he") || id.hasPrefix("iw") || id.hasSuffix("_il") || id.contains("-il")
    }
}

/// Everything that isn't part of the work-week goal.
public struct Profile: Equatable, Sendable {
    public var name = ""
    public var employer = ""
    /// "Week total" lines in the PDF report (hours only).
    public var weeklyTotals = false
    public var hourlyRate: Double = 0
    public var jobs: [Job] = []
    public var currentJob = 0
    public var tipsSeen = false
    /// Checked out for a break (shows "End break").
    public var onBreak = false
    // pay rules (Israel defaults; all editable)
    public var jobScope = 100
    public var fullWeekHours: Double = 42
    public var dayLimitHours: Double = 8.6
    /// The weekly rest day (1 = Monday … 7 = Sunday).
    public var restDay = 6
    public var travelFare: Double = 0
    // leave
    public var vacationPerYear: Double = 0
    public var sickPerMonth: Double = 1.5
    public var leaveFrom = ""
    public var vacationStart: Double = 0
    public var sickStart: Double = 0
    public var smartReminders = false
    public var appLock = false
    // monthly salary
    public var monthly = false
    public var monthlySalary: Double = 0
    public var globalOvertime: Double = 0
    // evening and night pay (from the contract; the law adds none)
    /// Evening / night rates are a % of the regular hour (true) or an amount per hour (false).
    public var shiftPercent = true
    /// The evening hours, in minutes from midnight (16:00–22:00).
    public var eveningFrom = 16 * 60
    public var eveningTo = 22 * 60
    /// The evening rate (% or per hour); 0 = none.
    public var eveningRate: Double = 0
    /// The night hours (22:00–06:00).
    public var nightFrom = 22 * 60
    public var nightTo = 6 * 60
    /// The night rate (% or per hour); 0 = none.
    public var nightRate: Double = 0

    public init() {}

    public var hasShiftRates: Bool { eveningRate > 0 || nightRate > 0 }

    /// Full-time hours in a month: 42 h a week → 182.
    public var fullMonthHours: Double { fullWeekHours * 52.0 / 12.0 }
    /// One regular hour: the hourly rate, or the salary ÷ the month's hours at this job scope.
    public var hourValue: Double {
        if monthly {
            return monthlySalary > 0 ? monthlySalary / (fullMonthHours * Double(min(max(jobScope, 1), 100)) / 100.0) : 0
        }
        return hourlyRate
    }
    public var hasPay: Bool { (monthly ? monthlySalary > 0 : hourlyRate > 0) || jobs.contains { $0.hourlyRate > 0 } }
    public func jobName(_ id: Int, main: String) -> String { id == 0 ? main : (jobs.first { $0.id == id }?.name ?? main) }
    public func rateOf(_ id: Int) -> Double { id == 0 ? hourValue : (jobs.first { $0.id == id }?.hourlyRate ?? hourValue) }
    public var hasJobs: Bool { !jobs.isEmpty }
}

/// Earnings for entries, by each entry's job rate.
public func earnings(_ sessions: [WorkSession], _ profile: Profile, now: Int64 = nowMs()) -> Double {
    sessions.filter { $0.isComplete || $0.isActive(now) }
        .reduce(0.0) { $0 + Double($1.duration(now)) / Double(hourMs) * profile.rateOf($1.job) }
}

/// A workplace for automatic check-in: one or more spots (circles of the same size).
public struct Workplace: Hashable, Identifiable, Sendable {
    public struct Spot: Hashable, Sendable {
        public var lat: Double
        public var lng: Double
        public init(lat: Double, lng: Double) { self.lat = lat; self.lng = lng }
    }
    public var id: Int
    public var name: String
    public var spots: [Spot]
    public var radius: Int = 200
    public var job: Int = 0
    public init(id: Int, name: String, spots: [Spot], radius: Int = 200, job: Int = 0) {
        self.id = id; self.name = name; self.spots = spots; self.radius = radius; self.job = job
    }

    public static let maxPlaces = 10
    public static let maxSpots = 10
    /// iOS watches at most 20 regions per app.
    public static let maxRegions = 20
    public static let minRadius = 100
    public static let maxRadius = 1000

    public static func validLatLng(_ lat: Double, _ lng: Double) -> Bool {
        (-90...90).contains(lat) && (-180...180).contains(lng) && !(lat == 0 && lng == 0)
    }

    /// The spots the iPhone really watches: the first [maxRegions] of all workplaces, with their region ids ("w1_0").
    public static func watched(_ places: [Workplace]) -> [(id: String, spot: Spot, radius: Int)] {
        Array(places.flatMap { w in w.spots.enumerated().map { (id: "w\(w.id)_\($0.offset)", spot: $0.element, radius: w.radius) } }
            .prefix(maxRegions))
    }

    /// "32.0853, 34.7818" or a maps link with coordinates in it.
    public static func parseCoordinates(_ text: String) -> Spot? {
        let pattern = "(-?\\d{1,2}\\.\\d+)\\s*,\\s*(-?\\d{1,3}\\.\\d+)"
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r1 = Range(m.range(at: 1), in: text), let r2 = Range(m.range(at: 2), in: text),
              let lat = Double(text[r1]), let lng = Double(text[r2]), validLatLng(lat, lng) else { return nil }
        return Spot(lat: lat, lng: lng)
    }
}
