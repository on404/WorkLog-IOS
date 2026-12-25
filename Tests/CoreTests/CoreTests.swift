import XCTest
#if canImport(WorkLogCore)
@testable import WorkLogCore
#else
@testable import WorkLog
#endif

/// The same rules as the Android app's unit tests.
final class CoreTests: XCTestCase {
    let min: Int64 = 60_000
    var hour: Int64 { 60 * min }

    override func setUp() {
        WLCalendar.timeZone = TimeZone(identifier: "Asia/Jerusalem")!
        Durations.hebrew = false
    }

    func settings(_ days: Int = 5, start: Int = 7) -> GoalSettings {
        var s = GoalSettings()
        s.weeklyTargetMinutes = 42 * 60; s.workDaysPerWeek = days; s.weekStart = start
        s.israeliHolidays = false; s.daysOff = [:]
        return s
    }

    // A week fully inside one month: Sun 8 Nov 2026 .. Sat 14 Nov 2026
    func day(_ d: Int) -> LocalDate { LocalDate(2026, 11, 8).plusDays(d) }
    func work(_ d: Int, _ from: Int, _ to: Int) -> WorkSession {
        WorkSession(id: Int64(d * 10 + from), checkIn: day(d).at(from, 0), checkOut: day(d).at(to, 0))
    }

    // ---------------- dates ----------------

    func testLocalDate() {
        let d = LocalDate(2026, 12, 3)
        XCTAssertEqual(d.year, 2026); XCTAssertEqual(d.month, 12); XCTAssertEqual(d.day, 3)
        XCTAssertEqual(d.dayOfWeek, 4)                          // Thursday
        XCTAssertEqual(LocalDate(1970, 1, 1).epochDay, 0)
        XCTAssertEqual(LocalDate(2024, 2, 28).plusDays(1), LocalDate(2024, 2, 29))
        XCTAssertEqual(LocalDate.parse("2026-11-30"), LocalDate(2026, 11, 30))
        XCTAssertNil(LocalDate.parse("2026-02-30"))
        XCTAssertEqual(d.previousOrSame(7), LocalDate(2026, 11, 29))
        XCTAssertEqual(YearMonth(2026, 12).plusMonths(1), YearMonth(2027, 1))
        XCTAssertEqual(YearMonth(2026, 1).plusMonths(-1), YearMonth(2025, 12))
        XCTAssertEqual(LocalDate(ms: d.at(23, 59)), d)
    }

    func testWorkDays_fromWeekStart() {
        XCTAssertEqual(settings(5, start: 7).workDays, [7, 1, 2, 3, 4])
        XCTAssertEqual(settings(6, start: 7).workDays.last, 5)
        XCTAssertEqual(settings(5, start: 1).workDays.last, 5)
    }

    // ---------------- the week ----------------

    func testFirstDay_goalIsWeekDividedByDays() {
        let s = computeWeek([], settings(), now: day(0).at(8, 0))
        XCTAssertEqual(s.todayTargetMillis, 8 * hour + 24 * min)
        XCTAssertEqual(s.workDaysAfterToday.count, 4)
        XCTAssertEqual(computeWeek([], settings(6), now: day(0).at(8, 0)).todayTargetMillis, 7 * hour)
    }

    func testWeekGoalReachedBeforeToday_isNotADayOff() {
        // Sun–Wed 11 h = 44 h: nothing left for Thursday
        let week = (0...3).map { work($0, 7, 18) }
        let s = computeWeek(week + [work(4, 8, 10)], settings(), now: day(4).at(12, 0))
        XCTAssertTrue(s.weekDoneBeforeToday)
        XCTAssertFalse(s.todayReached)
        XCTAssertFalse(computeWeek(week, settings(), now: day(3).at(19, 0)).weekDoneBeforeToday)   // reached today
        XCTAssertFalse(computeWeek(week, settings(), now: day(5).at(12, 0)).weekDoneBeforeToday)   // Friday: a day off
    }

    func testBehindSchedule_raisesTodaysGoal() {
        let s = computeWeek([work(0, 8, 15), work(1, 8, 15)], settings(), now: day(2).at(7, 0))
        XCTAssertEqual(s.workedBeforeTodayMillis, 14 * hour)
        XCTAssertEqual(s.todayTargetMillis, 28 * hour / 3)
        XCTAssertEqual(s.workDaysAfterToday, [day(3), day(4)])
    }

    func testTodayGoal_fixedWhileWorking_andReached() {
        let sessions = [work(0, 8, 17), WorkSession(id: 99, checkIn: day(1).at(8, 0), checkOut: nil)]
        let early = computeWeek(sessions, settings(), now: day(1).at(10, 0))
        let late = computeWeek(sessions, settings(), now: day(1).at(17, 30))
        XCTAssertEqual(early.todayTargetMillis, late.todayTargetMillis)
        XCTAssertEqual(early.todayTargetMillis, 33 * hour / 4)
        XCTAssertFalse(early.todayReached)
        XCTAssertTrue(late.todayReached)
        XCTAssertEqual(goalReachedAt(sessions, settings(), now: day(1).at(10, 0)), day(1).at(16, 15))
    }

    func testDayOff_hasNoGoal_butWorkCounts() {
        let sessions = (0...4).map { work($0, 8, 16) } + [work(6, 9, 12)]
        let s = computeWeek(sessions, settings(), now: day(6).at(13, 0))
        XCTAssertFalse(s.isWorkDayToday)
        XCTAssertTrue(s.weekReached)
        XCTAssertEqual(s.extraMillis, hour)
    }

    func testMonthStartsOnMonday_goalIs42MinusOneDay() {
        let may31 = WorkSession(id: 1, checkIn: LocalDate(2026, 5, 31).at(8, 0), checkOut: LocalDate(2026, 5, 31).at(17, 0))
        let s = computeWeek([may31], settings(), now: LocalDate(2026, 6, 1).at(8, 0))
        XCTAssertEqual(s.weekStart, LocalDate(2026, 6, 1))
        XCTAssertEqual(s.workDaysInWeek, 4)
        XCTAssertEqual(s.targetMillis, 42 * hour - (8 * hour + 24 * min))
        XCTAssertEqual(s.workedMillis, 0)
    }

    func testGoals_roundedUp() {
        XCTAssertEqual(formatDurationUp(30_000), "0h 01m")
        XCTAssertEqual(formatDurationUp(4 * hour + 26 * min + 45_000), "4h 27m")
        XCTAssertEqual(formatStopwatch(3 * hour + 12 * min + 45_000), "03:12:45")
        XCTAssertEqual(formatDecimalHours(8 * hour + 15 * min), "8.25")
    }

    func testMonth() {
        let m = computeMonth([work(0, 8, 16)], settings(), month: YearMonth(2026, 11), now: day(0).at(17, 0))
        XCTAssertEqual(m.workDaysInMonth, 22)                   // Sun–Thu days in November 2026
        XCTAssertEqual(m.workedMillis, 8 * hour)
        XCTAssertTrue(m.isCurrentMonth)
    }

    // ---------------- holidays ----------------

    func testIsraeliHolidays() {
        XCTAssertTrue(IsraeliHolidays.isHoliday(LocalDate(2025, 9, 23)))     // Rosh Hashana 5786
        XCTAssertTrue(IsraeliHolidays.isHoliday(LocalDate(2025, 9, 24)))
        XCTAssertTrue(IsraeliHolidays.isHoliday(LocalDate(2025, 10, 2)))     // Yom Kippur
        XCTAssertTrue(IsraeliHolidays.isHoliday(LocalDate(2026, 4, 2)))      // Pesach
        XCTAssertTrue(IsraeliHolidays.isHoliday(LocalDate(2026, 5, 22)))     // Shavuot
        XCTAssertTrue(IsraeliHolidays.isHoliday(LocalDate(2024, 5, 14)))     // Independence Day, moved from Monday
        XCTAssertTrue(IsraeliHolidays.isHoliday(LocalDate(2025, 5, 1)))      // moved from Saturday to Thursday
        XCTAssertFalse(IsraeliHolidays.isHoliday(LocalDate(2026, 12, 3)))
        XCTAssertEqual(IsraeliHolidays.holidays(2026).count, 9)
    }

    // ---------------- store ----------------

    func tempData() -> WorkLogData {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wl-\(UUID().uuidString)")
        return WorkLogData(folder: dir)
    }

    func testStore_checkInOut_joinAndMerge() {
        let d = tempData()
        let t = day(0).at(8, 0)
        guard case .checkedIn = d.checkIn(t) else { return XCTFail() }
        XCTAssertEqual(d.checkIn(t + 1000), .unchanged)
        guard case .checkedOut(let s) = d.checkOut(t + 8 * hour) else { return XCTFail() }
        XCTAssertEqual(s.duration(), 8 * hour)
        // check-out only, then check-in only on the same day: joined
        XCTAssertFalse(d.work.addCheckOutOnly(day(1).at(17, 0)))
        XCTAssertTrue(d.work.addCheckInOnly(day(1).at(9, 0)))
        XCTAssertEqual(d.work.all().filter { $0.isComplete }.count, 2)
        // merge skips what is already there
        XCTAssertEqual(d.work.merge(d.work.all() + [work(3, 8, 12)]), 1)
        // a second store on the same file sees the change
        XCTAssertEqual(WorkStore(url: d.work.url).all().count, 3)
    }

    func testUndoDelete_neverReplacesANewerEntry() {
        let d = tempData()
        d.work.merge([work(0, 8, 16), work(1, 8, 12)])
        let last = d.work.all()[1]
        d.work.delete(last.id)
        guard case .checkedIn(let fresh) = d.checkIn(day(2).at(8, 0)) else { return XCTFail() }   // gets the deleted number
        d.work.putBack(last)                                                                      // Undo
        XCTAssertEqual(d.work.all().count, 3)
        XCTAssertEqual(Set(d.work.all().map { $0.id }).count, 3)
        XCTAssertEqual(d.work.activeSession(day(2).at(9, 0))?.id, fresh.id)
        // nothing in between: it comes back exactly as it was
        let one = d.work.all()[0]
        d.work.delete(one.id)
        XCTAssertEqual(d.work.putBack(one), one)
    }

    /// After a restart the files can't be read until the first unlock: nothing may be written over them.
    func testLockedPhone_neverLosesTheHistory() {
        struct Locked: Error {}
        let d = tempData()
        d.work.merge([work(0, 8, 16), work(1, 8, 12)])
        d.settings.edit { $0.profile.name = "Dana"; $0.local.autoEnabled = true }
        d.pay.put(Payslip(id: 0, year: 2025, month: 3, employer: "A", gross: 10_000, tax: 500))
        let fresh = WorkLogData(folder: d.folder)            // the app was started again
        let read = fresh.work.file.reader
        [fresh.work.file, fresh.settings.file, fresh.pay.file].forEach { $0.reader = { _ in throw Locked() } }
        XCTAssertTrue(fresh.isLocked)
        XCTAssertEqual(fresh.checkIn(day(2).at(8, 0)), .unchanged)
        XCTAssertTrue(fresh.work.problem)
        fresh.settings.edit { $0.local.language = "he" }
        XCTAssertTrue(fresh.settings.problem)
        XCTAssertNil(fresh.pay.put(Payslip(id: 0, year: 2025, month: 4, employer: "A", gross: 1, tax: 0)))
        // unlocked: everything is still there, and changes are saved again
        [fresh.work.file, fresh.settings.file, fresh.pay.file].forEach { $0.reader = read }
        XCTAssertFalse(fresh.isLocked)
        XCTAssertEqual(fresh.work.all().count, 2)
        XCTAssertEqual(fresh.settings.load().profile.name, "Dana")
        XCTAssertTrue(fresh.settings.load().local.autoEnabled)
        XCTAssertEqual(fresh.pay.load().slips.count, 1)
        guard case .checkedIn = fresh.checkIn(day(2).at(8, 0)) else { return XCTFail() }
        XCTAssertFalse(fresh.work.problem)
        XCTAssertEqual(d.work.all().count, 3)
    }

    func testStore_failedSave_isReported_andNotShownAsSaved() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("wl-\(UUID().uuidString)")
        try Data("x".utf8).write(to: file)
        let store = WorkStore(url: file.appendingPathComponent("entries.json"))      // a file where the folder should be
        XCTAssertNil(store.checkIn(day(0).at(8, 0)))
        XCTAssertTrue(store.problem)
        XCTAssertEqual(store.all().count, 0)
    }

    func testForgotReminder_isAskedOnce() {
        let a = WorkSession(id: 5, checkIn: day(0).at(8, 0), checkOut: nil)
        let due = day(0).at(18, 0)
        XCTAssertEqual(forgotReminderAt(a, hours: 10, snoozedTo: 0, snoozedFor: 0, now: day(0).at(9, 0)), due)
        // the time has passed: it was asked then, not again every time the app opens
        XCTAssertNil(forgotReminderAt(a, hours: 10, snoozedTo: 0, snoozedFor: 0, now: due + min))
        // "Still working": an hour later, for this entry only
        XCTAssertEqual(forgotReminderAt(a, hours: 10, snoozedTo: due + hour, snoozedFor: 5, now: due + min), due + hour)
        XCTAssertNil(forgotReminderAt(a, hours: 10, snoozedTo: due + hour, snoozedFor: 4, now: due + min))
        XCTAssertNil(forgotReminderAt(a, hours: 0, snoozedTo: 0, snoozedFor: 0, now: day(0).at(9, 0)))
    }

    func testBackup_keepsWorkplaces_andUndoBringsEverythingBack() throws {
        let office = Workplace(id: 1, name: "Office", spots: [.init(lat: 32.0853, lng: 34.7818), .init(lat: 32.0861, lng: 34.7825)], radius: 150)
        // the way the Android app writes them
        let android = """
        {"format":"worklog-backup","version":1,"exported":1796000000000,"sessions":[],
         "workplaces":[{"id":1,"name":"Office","radius":150,"job":0,"spots":[{"lat":32.0853,"lng":34.7818},{"lat":32.0861,"lng":34.7825}]},
                       {"id":2,"name":"Lab","radius":5000,"job":7,"spots":[{"lat":31.7683,"lng":35.2137},{"lat":999,"lng":1}]}]}
        """
        let c = try DataBackup.parse(Data(android.utf8), now: 1_796_000_000_000)
        XCTAssertEqual(c.workplaces?.first, office)
        XCTAssertEqual(c.workplaces?.last?.radius, Workplace.maxRadius)
        XCTAssertEqual(c.workplaces?.last?.spots.count, 1)
        XCTAssertNil(try DataBackup.parse(DataBackup.toJson([], settings(), Profile(), nil)).workplaces)

        // add: only the missing one; a job this phone doesn't have becomes the main job
        let d = tempData()
        d.settings.edit { $0.local.workplaces = [office] }
        d.apply(c, replace: false)
        d.apply(c, replace: false)
        XCTAssertEqual(d.settings.load().local.workplaces.map { $0.name }, ["Office", "Lab"])
        XCTAssertEqual(d.settings.load().local.workplaces.last?.job, 0)
        XCTAssertFalse(d.settings.load().local.autoEnabled)

        // replace, then undo: workplaces, payslips (with their picture) and pay settings are back
        var slip = Payslip(id: 0, year: 2025, month: 3, employer: "A", gross: 10_000, tax: 500)
        slip.file = "slip.pdf"
        d.pay.put(slip)
        d.settings.edit { $0.profile.nightRate = 150 }
        var other = Profile(); other.nightRate = 120
        let lab = Workplace(id: 1, name: "Lab", spots: [.init(lat: 31.7683, lng: 35.2137)])
        d.apply(try DataBackup.parse(DataBackup.toJson([], settings(), other, PayslipData(), workplaces: [lab])), replace: true)
        XCTAssertEqual(d.settings.load().local.workplaces.map { $0.name }, ["Lab"])
        XCTAssertEqual(d.settings.load().profile.nightRate, 120)
        XCTAssertEqual(d.pay.load().slips.count, 0)
        XCTAssertTrue(d.undoRestore())
        XCTAssertEqual(d.settings.load().local.workplaces.map { $0.name }, ["Office", "Lab"])
        XCTAssertEqual(d.settings.load().profile.nightRate, 150)
        XCTAssertEqual(d.pay.load().slips.first?.file, "slip.pdf")
        XCTAssertFalse(d.canUndoRestore)
        // a backup without workplaces never removes them
        d.apply(try DataBackup.parse(DataBackup.toJson([], settings(), Profile(), nil, workplaces: [])), replace: true)
        XCTAssertEqual(d.settings.load().local.workplaces.count, 2)
    }

    func testWatchedSpots_atMost20() {
        let places = (1...3).map { i in Workplace(id: i, name: "P\(i)", spots: (0..<9).map { .init(lat: 32 + Double($0) / 100, lng: 34 + Double(i)) }) }
        let w = Workplace.watched(places)
        XCTAssertEqual(w.count, Workplace.maxRegions)
        XCTAssertEqual(w.first?.id, "w1_0")
        XCTAssertEqual(w.last?.id, "w3_1")
        XCTAssertEqual(Workplace.watched([places[0]]).count, 9)
    }

    func testBreak_and_settingsRoundTrip() {
        let d = tempData()
        _ = d.checkIn(day(0).at(8, 0))
        _ = d.startBreak(day(0).at(12, 0))
        XCTAssertTrue(d.settings.load().profile.onBreak)
        _ = d.checkIn(day(0).at(12, 30))
        XCTAssertFalse(d.settings.load().profile.onBreak)
        d.settings.edit { s in
            s.goal.daysOff[LocalDate.today()] = .vacation
            s.local.workplaces = [Workplace(id: 1, name: "Office", spots: [.init(lat: 32.08, lng: 34.78)], radius: 150, job: 0)]
            s.local.language = "he"
            s.profile.monthly = true
        }
        let s = d.settings.load()
        XCTAssertEqual(s.goal.daysOff[LocalDate.today()], .vacation)
        XCTAssertEqual(s.local.workplaces.first?.radius, 150)
        XCTAssertEqual(s.local.language, "he")
        XCTAssertTrue(s.profile.monthly)
    }

    func testAutoCheckIn_inOutResumeUndo() {
        let d = tempData()
        d.settings.edit { $0.local.workplaces = [Workplace(id: 2, name: "B", spots: [.init(lat: 32, lng: 34)], job: 0)] }
        let t = day(0).at(8, 0)
        XCTAssertEqual(d.autoTransition(enter: true, ids: ["w2_0"], now: t)?.0, .checkedIn)
        // leaving within 3 minutes is ignored
        XCTAssertNil(d.autoTransition(enter: false, ids: ["w2_0"], now: t + 60_000))
        _ = d.autoTransition(enter: true, ids: ["w2_0"], now: t + 120_000)
        XCTAssertEqual(d.autoTransition(enter: false, ids: ["w2_0"], now: t + 4 * hour)?.0, .checkedOut)
        // back within 10 minutes: the same entry goes on
        XCTAssertEqual(d.autoTransition(enter: true, ids: ["w2_0"], now: t + 4 * hour + 5 * min)?.0, .resumed)
        XCTAssertEqual(d.work.all().count, 1)
        XCTAssertNotNil(d.work.activeSession(t + 4 * hour + 6 * min))
    }

    // ---------------- backup ----------------

    func testBackup_roundTrip_andAndroidFile() throws {
        var g = settings(); g.daysOff = [LocalDate(2026, 11, 10): .sick]
        var p = Profile(); p.name = "Dana"; p.jobs = [Job(id: 1, name: "Cafe", hourlyRate: 40)]; p.monthly = true; p.monthlySalary = 9000
        let pay = PayslipData(slips: [Payslip(id: 1, year: 2025, month: 3, employer: "A", gross: 10_000, tax: 500)], years: [2025: TaxYear(year: 2025, points: 2.75)])
        let data = DataBackup.toJson([work(0, 8, 16), WorkSession(id: 2, checkIn: day(1).at(8, 0), checkOut: nil, note: "visit", job: 1)], g, p, pay, now: day(3).at(0, 0))
        let c = try DataBackup.parse(data, now: day(3).at(0, 0))
        XCTAssertEqual(c.sessions.count, 2)
        XCTAssertEqual(c.sessions[1].note, "visit")
        XCTAssertEqual(c.sessions[1].job, 1)
        XCTAssertEqual(c.settings?.daysOff[LocalDate(2026, 11, 10)], .sick)
        XCTAssertEqual(c.settings?.weekStart, 7)
        XCTAssertEqual(c.profile?.name, "Dana")
        XCTAssertEqual(c.profile?.monthlySalary, 9000)
        XCTAssertEqual(c.payslips?.slips.first?.gross, 10_000)
        XCTAssertEqual(c.payslips?.years[2025]?.points, 2.75)

        // a file written by the Android app
        let android = """
        {"format":"worklog-backup","version":1,"exported":1796000000000,
         "settings":{"weeklyMinutes":2520,"workDays":5,"weekStart":"SUNDAY","goalNotification":true,"timerNotification":true,"reminderHours":10,"daysOff":"2026-11-10:V","israeliHolidays":true},
         "profile":{"name":"Avi","employer":"Acme","hourlyRate":55.5,"weeklyTotals":true,"jobs":[{"id":1,"name":"Night","rate":70}],"jobScope":80,"fullWeekHours":42,"dayLimitHours":8.6,"restDay":6},
         "sessions":[{"in":1793800000000,"out":1793830000000},{"in":1793900000000,"note":"x"},{"in":5,"out":6},{"out":1793990000000,"job":1}]}
        """
        let a = try DataBackup.parse(Data(android.utf8), now: 1_796_000_000_000)
        XCTAssertEqual(a.sessions.count, 3)
        XCTAssertEqual(a.skipped, 1)
        XCTAssertEqual(a.settings?.daysOff.count, 1)
        XCTAssertEqual(a.profile?.jobScope, 80)
        XCTAssertEqual(a.profile?.hourlyRate, 55.5)
        XCTAssertTrue(a.profile?.weeklyTotals ?? false)

        XCTAssertThrowsError(try DataBackup.parse(Data("{\"format\":\"other\"}".utf8)))
        XCTAssertThrowsError(try DataBackup.parse(Data((String(repeating: "[", count: 100)).utf8)))
    }

    // ---------------- pay and tax ----------------

    let later = LocalDate(2027, 1, 1).startMs
    func entry(_ d: LocalDate, _ from: Double, _ hours: Double, job: Int = 0) -> WorkSession {
        WorkSession(id: 0, checkIn: d.startMs + Int64(from * 3_600_000), checkOut: d.startMs + Int64((from + hours) * 3_600_000), job: job)
    }

    func testTax2026() {
        XCTAssertEqual(IsraelTax.grossTax(2026, 180_000), 25_392, accuracy: 0.5)
        XCTAssertEqual(IsraelTax.tax(2026, income: 180_000, points: 2.25, donations: 0), 18_858, accuracy: 0.5)
        XCTAssertLessThan(IsraelTax.grossTax(2026, 250_000), IsraelTax.grossTax(2025, 250_000))
        XCTAssertEqual(IsraelTax.tax(2026, income: 180_000, points: 2.25, donations: 1_000), 18_858 - 350, accuracy: 0.5)
        XCTAssertEqual(IsraelTax.tax(2026, income: 60_000, points: 2.25, donations: 0), 0)
        XCTAssertEqual(IsraelTax.deadline(2020), LocalDate(2026, 12, 31))
    }

    func testPayslipText() {
        let f = PayslipReader.read("תלוש שכר לחודש 11/2026\nשכר בסיס 12,000.00\nברוטו למס 12,450.50\nמס הכנסה 1,034.20\nנקודות זיכוי 2.25")
        XCTAssertEqual(f.year, 2026); XCTAssertEqual(f.month, 11)
        XCTAssertEqual(f.gross!, 12_450.5, accuracy: 0.001)
        XCTAssertEqual(f.tax!, 1_034.2, accuracy: 0.001)
        XCTAssertEqual(f.points!, 2.25, accuracy: 0.001)
        XCTAssertNil(PayslipReader.read("nothing useful here").gross)
    }

    func testOvertime_shortDay_rest_partTime() {
        var p = Profile(); p.hourlyRate = 100
        let nov = YearMonth(2026, 11)
        let b = PayCalc.forMonth([entry(LocalDate(2026, 11, 1), 8, 11.6)], settings(), p, month: nov, now: later)
        XCTAssertEqual(b.regularMs, Int64(8.6 * 3_600_000))
        XCTAssertEqual(b.ot125Ms, 2 * hour)
        XCTAssertEqual(b.ot150Ms, hour)
        XCTAssertEqual(b.pay, 1260, accuracy: 0.5)
        let thu = PayCalc.forMonth([entry(LocalDate(2026, 11, 5), 8, 8.6)], settings(), Profile(), month: nov, now: later)
        XCTAssertEqual(thu.regularMs, Int64(7.6 * 3_600_000))
        XCTAssertEqual(thu.ot125Ms, hour)
        let sat = PayCalc.forMonth([entry(LocalDate(2026, 11, 7), 9, 4)], settings(), p, month: nov, now: later)
        XCTAssertEqual(sat.restMs, 4 * hour)
        XCTAssertEqual(sat.pay, 600, accuracy: 0.5)
        var half = Profile(); half.jobScope = 50
        let week = (1...5).map { entry(LocalDate(2026, 11, $0), 8, 6) }
        let h = PayCalc.forMonth(week, settings(), half, month: nov, now: later)
        XCTAssertEqual(h.extraMs, 9 * hour)
        XCTAssertEqual(h.overtimeMs, 0)
    }

    func testMonthlySalary_andGlobal() {
        var p = Profile(); p.monthly = true; p.monthlySalary = 18_200
        XCTAssertEqual(p.hourValue, 100, accuracy: 0.001)
        let nov = YearMonth(2026, 11)
        let e = [entry(LocalDate(2026, 11, 1), 8, 11.6)]
        let b = PayCalc.forMonth(e, settings(), p, month: nov, now: later)
        XCTAssertEqual(b.overtimeValue, 400, accuracy: 0.5)
        XCTAssertEqual(b.pay, 18_600, accuracy: 0.5)
        var g = p; g.globalOvertime = 300
        let gb = PayCalc.forMonth(e, settings(), g, month: nov, now: later)
        XCTAssertEqual(gb.pay, 18_500, accuracy: 0.5)
        XCTAssertEqual(gb.globalShortfall, 100, accuracy: 0.5)
        XCTAssertEqual(gb.globalHours, 2.4, accuracy: 0.01)
        XCTAssertEqual(PayCalc.forMonth([], settings(), p, month: nov, now: later).pay, 18_200, accuracy: 0.5)
        var half = p; half.jobScope = 50
        XCTAssertEqual(half.hourValue, 200, accuracy: 0.001)
    }

    func testLeaveBalance() {
        var s = settings(); s.daysOff = [LocalDate(2026, 3, 10): .vacation, LocalDate(2026, 4, 2): .sick]
        var p = Profile(); p.vacationPerYear = 12; p.leaveFrom = "2026-01-01"; p.vacationStart = 5; p.sickStart = 10
        let b = Leave.balance(s, p, today: LocalDate(2026, 7, 2))!
        XCTAssertEqual(b.vacation, 10, accuracy: 0.1)
        XCTAssertEqual(b.sick, 18, accuracy: 0.1)
        XCTAssertNil(Leave.balance(s, Profile(), today: LocalDate(2026, 7, 2)))
    }

    func testRefundCheck() {
        var d = PayslipData()
        for m in 1...6 { d.slips.append(Payslip(id: Int64(m), year: 2025, month: m, employer: "A", gross: 10_000, tax: 900, points: 2.25)) }
        d.years[2025] = TaxYear(year: 2025, points: 2.75)
        let c = d.check(2025, today: LocalDate(2026, 1, 15))!
        XCTAssertTrue(c.partYear)
        XCTAssertTrue(c.missingPoints)
        XCTAssertFalse(c.twoEmployers)
        XCTAssertGreaterThan(c.refund, 0)
    }

    // ---------------- import / export ----------------

    func testImport_csvAndHebrew() throws {
        let r = try Importer.fromRows(Importer.csvRows("Date,Check in,Check out,Hours\n01/11/2026,08:00,16:30,8:30\n02/11/2026,22:00,06:00,8:00\nTotal,,,16:30\n"))
        XCTAssertEqual(r.sessions.count, 2)
        XCTAssertEqual(r.skipped, 1)
        XCTAssertEqual(r.sessions[1].duration(), 8 * hour)
        let he = try Importer.fromRows(Importer.csvRows("תאריך;כניסה;יציאה\n2026-11-03;9:15;17:45\n"))
        XCTAssertEqual(hourMinute(he.sessions[0].checkIn!).0, 9)
        XCTAssertNotNil(Importer.parseDate("46000"))
        XCTAssertEqual(Importer.parseTime("0.5")?.0, 12)
        XCTAssertEqual(Importer.parseTime("1:05 PM")?.0, 13)
    }

    func testCsvExport_isSafe_andNoGoals() {
        var s = WorkSession(id: 1, checkIn: day(0).at(8, 0), checkOut: day(0).at(16, 30))
        s.note = "=HYPERLINK(\"x\")"
        let text = String(decoding: SheetExport.csvData([s], ReportLabels()), as: UTF8.self)
        XCTAssertTrue(text.contains("'=HYPERLINK"))
        XCTAssertTrue(text.contains("8:30"))
        for word in ["goal", "Goal", "target", "Target", "If you stop", "Weekly", "weekly"] { XCTAssertFalse(text.contains(word), word) }
    }

    func testXlsx_writesAndReadsBack() throws {
        let data = SheetExport.xlsxData(YearMonth(2026, 11), [work(0, 8, 16), work(1, 9, 17)], ReportLabels())
        XCTAssertEqual(data.prefix(2), Data([0x50, 0x4B]))
        let rows = try Importer.xlsxRows(data, inflate: { _, _ in nil })
        XCTAssertEqual(rows.first?.first, "Date")
        let r = try Importer.fromRows(rows)
        XCTAssertEqual(r.sessions.count, 2)
        XCTAssertEqual(r.sessions[0].duration(), 8 * hour)
    }

    func testZipCrc() {
        XCTAssertEqual(ZipWriter.crc32(Data("123456789".utf8)), 0xCBF43926)
    }

    func testUsualTimes() {
        // three Sundays at 8:00–16:00 → usual start 8:00
        let sessions = [0, 7, 14].map { WorkSession(id: Int64($0 + 1), checkIn: day($0).at(8, 0), checkOut: day($0).at(16, 0)) }
        let u = usualTimes(sessions, weekday: 7, today: day(21))
        XCTAssertEqual(u?.start.0, 8)
        XCTAssertEqual(u?.end.0, 16)
        XCTAssertNil(usualTimes(sessions, weekday: 1, today: day(21)))
    }

    // ---------------- evening and night ----------------

    let nov = YearMonth(2026, 11)
    let mon = LocalDate(2026, 11, 2)

    func rate(_ r: Double) -> Profile { var p = Profile(); p.hourlyRate = r; return p }

    func testNightShift_isAFullDayAfter7Hours() {
        let b = PayCalc.forMonth([entry(mon, 22, 8)], settings(), rate(100), month: nov, now: later)
        XCTAssertEqual(b.regularMs, 7 * hour)
        XCTAssertEqual(b.ot125Ms, hour)
        XCTAssertEqual(b.nightShifts, 1)
        XCTAssertEqual(b.pay, 825, accuracy: 0.5)
        let d = PayCalc.forMonth([entry(mon, 15, 8.5)], settings(), rate(100), month: nov, now: later)
        XCTAssertEqual(d.nightShifts, 0)
        XCTAssertEqual(d.ot125Ms, 0)
    }

    func testEveningAndNightRates_percent() {
        var p = rate(100); p.eveningRate = 125; p.nightRate = 150
        let b = PayCalc.forMonth([entry(mon, 14, 10)], settings(), p, month: nov, now: later)
        XCTAssertEqual(b.eveningMs, 6 * hour)
        XCTAssertEqual(b.nightMs, 2 * hour)
        XCTAssertEqual(b.shiftExtra, 250, accuracy: 0.5)
        XCTAssertEqual(b.pay, 700 + 250 + 150 + 250, accuracy: 0.5)
        XCTAssertEqual(PayCalc.forMonth([entry(mon, 14, 10)], settings(), rate(100), month: nov, now: later).shiftExtra, 0)
    }

    func testEveningAndNightRates_amount_andOverlap() {
        var p = rate(50); p.shiftPercent = false; p.eveningRate = 60; p.nightRate = 70
        let b = PayCalc.forMonth([entry(mon, 18, 5)], settings(), p, month: nov, now: later)
        XCTAssertEqual(b.eveningMs, 4 * hour)
        XCTAssertEqual(b.nightMs, hour)
        XCTAssertEqual(b.shiftExtra, 60, accuracy: 0.5)
        XCTAssertEqual(b.pay, 310, accuracy: 0.5)
        var o = rate(50); o.eveningRate = 120; o.eveningTo = 23 * 60; o.nightRate = 150
        let ob = PayCalc.forMonth([entry(mon, 20, 4)], settings(), o, month: nov, now: later)
        XCTAssertEqual(ob.nightMs, 2 * hour)
        XCTAssertEqual(ob.eveningMs, 2 * hour)
    }

    func testMonthlySalary_getsTheNightExtraToo() {
        var p = Profile(); p.monthly = true; p.monthlySalary = 18_200; p.nightRate = 150
        let b = PayCalc.forMonth([entry(mon, 22, 4)], settings(), p, month: nov, now: later)
        XCTAssertEqual(b.shiftExtra, 200, accuracy: 0.5)
        XCTAssertEqual(b.pay, 18_400, accuracy: 0.5)
    }

    func testShiftRates_inBackup() throws {
        var p = Profile(); p.shiftPercent = false; p.eveningFrom = 15 * 60; p.eveningRate = 55; p.nightTo = 7 * 60; p.nightRate = 65
        let c = try DataBackup.parse(DataBackup.toJson([], settings(), p, nil))
        let back = try XCTUnwrap(c.profile)
        XCTAssertFalse(back.shiftPercent)
        XCTAssertEqual(back.eveningFrom, 15 * 60)
        XCTAssertEqual(back.eveningRate, 55)
        XCTAssertEqual(back.nightTo, 7 * 60)
        XCTAssertEqual(back.nightRate, 65)
    }

    // ---------------- the rest day goes by the clock (the same cases as on Android) ----------------

    func testFridayNight_getsTheRestDayRateFromMidnight() {
        let b = PayCalc.forMonth([entry(LocalDate(2026, 11, 6), 22, 8)], settings(), rate(100), month: nov, now: later)
        XCTAssertEqual(b.regularMs, 2 * hour)
        XCTAssertEqual(b.restMs, 5 * hour)
        XCTAssertEqual(b.rest175Ms, hour)
        XCTAssertEqual(b.ot125Ms, 0)
        XCTAssertEqual(b.workDays, 1)
        XCTAssertEqual(b.pay, 1125, accuracy: 0.5)
    }

    func testSaturdayNight_getsTheRestDayRateUntilMidnight() {
        let b = PayCalc.forMonth([entry(LocalDate(2026, 11, 7), 20, 8)], settings(), rate(100), month: nov, now: later)
        XCTAssertEqual(b.restMs, 4 * hour)
        XCTAssertEqual(b.regularMs, 3 * hour)
        XCTAssertEqual(b.ot125Ms, hour)
        XCTAssertEqual(b.pay, 1025, accuracy: 0.5)
    }

    func testNightIntoAHoliday_splitShifts_partTime() {
        var g = settings(); g.daysOff = [LocalDate(2026, 11, 10): .holiday]
        let b = PayCalc.forMonth([entry(LocalDate(2026, 11, 9), 21, 5)], g, rate(100), month: nov, now: later)
        XCTAssertEqual(b.regularMs, 3 * hour)
        XCTAssertEqual(b.restMs, 2 * hour)
        XCTAssertEqual(b.pay, 600, accuracy: 0.5)
        // two entries on one day, given in the wrong order: overtime still starts after 8.6 hours together
        let two = PayCalc.forMonth([entry(mon, 14, 6), entry(mon, 7, 5)], settings(), rate(100), month: nov, now: later)
        XCTAssertEqual(two.regularMs, Int64(8.6 * 3_600_000))
        XCTAssertEqual(two.ot125Ms, 2 * hour)
        XCTAssertEqual(two.totalMs, 11 * hour)
        // half time = 21 h a week: Sun–Wed 5 h each, then Thu 21:00–02:00: 1 h fits, 4 are extra hours
        var half = rate(100); half.jobScope = 50
        let week = (1...4).map { entry(LocalDate(2026, 11, $0), 8, 5) } + [entry(LocalDate(2026, 11, 5), 21, 5)]
        let h = PayCalc.forMonth(week, settings(), half, month: nov, now: later)
        XCTAssertEqual(h.extraMs, 4 * hour)
        XCTAssertEqual(h.regularMs, 25 * hour)
        XCTAssertEqual(h.pay, 2500, accuracy: 0.5)
    }
}
