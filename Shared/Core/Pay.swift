import Foundation

/// Hours and pay by Israeli rules (editable in Settings → Pay). App only: never in the report.
/// Same rules as the Android app: overtime past the day limit (the last work day is an hour shorter)
/// or past the full-time week; first 2 overtime hours 125%, then 150%; rest day and holidays 150%
/// (175% / 200% for their overtime); part-time "extra hours" up to full time are 100%.
/// Each entry counts on the day it started, but the rest-day / holiday rate goes by the clock: a Friday
/// night shift gets it from midnight, and a Saturday night shift until midnight.
public struct PayBreakdown: Equatable, Sendable {
    public var regularMs: Int64 = 0
    public var extraMs: Int64 = 0
    public var ot125Ms: Int64 = 0
    public var ot150Ms: Int64 = 0
    public var restMs: Int64 = 0
    public var rest175Ms: Int64 = 0
    public var rest200Ms: Int64 = 0
    public var pay: Double = 0
    public var workDays = 0
    public var actualScope: Int? = nil
    public var overtimeValue: Double = 0
    public var globalShortfall: Double = 0
    public var globalHours: Double = 0
    /// Hours in the evening / night windows (counted when that rate is set), and what the rates add.
    public var eveningMs: Int64 = 0
    public var nightMs: Int64 = 0
    public var shiftExtra: Double = 0
    /// Night shifts (2 hours or more between 22:00 and 06:00): a full day after 7 hours.
    public var nightShifts = 0

    public init() {}
    public var totalMs: Int64 { regularMs + ot125Ms + ot150Ms + restMs + rest175Ms + rest200Ms }
    public var overtimeMs: Int64 { ot125Ms + ot150Ms + rest175Ms + rest200Ms }
}

public enum PayCalc {
    /// A piece of work inside one calendar day (a shift is cut at midnight).
    private struct Part { let start: Int64; let date: LocalDate; let ms: Int64 }

    private final class Day {
        let date: LocalDate
        var ms: Int64 = 0
        var money: Double = 0
        var parts: [Part] = []
        var regular: Int64 = 0
        var ot125: Int64 = 0
        var ot150: Int64 = 0
        /// The same three for hours on the rest day or a holiday.
        var rest: Int64 = 0
        var rest175: Int64 = 0
        var rest200: Int64 = 0
        var lawNight: Int64 = 0
        var evening: Int64 = 0
        var night: Int64 = 0
        var shiftExtra: Double = 0
        init(_ d: LocalDate) { date = d }
    }

    public static func forMonth(_ sessions: [WorkSession], _ settings: GoalSettings, _ profile: Profile,
                                month: YearMonth, now: Int64 = nowMs(), job: Int? = nil) -> PayBreakdown {
        let all = hours(sessions, settings, profile, month, now, job)
        if !profile.monthly || (job != nil && job != 0) { return all }
        let main = hours(sessions, settings, profile, month, now, 0)
        let hv = profile.hourValue / Double(hourMs)
        let overtime = hv * (Double(main.ot125Ms) * 1.25 + Double(main.ot150Ms) * 1.5 + Double(main.restMs) * 1.5
                             + Double(main.rest175Ms) * 1.75 + Double(main.rest200Ms) * 2.0)
        let extra = hv * Double(main.extraMs)
        let otherJobs = all.pay - main.pay
        let global = profile.globalOvertime
        var r = all
        r.pay = profile.monthlySalary + extra + otherJobs + main.shiftExtra + (global > 0 ? global : overtime)
        r.overtimeValue = overtime
        r.globalShortfall = global > 0 ? max(0, overtime - global) : 0
        r.globalHours = global > 0 && profile.hourValue > 0 ? global / (profile.hourValue * 1.25) : 0
        return r
    }

    private static func hours(_ sessions: [WorkSession], _ settings: GoalSettings, _ profile: Profile,
                              _ month: YearMonth, _ now: Int64, _ job: Int?) -> PayBreakdown {
        let first = month.atDay(1)
        let last = month.atEndOfMonth
        let from = first.minusDays(LocalDate.floorMod(first.dayOfWeek - settings.weekStart, 7))
        let to = last.plusDays(6)
        var days: [LocalDate: Day] = [:]
        for s in sessions {
            if let j = job, s.job != j { continue }
            if !(s.isComplete || s.isActive(now)) { continue }
            guard let start = s.checkIn else { continue }
            let d = LocalDate(ms: start)
            if d < from || d > to { continue }
            let ms = s.duration(now)
            if ms <= 0 { continue }
            let day = days[d] ?? Day(d)
            days[d] = day
            let rate = profile.rateOf(s.job)
            day.ms += ms
            day.money += Double(ms) * rate
            let end = start + ms
            var a = start
            while a < end {
                let date = LocalDate(ms: a)
                let b = min(end, date.plusDays(1).startMs)
                if b <= a { break }
                day.parts.append(Part(start: a, date: date, ms: b - a))
                a = b
            }
            day.lawNight += Shifts.total(Shifts.windows(start, end, Shifts.lawNightFrom, Shifts.lawNightTo))
            if profile.hasShiftRates {
                let n = Shifts.split(start, end, profile)
                day.evening += n.evening
                day.night += n.night
                day.shiftExtra += Double(n.evening) / Double(hourMs) * Shifts.extraPerHour(profile.eveningRate, rate, profile.shiftPercent)
                    + Double(n.night) / Double(hourMs) * Shifts.extraPerHour(profile.nightRate, rate, profile.shiftPercent)
            }
        }
        let shortDay = settings.workDays.last
        let restDay = min(max(profile.restDay, 1), 7)
        func isRest(_ d: LocalDate) -> Bool {
            d.dayOfWeek == restDay || settings.offKind(d) == .holiday || (settings.israeliHolidays && IsraeliHolidays.isHoliday(d))
        }
        let weekLimit = Int64(profile.fullWeekHours * Double(hourMs))
        let scopeLimit = weekLimit * Int64(min(max(profile.jobScope, 1), 100)) / 100
        var weekStart = from
        var extraInMonth: Int64 = 0
        while weekStart <= to {
            let weekEnd = weekStart.plusDays(6)
            var weekRegular: Int64 = 0
            for offset in 0...6 {
                let d = weekStart.plusDays(offset)
                guard let day = days[d] else { continue }
                let short = d.dayOfWeek == shortDay && settings.workDaysPerWeek == 5 ? 1.0 : 0.0
                var limit = max(hourMs, Int64((profile.dayLimitHours - short) * Double(hourMs)))
                if day.lawNight >= Shifts.nightShiftMin { limit = min(limit, Shifts.nightDay) }
                var done: Int64 = 0          // worked so far in this day's shift(s)
                var overtime: Int64 = 0      // of which overtime: its first 2 hours pay less
                for p in day.parts.sorted(by: { $0.start < $1.start }) {
                    let rest = isRest(p.date)
                    var normal = min(p.ms, max(0, limit - done))
                    if !rest {
                        // past the full-time week: the rest of the regular hours are overtime too
                        normal = min(normal, max(0, weekLimit - weekRegular))
                        // part-time: regular hours above the scope are "extra hours" (still 100%)
                        let scopeRoom = max(0, scopeLimit - weekRegular)
                        if normal > scopeRoom, d.yearMonth == month { extraInMonth += normal - scopeRoom }
                        weekRegular += normal
                    }
                    let over = p.ms - normal
                    let firstTwo = min(over, max(0, 2 * hourMs - overtime))
                    if rest {
                        day.rest += normal; day.rest175 += firstTwo; day.rest200 += over - firstTwo
                    } else {
                        day.regular += normal; day.ot125 += firstTwo; day.ot150 += over - firstTwo
                    }
                    overtime += over
                    done += p.ms
                }
            }
            weekStart = weekEnd.plusDays(1)
        }
        var b = PayBreakdown()
        var workDays = 0
        for (d, day) in days where d >= first && d <= last {
            workDays += 1
            b.eveningMs += day.evening
            b.nightMs += day.night
            b.shiftExtra += day.shiftExtra
            b.pay += day.shiftExtra
            if day.lawNight >= Shifts.nightShiftMin { b.nightShifts += 1 }
            let rate = day.ms > 0 ? day.money / Double(day.ms) : 0
            let h = rate / Double(hourMs)
            b.regularMs += day.regular; b.ot125Ms += day.ot125; b.ot150Ms += day.ot150
            b.restMs += day.rest; b.rest175Ms += day.rest175; b.rest200Ms += day.rest200
            b.pay += h * (Double(day.regular) + Double(day.ot125) * 1.25 + Double(day.ot150) * 1.5)
            b.pay += h * (Double(day.rest) * 1.5 + Double(day.rest175) * 1.75 + Double(day.rest200) * 2.0)
        }
        let today = LocalDate(ms: now)
        let until = min(last, today)
        var workDaysSoFar = 0
        if until >= first {
            var d = first
            let wd = Set(settings.workDays)
            while d <= until { if wd.contains(d.dayOfWeek) && !settings.isOff(d) { workDaysSoFar += 1 }; d = d.plusDays(1) }
        }
        let fullSoFar = Double(weekLimit) / Double(max(1, settings.workDaysPerWeek)) * Double(workDaysSoFar)
        b.actualScope = fullSoFar > 0 && b.totalMs > 0 ? Int(Double(b.totalMs) * 100.0 / fullSoFar) : nil
        b.extraMs = extraInMonth
        b.workDays = workDays
        return b
    }

    /// Travel refund for the month: work days × the daily fare.
    public static func travel(_ b: PayBreakdown, _ profile: Profile) -> Double { Double(b.workDays) * profile.travelFare }
}

/// Evening and night hours: the time of an entry that falls in a daily window (which may cross midnight).
public enum Shifts {
    /// The law's night: 22:00–06:00. A shift with 2 hours or more in it is a night shift: a full day after 7 hours.
    public static let lawNightFrom = 22 * 60
    public static let lawNightTo = 6 * 60
    public static let nightShiftMin: Int64 = 2 * hourMs
    public static let nightDay: Int64 = 7 * hourMs

    /// The parts of [a]..[b] inside the daily window [from]..[to] (minutes from midnight).
    public static func windows(_ a: Int64, _ b: Int64, _ from: Int, _ to: Int) -> [(Int64, Int64)] {
        guard from != to, b > a else { return [] }
        var out: [(Int64, Int64)] = []
        var d = LocalDate(ms: a).minusDays(1)
        let lastDay = LocalDate(ms: b)
        while d <= lastDay {
            let ws = d.at(from / 60, from % 60)
            let we = (to > from ? d : d.plusDays(1)).at(to / 60, to % 60)
            let s = max(a, ws), e = min(b, we)
            if e > s { out.append((s, e)) }
            d = d.plusDays(1)
        }
        return out
    }

    public static func total(_ w: [(Int64, Int64)]) -> Int64 { w.reduce(0) { $0 + $1.1 - $1.0 } }

    static func overlap(_ x: [(Int64, Int64)], _ y: [(Int64, Int64)]) -> Int64 {
        x.reduce(0) { sum, p in sum + y.reduce(0) { $0 + max(0, min(p.1, $1.1) - max(p.0, $1.0)) } }
    }

    /// Evening and night time of [a]..[b], for the rates that are set. Where the windows meet, night wins.
    public static func split(_ a: Int64, _ b: Int64, _ p: Profile) -> (evening: Int64, night: Int64) {
        let night = p.nightRate > 0 ? windows(a, b, p.nightFrom, p.nightTo) : []
        let evening = p.eveningRate > 0 ? windows(a, b, p.eveningFrom, p.eveningTo) : []
        return (total(evening) - overlap(evening, night), total(night))
    }

    /// What one hour in the window adds: a % of the hour (120 → +20%), or a set amount instead of the hour's rate.
    public static func extraPerHour(_ windowRate: Double, _ hourRate: Double, _ percent: Bool) -> Double {
        if windowRate <= 0 { return 0 }
        return percent ? hourRate * (windowRate - 100) / 100 : windowRate - hourRate
    }
}

/// Vacation and sick days left: the starting balance + what was earned since − days marked as used.
public struct LeaveBalance: Equatable, Sendable {
    public let vacation: Double
    public let sick: Double
    public let vacationUsed: Int
    public let sickUsed: Int
}

public enum Leave {
    public static func balance(_ settings: GoalSettings, _ profile: Profile, today: LocalDate = .today()) -> LeaveBalance? {
        guard profile.vacationPerYear > 0, let from = LocalDate.parse(profile.leaveFrom), from <= today else { return nil }
        let months = Double(today.epochDay - from.epochDay) / 30.4375
        let scope = Double(min(max(profile.jobScope, 1), 100)) / 100.0
        let used = settings.daysOff.filter { $0.key >= from && $0.key <= today }.map { $0.value }
        let vac = used.filter { $0 == .vacation }.count
        let sick = used.filter { $0 == .sick }.count
        return LeaveBalance(
            vacation: profile.vacationStart + months / 12.0 * profile.vacationPerYear * scope - Double(vac),
            sick: min(90, profile.sickStart + months * profile.sickPerMonth - Double(sick)),
            vacationUsed: vac, sickUsed: sick)
    }
}
