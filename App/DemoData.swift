import Foundation

/// Launch arguments for tests and screenshots (never used otherwise):
/// -demo (fills two months of sample hours), -lang en|he, -tab today|week|month|entries,
/// -report <name> (writes this month's reports into Documents), -reset (empty data).
enum DemoData {
    static var args: [String] { ProcessInfo.processInfo.arguments }
    static var isScreenshotRun: Bool { args.contains("-demo") || args.contains("-reset") || args.contains("-uitest") }

    static func value(_ name: String) -> String? {
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func applyLaunchArguments() {
        let d = Env.data
        if args.contains("-reset") || args.contains("-demo") {
            d.work.replaceAll([])
            d.settings.edit { s in
                s = SettingsStore.Snapshot()
                s.profile.tipsSeen = true
                s.local.notificationsAsked = true
                s.goal.weekStart = 7
                s.goal.israeliHolidays = true
                if args.contains("-demo") {
                    // on a weekend or a holiday too, the screenshots show a work day with its goal
                    let today = LocalDate.today()
                    if !s.goal.workDays.contains(today.dayOfWeek) { s.goal.workDaysPerWeek = 7; s.goal.weeklyTargetMinutes = 60 * 60 }
                    if s.goal.isOff(today) { s.goal.israeliHolidays = false }
                }
            }
        }
        if let l = value("-lang") { d.settings.edit { $0.local.language = l }; Lang.use(l) }
        if args.contains("-demo") { fill(d) }
        if let name = value("-report") {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let p = docs.appendingPathComponent(name).path
            let month = YearMonth.now()
            #if os(iOS)
            let pdf = PdfReport.make(month: month, sessions: d.work.sessions(in: month), labels: .current())
            try? pdf.write(to: URL(fileURLWithPath: p))
            let labels = ReportLabels.current()
            try? SheetExport.csvData(d.work.sessions(in: month), labels).write(to: URL(fileURLWithPath: p + ".csv"))
            try? SheetExport.xlsxData(month, d.work.sessions(in: month), labels).write(to: URL(fileURLWithPath: p + ".xlsx"))
            #endif
        }
    }

    /// Two months of believable hours, today checked in since 8:05.
    static func fill(_ d: WorkLogData) {
        let today = LocalDate.today()
        var list: [WorkSession] = []
        var id: Int64 = 1
        let goal = d.settings.load().goal
        var day = today.yearMonth.plusMonths(-1).atDay(1)
        var n = 0
        while day < today {
            if goal.workDays.contains(day.dayOfWeek) && !goal.isOff(day) {
                let startMin = 7 * 60 + 40 + (n * 17) % 45
                let len = 8 * 60 + (n * 29) % 110 - 20
                let a = day.at(startMin / 60, startMin % 60)
                if n % 6 == 2 {
                    list.append(WorkSession(id: id, checkIn: a, checkOut: a + 4 * hourMs)); id += 1
                    list.append(WorkSession(id: id, checkIn: a + 4 * hourMs + 40 * 60_000, checkOut: a + Int64(len) * 60_000 + 40 * 60_000, note: n % 12 == 2 ? "Client visit" : nil)); id += 1
                } else {
                    list.append(WorkSession(id: id, checkIn: a, checkOut: a + Int64(len) * 60_000)); id += 1
                }
                n += 1
            }
            day = day.plusDays(1)
        }
        let now = nowMs()
        let start = min(today.at(8, 5), max(today.startMs, now - 3 * hourMs))
        if goal.workDays.contains(today.dayOfWeek) && start < now { list.append(WorkSession(id: id, checkIn: start, checkOut: nil)) }
        d.work.replaceAll(list)
        d.settings.edit { s in
            s.profile.name = "Dana Levi"
            s.profile.employer = "Acme Ltd."
            s.profile.hourlyRate = 62
            s.profile.vacationPerYear = 12
            s.profile.leaveFrom = today.yearMonth.plusMonths(-1).atDay(1).description
            s.profile.vacationStart = 6
            s.profile.sickStart = 9
            s.goal.daysOff[today.yearMonth.plusMonths(-1).atDay(12)] = .vacation
            // more spots than an iPhone can watch, to show the warning
            s.local.workplaces = [Workplace(id: 1, name: "Office", spots: [.init(lat: 32.0853, lng: 34.7818), .init(lat: 32.0861, lng: 34.7825)], radius: 150),
                                  Workplace(id: 2, name: "Campus", spots: (0..<10).map { .init(lat: 32.11 + Double($0) / 1000, lng: 34.80) }),
                                  Workplace(id: 3, name: "Hospital", spots: (0..<9).map { .init(lat: 32.08 + Double($0) / 1000, lng: 34.79) })]
        }
        d.pay.save(PayslipData(slips: (1...6).map { m in
            Payslip(id: Int64(m), year: today.year - 1, month: m, employer: "Acme Ltd.", gross: 11_800, tax: 760, points: 2.25)
        }, years: [today.year - 1: TaxYear(year: today.year - 1, points: 2.75)]))
    }
}
