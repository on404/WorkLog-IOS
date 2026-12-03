import Foundation

/// Hours and pay by Israeli rules (editable in Settings → Pay). App only: never in the report.
/// Same rules as the Android app: overtime past the day limit (the last work day is an hour shorter)
/// or past the full-time week; first 2 overtime hours 125%, then 150%; rest day and holidays 150%
/// (175% / 200% for their overtime); part-time "extra hours" up to full time are 100%.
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

    public init() {}
    public var totalMs: Int64 { regularMs + ot125Ms + ot150Ms + restMs + rest175Ms + rest200Ms }
    public var overtimeMs: Int64 { ot125Ms + ot150Ms + rest175Ms + rest200Ms }
}

public enum PayCalc {
    private final class Day {
        let date: LocalDate
        var ms: Int64 = 0
        var money: Double = 0
        var rest = false
        var regular: Int64 = 0
        var ot125: Int64 = 0
        var ot150: Int64 = 0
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
        r.pay = profile.monthlySalary + extra + otherJobs + (global > 0 ? global : overtime)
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
            day.ms += ms
            day.money += Double(ms) * profile.rateOf(s.job)
        }
        let shortDay = settings.workDays.last
        let restDay = min(max(profile.restDay, 1), 7)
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
                day.rest = d.dayOfWeek == restDay || settings.offKind(d) == .holiday
                    || (settings.israeliHolidays && IsraeliHolidays.isHoliday(d))
                let short = d.dayOfWeek == shortDay && settings.workDaysPerWeek == 5 ? 1.0 : 0.0
                let limit = max(hourMs, Int64((profile.dayLimitHours - short) * Double(hourMs)))
                var normal = min(day.ms, limit)
                var ot = day.ms - normal
                if !day.rest {
                    let room = max(0, weekLimit - weekRegular)
                    if normal > room { ot += normal - room; normal = room }
                    let scopeRoom = max(0, scopeLimit - weekRegular)
                    if normal > scopeRoom, d.yearMonth == month { extraInMonth += normal - scopeRoom }
                    weekRegular += normal
                }
                day.regular = normal
                day.ot125 = min(ot, 2 * hourMs)
                day.ot150 = ot - day.ot125
            }
            weekStart = weekEnd.plusDays(1)
        }
        var b = PayBreakdown()
        var workDays = 0
        for (d, day) in days where d >= first && d <= last {
            workDays += 1
            let rate = day.ms > 0 ? day.money / Double(day.ms) : 0
            let h = rate / Double(hourMs)
            if day.rest {
                b.restMs += day.regular; b.rest175Ms += day.ot125; b.rest200Ms += day.ot150
                b.pay += h * (Double(day.regular) * 1.5 + Double(day.ot125) * 1.75 + Double(day.ot150) * 2.0)
            } else {
                b.regularMs += day.regular; b.ot125Ms += day.ot125; b.ot150Ms += day.ot150
                b.pay += h * (Double(day.regular) + Double(day.ot125) * 1.25 + Double(day.ot150) * 1.5)
            }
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
