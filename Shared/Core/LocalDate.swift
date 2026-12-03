import Foundation

/// A calendar day without a time, like java.time.LocalDate. Stored as days since 1970-01-01.
public struct LocalDate: Hashable, Comparable, CustomStringConvertible, Sendable {
    public let epochDay: Int

    public init(epochDay: Int) { self.epochDay = epochDay }

    public init(_ year: Int, _ month: Int, _ day: Int) {
        epochDay = LocalDate.daysFromCivil(year, month, day)
    }

    /// The day of a moment, in the phone's time zone.
    public init(ms: Int64, calendar: Calendar = WLCalendar.current) {
        let c = calendar.dateComponents([.year, .month, .day], from: Date(ms: ms))
        self.init(c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    public static func today(_ now: Date = Date()) -> LocalDate { LocalDate(ms: now.ms) }

    public var year: Int { LocalDate.civilFromDays(epochDay).0 }
    public var month: Int { LocalDate.civilFromDays(epochDay).1 }
    public var day: Int { LocalDate.civilFromDays(epochDay).2 }

    /// 1 = Monday … 7 = Sunday (ISO, like java.time.DayOfWeek).
    public var dayOfWeek: Int { LocalDate.floorMod(epochDay + 3, 7) + 1 }

    public func plusDays(_ n: Int) -> LocalDate { LocalDate(epochDay: epochDay + n) }
    public func minusDays(_ n: Int) -> LocalDate { LocalDate(epochDay: epochDay - n) }

    public var yearMonth: YearMonth { let c = LocalDate.civilFromDays(epochDay); return YearMonth(c.0, c.1) }
    public var lengthOfMonth: Int { yearMonth.lengthOfMonth }
    public var firstOfMonth: LocalDate { LocalDate(year, month, 1) }
    public var lastOfMonth: LocalDate { LocalDate(year, month, lengthOfMonth) }

    /// The last [weekday] on or before this day (1 = Monday … 7 = Sunday).
    public func previousOrSame(_ weekday: Int) -> LocalDate { minusDays(LocalDate.floorMod(dayOfWeek - weekday, 7)) }
    /// The next [weekday] on or after this day.
    public func nextOrSame(_ weekday: Int) -> LocalDate { plusDays(LocalDate.floorMod(weekday - dayOfWeek, 7)) }

    public func minusYears(_ n: Int) -> LocalDate {
        let y = year - n, m = month
        return LocalDate(y, m, min(day, YearMonth(y, m).lengthOfMonth))
    }

    /// The moment [hour]:[minute] on this day, in the phone's time zone.
    public func at(_ hour: Int, _ minute: Int, _ second: Int = 0, calendar: Calendar = WLCalendar.current) -> Int64 {
        var c = DateComponents()
        c.year = year; c.month = month; c.day = day; c.hour = hour; c.minute = minute; c.second = second
        return (calendar.date(from: c) ?? Date(timeIntervalSince1970: 0)).ms
    }

    public var startMs: Int64 { at(0, 0) }

    /// "2026-12-03"
    public var description: String { String(format: "%04d-%02d-%02d", year, month, day) }

    public static func parse(_ s: String) -> LocalDate? {
        let p = s.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 3, p[0].count == 4, p[1].count == 2, p[2].count == 2,
              let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]),
              (1...12).contains(m), d >= 1, d <= YearMonth(y, m).lengthOfMonth else { return nil }
        return LocalDate(y, m, d)
    }

    public static func < (a: LocalDate, b: LocalDate) -> Bool { a.epochDay < b.epochDay }

    public static func floorMod(_ a: Int, _ b: Int) -> Int { let r = a % b; return r < 0 ? r + b : r }
    public static func floorDiv(_ a: Int, _ b: Int) -> Int { Int((Double(a) / Double(b)).rounded(.down)) }

    // Howard Hinnant's civil calendar algorithms.
    static func daysFromCivil(_ y0: Int, _ m: Int, _ d: Int) -> Int {
        let y = m <= 2 ? y0 - 1 : y0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (m + 9) % 12
        let doy = (153 * mp + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }

    static func civilFromDays(_ z0: Int) -> (Int, Int, Int) {
        let z = z0 + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (m <= 2 ? y + 1 : y, m, d)
    }
}

/// A month of a year, like java.time.YearMonth.
public struct YearMonth: Hashable, Comparable, CustomStringConvertible, Sendable {
    public let year: Int
    public let month: Int

    public init(_ year: Int, _ month: Int) { self.year = year; self.month = month }

    public static func now(_ now: Date = Date()) -> YearMonth { LocalDate.today(now).yearMonth }

    public var lengthOfMonth: Int {
        switch month {
        case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    public func atDay(_ d: Int) -> LocalDate { LocalDate(year, month, d) }
    public var atEndOfMonth: LocalDate { LocalDate(year, month, lengthOfMonth) }

    public func plusMonths(_ n: Int) -> YearMonth {
        let total = year * 12 + (month - 1) + n
        return YearMonth(LocalDate.floorDiv(total, 12), LocalDate.floorMod(total, 12) + 1)
    }

    public var days: [LocalDate] { (1...lengthOfMonth).map { atDay($0) } }

    /// "2026-12"
    public var description: String { String(format: "%04d-%02d", year, month) }

    public static func < (a: YearMonth, b: YearMonth) -> Bool { (a.year, a.month) < (b.year, b.month) }
}

/// The calendar used for all day math (Gregorian, the phone's time zone).
public enum WLCalendar {
    public static var timeZone: TimeZone = .current
    public static var current: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        return c
    }
}

public extension Date {
    init(ms: Int64) { self.init(timeIntervalSince1970: Double(ms) / 1000.0) }
    var ms: Int64 { Int64((timeIntervalSince1970 * 1000.0).rounded(.down)) }
}

public func nowMs() -> Int64 { Date().ms }

/// Hours and minutes of a moment in the phone's time zone.
public func hourMinute(_ ms: Int64) -> (Int, Int) {
    let c = WLCalendar.current.dateComponents([.hour, .minute], from: Date(ms: ms))
    return (c.hour ?? 0, c.minute ?? 0)
}
