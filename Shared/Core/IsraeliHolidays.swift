import Foundation

/// Israel's work holidays from the Hebrew calendar (no internet needed): Rosh Hashana (2 days),
/// Yom Kippur, Sukkot, Simchat Torah, Pesach (first and last day), Shavuot and Independence Day.
/// Arithmetic after Dershowitz & Reingold, "Calendrical Calculations" (same as the Android app).
public enum IsraeliHolidays {
    private static let epoch = -1373427        // R.D. of 1 Tishrei, year 1
    private static let nisan = 1, iyar = 2, sivan = 3, tishrei = 7
    private static var cache: [Int: Set<LocalDate>] = [:]
    private static let lock = NSLock()

    public static func isHoliday(_ date: LocalDate) -> Bool { holidays(date.year).contains(date) }

    public static func holidays(_ year: Int) -> Set<LocalDate> {
        lock.lock(); defer { lock.unlock() }
        if let c = cache[year] { return c }
        let spring = year + 3760
        let autumn = year + 3761
        var days: [LocalDate] = [
            date(autumn, tishrei, 1), date(autumn, tishrei, 2), date(autumn, tishrei, 10),
            date(autumn, tishrei, 15), date(autumn, tishrei, 22),
            date(spring, nisan, 15), date(spring, nisan, 21), date(spring, sivan, 6)
        ]
        // Independence Day: 5 Iyar, moved off Friday/Saturday (to Thursday) and Monday (to Tuesday)
        let atzmaut = date(spring, iyar, 5)
        switch atzmaut.dayOfWeek {
        case 5: days.append(atzmaut.minusDays(1))
        case 6: days.append(atzmaut.minusDays(2))
        case 1: days.append(atzmaut.plusDays(1))
        default: days.append(atzmaut)
        }
        let set = Set(days)
        cache[year] = set
        return set
    }

    private static func date(_ y: Int, _ m: Int, _ d: Int) -> LocalDate {
        LocalDate(epochDay: fixedFromHebrew(y, m, d) - 719163)
    }

    private static func isLeap(_ y: Int) -> Bool { LocalDate.floorMod(7 * y + 1, 19) < 7 }
    private static func lastMonth(_ y: Int) -> Int { isLeap(y) ? 13 : 12 }

    private static func elapsedDays(_ y: Int) -> Int {
        let months = LocalDate.floorDiv(235 * y - 234, 19)
        let parts = 12084 + 13753 * months
        let days = 29 * months + LocalDate.floorDiv(parts, 25920)
        return LocalDate.floorMod(3 * (days + 1), 7) < 3 ? days + 1 : days
    }

    private static func yearCorrection(_ y: Int) -> Int {
        let ny0 = elapsedDays(y - 1), ny1 = elapsedDays(y), ny2 = elapsedDays(y + 1)
        if ny2 - ny1 == 356 { return 2 }
        if ny1 - ny0 == 382 { return 1 }
        return 0
    }

    private static func newYear(_ y: Int) -> Int { epoch + elapsedDays(y) + yearCorrection(y) }
    private static func daysInYear(_ y: Int) -> Int { newYear(y + 1) - newYear(y) }
    private static func longMarheshvan(_ y: Int) -> Bool { daysInYear(y) % 10 == 5 }
    private static func shortKislev(_ y: Int) -> Bool { daysInYear(y) % 10 == 3 }

    private static func monthDays(_ m: Int, _ y: Int) -> Int {
        if [2, 4, 6, 10, 13].contains(m) { return 29 }
        if m == 12 && !isLeap(y) { return 29 }
        if m == 8 && !longMarheshvan(y) { return 29 }
        if m == 9 && shortKislev(y) { return 29 }
        return 30
    }

    private static func fixedFromHebrew(_ y: Int, _ m: Int, _ d: Int) -> Int {
        var days = newYear(y) + d - 1
        if m < tishrei {
            for mm in tishrei...lastMonth(y) { days += monthDays(mm, y) }
            for mm in 1..<m { days += monthDays(mm, y) }
        } else {
            for mm in tishrei..<m { days += monthDays(mm, y) }
        }
        return days
    }
}
