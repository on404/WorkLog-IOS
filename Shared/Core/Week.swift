import Foundation

/// Where the user stands this week. The week never crosses a month: it is cut at the 1st and the last day.
public struct WeekStatus: Equatable, Sendable {
    public let weekStart: LocalDate
    public let weekEnd: LocalDate
    public let targetMillis: Int64
    public let workDaysInWeek: Int
    public let workDaysPerWeek: Int
    public let workedMillis: Int64
    public let workedBeforeTodayMillis: Int64
    public let workedTodayMillis: Int64
    public let isWorkDayToday: Bool
    /// Today's share of what is still needed; fixed for the whole day. 0 on a day off.
    public let todayTargetMillis: Int64
    public let todayLeftMillis: Int64
    public let weekLeftMillis: Int64
    public let workDaysAfterToday: [LocalDate]
    public let perDayAfterTodayMillis: Int64

    public var weekReached: Bool { weekLeftMillis <= 0 }
    /// A work day with nothing left to do: the week's goal was reached before today.
    public var weekDoneBeforeToday: Bool { isWorkDayToday && todayTargetMillis <= 0 }
    public var todayReached: Bool { isWorkDayToday && todayTargetMillis > 0 && todayLeftMillis <= 0 }
    public var extraMillis: Int64 { max(0, workedMillis - targetMillis) }
    public var isPartial: Bool { workDaysInWeek != workDaysPerWeek }
}

/// Goals are whole minutes, rounded up.
func ceilToMinute(_ ms: Int64) -> Int64 { (ms + 59_999) / 60_000 * 60_000 }

/// The counter restarts every month: a week that crosses a month is cut there, and its goal is
/// the weekly goal minus one day's share for every work day in the other month.
/// Today's goal = (this week's goal − worked before today) / work days left including today.
public func computeWeek(_ sessions: [WorkSession], _ settings: GoalSettings, now: Int64) -> WeekStatus {
    let today = LocalDate(ms: now)
    let calendarStart = today.previousOrSame(settings.weekStart)
    let calendarEnd = calendarStart.plusDays(6)
    let monthStart = today.firstOfMonth
    let monthEnd = today.lastOfMonth
    let start = max(calendarStart, monthStart)
    let end = min(calendarEnd, monthEnd)
    let workDates = settings.workDays
        .map { calendarStart.nextOrSame($0) }
        .filter { $0 >= start && $0 <= end && !settings.isOff($0) }
        .sorted()

    let counted = sessions.filter { s in
        let d = s.day
        return d >= start && d <= end && (s.isComplete || s.isActive(now))
    }
    let before = counted.filter { $0.day < today }.reduce(Int64(0)) { $0 + $1.duration(now) }
    let todayWorked = counted.filter { $0.day == today }.reduce(Int64(0)) { $0 + $1.duration(now) }
    let worked = counted.reduce(Int64(0)) { $0 + $1.duration(now) }

    let target = settings.weeklyTargetMillis * Int64(workDates.count) / Int64(max(1, settings.workDaysPerWeek))
    let isWorkDay = workDates.contains(today)
    let daysFromToday = workDates.filter { $0 >= today }.count
    let todayTarget = isWorkDay && daysFromToday > 0 ? ceilToMinute(max(0, target - before) / Int64(daysFromToday)) : 0
    let weekLeft = max(0, target - worked)
    let after = workDates.filter { $0 > today }

    return WeekStatus(
        weekStart: start, weekEnd: end, targetMillis: target, workDaysInWeek: workDates.count,
        workDaysPerWeek: settings.workDaysPerWeek, workedMillis: worked, workedBeforeTodayMillis: before,
        workedTodayMillis: todayWorked, isWorkDayToday: isWorkDay, todayTargetMillis: todayTarget,
        todayLeftMillis: max(0, todayTarget - todayWorked), weekLeftMillis: weekLeft,
        workDaysAfterToday: after, perDayAfterTodayMillis: after.isEmpty ? 0 : ceilToMinute(weekLeft / Int64(after.count)))
}

/// Monthly goal and progress (app only, never in the PDF report).
public struct MonthStatus: Equatable, Sendable {
    public let month: YearMonth
    public let targetMillis: Int64
    public let workDaysInMonth: Int
    public let workedMillis: Int64
    public let leftMillis: Int64
    public let workDaysAfterToday: Int
    public let perDayAfterTodayMillis: Int64
    public let isCurrentMonth: Bool
    public let isPastMonth: Bool

    public var reached: Bool { targetMillis > 0 && leftMillis <= 0 }
    public var extraMillis: Int64 { max(0, workedMillis - targetMillis) }
}

public func computeMonth(_ sessions: [WorkSession], _ settings: GoalSettings, month: YearMonth, now: Int64) -> MonthStatus {
    let today = LocalDate(ms: now)
    let workDays = Set(settings.workDays)
    let dates = month.days.filter { workDays.contains($0.dayOfWeek) && !settings.isOff($0) }
    let target = settings.weeklyTargetMillis * Int64(dates.count) / Int64(max(1, settings.workDaysPerWeek))
    let worked = sessions.filter { $0.day.yearMonth == month && ($0.isComplete || $0.isActive(now)) }
        .reduce(Int64(0)) { $0 + $1.duration(now) }
    let current = today.yearMonth == month
    let after = current ? dates.filter { $0 > today }.count : 0
    let left = max(0, target - worked)
    return MonthStatus(month: month, targetMillis: target, workDaysInMonth: dates.count, workedMillis: worked,
                       leftMillis: left, workDaysAfterToday: after,
                       perDayAfterTodayMillis: after == 0 ? 0 : ceilToMinute(left / Int64(after)),
                       isCurrentMonth: current, isPastMonth: month < today.yearMonth)
}

/// Time worked per day (complete entries plus the running session).
public func dailyTotals(_ sessions: [WorkSession], now: Int64) -> [LocalDate: Int64] {
    var out: [LocalDate: Int64] = [:]
    for s in sessions where s.isComplete || s.isActive(now) { out[s.day, default: 0] += s.duration(now) }
    return out
}

/// When today's goal will be reached if work goes on without a break (nil: not at work or no goal today).
public func goalReachedAt(_ sessions: [WorkSession], _ settings: GoalSettings, now: Int64) -> Int64? {
    guard sessions.activeSession(now) != nil else { return nil }
    let w = computeWeek(sessions, settings, now: now)
    guard w.isWorkDayToday, w.todayTargetMillis > 0, w.todayLeftMillis > 0 else { return nil }
    return now + w.todayLeftMillis
}

/// When to ask "forgot to check out?" for the open entry: after [hours] at work, or when "Still working" said to ask again.
/// Nil when it is off, or when that moment has passed (it was asked then: don't ask again every time the app opens).
public func forgotReminderAt(_ active: WorkSession, hours: Int, snoozedTo: Int64, snoozedFor: Int64, now: Int64) -> Int64? {
    guard hours > 0, let start = active.checkIn else { return nil }
    var due = start + Int64(hours) * hourMs
    if snoozedFor == active.id, snoozedTo > due { due = snoozedTo }
    return due > now ? due : nil
}

/// The usual first check-in and last check-out on [weekday] over the last 6 weeks (nil: fewer than 3 days).
public func usualTimes(_ sessions: [WorkSession], weekday: Int, today: LocalDate) -> (start: (Int, Int), end: (Int, Int))? {
    let from = today.minusDays(42)
    var byDate: [LocalDate: [WorkSession]] = [:]
    for s in sessions where s.isComplete {
        let d = LocalDate(ms: s.checkIn!)
        if d.dayOfWeek == weekday && d >= from && d < today { byDate[d, default: []].append(s) }
    }
    guard byDate.count >= 3 else { return nil }
    func minutes(_ ms: Int64) -> Int { let (h, m) = hourMinute(ms); return h * 60 + m }
    let starts = byDate.values.map { minutes($0.map { $0.checkIn! }.min()!) }.sorted()
    let ends = byDate.values.map { minutes($0.map { $0.checkOut! }.max()!) }.sorted()
    let s = starts[starts.count / 2], e = ends[ends.count / 2]
    return ((s / 60, s % 60), (e / 60, e % 60))
}
