import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var file: SharedFile?
    @State private var picking: Pick?
    @State private var restore: DataBackup.Contents?
    @State private var importFound: Importer.Result?
    @State private var askPassword: Data?
    @State private var passwordWrong = false
    @State private var typedPassword = ""
    @State private var message: String?
    @State private var showPassword = false
    @State private var notifOff = false

    enum Pick { case restore, importHours }

    var s: SettingsStore.Snapshot { model.settings }

    func set(_ f: @escaping (inout SettingsStore.Snapshot) -> Void) { model.editSettings(f) }

    func num(_ v: Double) -> String { Fmt.plain(v) }

    var body: some View {
        Form {
            weekSection
            notificationSection
            Section(L("settings_section_auto")) {
                NavigationLink { WorkplacesView() } label: {
                    VStack(alignment: .leading) {
                        Text(verbatim: L("auto_title"))
                        Text(verbatim: AutoCheckIn.shared.stateText(s)).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("autoCheckIn")
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: L("settings_widgets"))
                    Text(verbatim: L("settings_widgets_hint")).font(.footnote).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: L("watch_section"))
                    Text(verbatim: L("watch_hint")).font(.footnote).foregroundStyle(.secondary)
                }
            }
            paySection
            leaveSection
            reportSection
            Section(L("settings_section_language")) {
                Picker(L("settings_section_language"), selection: Binding(get: { s.local.language }, set: { model.setLanguage($0) })) {
                    Text(verbatim: L("lang_system")).tag("")
                    Text(verbatim: L("lang_english")).tag("en")
                    Text(verbatim: L("lang_hebrew")).tag("he")
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("language")
            }
            privacySection
            dataSection
        }
        .navigationTitle(L("settings"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("done")) { dismiss() }.accessibilityIdentifier("settingsDone") } }
        .sheet(item: $file) { f in ShareSheet(items: [f.url]) }
        .sheet(isPresented: $showPassword) { BackupPasswordSheet().localized() }
        .fileImporter(isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } }),
                      allowedContentTypes: picking == .importHours ? [.commaSeparatedText, .spreadsheet, .data, .text] : [.json, .data]) { r in
            let kind = picking
            picking = nil
            guard case .success(let url) = r else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { message = L("backup_err_not_backup"); return }
            if kind == .restore { readBackup(data, password: nil) } else { readImport(data) }
        }
        .alert(L("restore_title"), isPresented: Binding(get: { restore != nil }, set: { if !$0 { restore = nil } })) {
            Button(L("restore_replace"), role: .destructive) { applyRestore(replace: true) }
            Button(L("restore_merge")) { applyRestore(replace: false) }
            Button(L("cancel"), role: .cancel) {}
        } message: {
            if let c = restore {
                Text(verbatim: LP("restore_question", c.sessions.count, c.sessions.count, model.sessions.count)
                     + (c.skipped > 0 ? "\n\n" + LP("restore_skipped", c.skipped) : ""))
            }
        }
        .alert(L("import_title"), isPresented: Binding(get: { importFound != nil }, set: { if !$0 { importFound = nil } })) {
            Button(L("import_add")) {
                if let r = importFound {
                    let n = Env.data.work.merge(r.sessions)
                    model.changed()
                    message = LP("import_done", n)
                }
            }
            Button(L("cancel"), role: .cancel) {}
        } message: { Text(verbatim: importFound.map { LP("import_found", $0.sessions.count) } ?? "") }
        .alert(L("backup_password_needed"), isPresented: Binding(get: { askPassword != nil }, set: { if !$0 { askPassword = nil } })) {
            SecureField(L("backup_password"), text: $typedPassword)
            Button(L("restore")) {
                let d = askPassword
                askPassword = nil
                if let d { readBackup(d, password: typedPassword) }
                typedPassword = ""
            }
            Button(L("cancel"), role: .cancel) { typedPassword = "" }
        } message: { Text(verbatim: passwordWrong ? L("backup_password_wrong") : L("backup_password_needed_msg")) }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(L("close"), role: .cancel) {}
        }
        .task {
            let st = await UNUserNotificationCenter.current().notificationSettings()
            notifOff = st.authorizationStatus == .denied
        }
    }

    // ---------------- sections ----------------

    var weekSection: some View {
        Section {
            Stepper(value: Binding(get: { s.goal.weeklyTargetMinutes / 60 }, set: { v in set { $0.goal.weeklyTargetMinutes = min(max(v, 1), 100) * 60 } }), in: 1...100) {
                HStack { Text(verbatim: L("settings_weekly_hours")); Spacer(); Text(verbatim: "\(s.goal.weeklyTargetMinutes / 60)").monospacedDigit() }
            }
            .accessibilityIdentifier("weeklyHours")
            Picker(L("settings_work_days"), selection: Binding(get: { s.goal.workDaysPerWeek }, set: { v in set { $0.goal.workDaysPerWeek = v } })) {
                Text(verbatim: L("days_5")).tag(5)
                Text(verbatim: L("days_6")).tag(6)
            }
            Picker(L("settings_week_starts"), selection: Binding(get: { s.goal.weekStart }, set: { v in set { $0.goal.weekStart = v } })) {
                ForEach([7, 1, 6], id: \.self) { d in Text(verbatim: Fmt.weekdayLong(d)).tag(d) }
            }
            Toggle(L("settings_holidays"), isOn: Binding(get: { s.goal.israeliHolidays }, set: { v in set { $0.goal.israeliHolidays = v } }))
            Text(verbatim: L("settings_preview", s.goal.workDays.map { Fmt.weekday($0) }.joined(separator: " "), formatDuration(s.goal.dailyShareMillis)))
                .font(.footnote).foregroundStyle(.secondary)
            Text(verbatim: L("settings_holidays_hint")).font(.footnote).foregroundStyle(.secondary)
        } header: { Text(verbatim: L("settings_section_week")) }
    }

    var notificationSection: some View {
        Section(L("settings_section_notifications")) {
            if notifOff {
                Button(L("settings_notifications_off") + " — " + L("open_settings")) {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
            }
            Toggle(L("settings_notify"), isOn: Binding(get: { s.goal.notifications }, set: { v in set { $0.goal.notifications = v } }))
            Toggle(L("settings_ongoing"), isOn: Binding(get: { s.goal.ongoingNotification }, set: { v in set { $0.goal.ongoingNotification = v } }))
            Toggle(L("settings_reminder"), isOn: Binding(get: { s.goal.reminderHours > 0 }, set: { v in set { $0.goal.reminderHours = v ? 10 : 0 } }))
            if s.goal.reminderHours > 0 {
                Stepper(value: Binding(get: { s.goal.reminderHours }, set: { v in set { $0.goal.reminderHours = min(max(v, 1), 20) } }), in: 1...20) {
                    HStack { Text(verbatim: L("settings_reminder_hours")); Spacer(); Text(verbatim: "\(s.goal.reminderHours)") }
                }
            }
            Toggle(L("settings_smart"), isOn: Binding(get: { s.profile.smartReminders }, set: { v in set { $0.profile.smartReminders = v } }))
            Text(verbatim: L("settings_smart_hint")).font(.footnote).foregroundStyle(.secondary)
        }
    }

    var paySection: some View {
        Section(L("settings_section_pay")) {
            Picker(L("settings_section_pay"), selection: Binding(get: { s.profile.monthly }, set: { v in set { $0.profile.monthly = v } })) {
                Text(verbatim: L("pay_type_hourly")).tag(false)
                Text(verbatim: L("pay_type_monthly")).tag(true)
            }
            .pickerStyle(.segmented)
            if s.profile.monthly {
                NumberField(title: L("settings_salary"), value: s.profile.monthlySalary, range: 0...10_000_000) { v in set { $0.profile.monthlySalary = v } }
                NumberField(title: L("settings_global"), value: s.profile.globalOvertime, range: 0...1_000_000) { v in set { $0.profile.globalOvertime = v } }
                Text(verbatim: s.profile.monthlySalary > 0
                     ? L("settings_salary_hint", Fmt.money(s.profile.hourValue), num(s.profile.fullMonthHours * Double(s.profile.jobScope) / 100))
                     : L("settings_salary_hint_empty"))
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                NumberField(title: L("settings_rate"), value: s.profile.hourlyRate, range: 0...100_000) { v in set { $0.profile.hourlyRate = v } }
            }
            NavigationLink { JobsView() } label: {
                HStack { Text(verbatim: L("settings_jobs")); Spacer()
                    Text(verbatim: s.profile.hasJobs ? "\(s.profile.jobs.count + 1)" : L("jobs_none")).foregroundStyle(.secondary) }
            }
            NumberField(title: L("settings_scope"), value: Double(s.profile.jobScope), range: 1...100) { v in set { $0.profile.jobScope = Int(v) } }
            if s.profile.jobScope < 100 {
                Text(verbatim: L("settings_scope_hint", num(s.profile.fullWeekHours), num(s.profile.fullWeekHours * Double(s.profile.jobScope) / 100)))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            NumberField(title: L("settings_full_week"), value: s.profile.fullWeekHours, range: 1...80) { v in set { $0.profile.fullWeekHours = v } }
            NumberField(title: L("settings_day_limit"), value: s.profile.dayLimitHours, range: 1...16) { v in set { $0.profile.dayLimitHours = v } }
            Picker(L("settings_rest_day"), selection: Binding(get: { s.profile.restDay }, set: { v in set { $0.profile.restDay = v } })) {
                ForEach([6, 5, 7], id: \.self) { d in Text(verbatim: Fmt.weekdayLong(d)).tag(d) }
            }
            NumberField(title: L("settings_fare"), value: s.profile.travelFare, range: 0...1000) { v in set { $0.profile.travelFare = v } }
            shiftRows
            Text(verbatim: L("settings_pay_hint")).font(.footnote).foregroundStyle(.secondary)
            NavigationLink { PayView() } label: { Text(verbatim: L("pay_tax_title")) }
        }
    }

    /// Evening and night: their hours and their rate (a % of the hour, or an amount per hour).
    @ViewBuilder var shiftRows: some View {
        let p = s.profile
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: L("settings_shift_title")).font(.subheadline.weight(.semibold))
            Picker(L("settings_shift_title"), selection: Binding(get: { p.shiftPercent }, set: { v in set { $0.profile.shiftPercent = v } })) {
                Text(verbatim: L("settings_shift_percent")).tag(true)
                Text(verbatim: L("settings_shift_amount")).tag(false)
            }
            .pickerStyle(.segmented)
        }
        WindowRow(title: L("settings_evening"),
                  from: p.eveningFrom, to: p.eveningTo) { a, b in set { $0.profile.eveningFrom = a; $0.profile.eveningTo = b } }
        NumberField(title: L(p.shiftPercent ? "settings_evening_rate_pct" : "settings_evening_rate_amount"), value: p.eveningRate, range: 0...100_000) { v in
            set { $0.profile.eveningRate = v }
        }
        .id("eve-\(p.shiftPercent)")
        WindowRow(title: L("settings_night"),
                  from: p.nightFrom, to: p.nightTo) { a, b in set { $0.profile.nightFrom = a; $0.profile.nightTo = b } }
        NumberField(title: L(p.shiftPercent ? "settings_night_rate_pct" : "settings_night_rate_amount"), value: p.nightRate, range: 0...100_000) { v in
            set { $0.profile.nightRate = v }
        }
        .id("night-\(p.shiftPercent)")
        Text(verbatim: L("settings_shift_hint")).font(.footnote).foregroundStyle(.secondary)
    }

    var leaveSection: some View {
        Section(L("settings_section_leave")) {
            NumberField(title: L("settings_vac_year"), value: s.profile.vacationPerYear, range: 0...60) { v in set { $0.profile.vacationPerYear = v } }
            DatePicker(L("settings_leave_from"), selection: Binding(
                get: { LocalDate.parse(s.profile.leaveFrom).map { Date(ms: $0.at(12, 0)) } ?? Date() },
                set: { d in set { $0.profile.leaveFrom = LocalDate(ms: d.ms).description } }), in: ...Date(), displayedComponents: .date)
            NumberField(title: L("settings_vac_start"), value: s.profile.vacationStart, range: -365...365) { v in set { $0.profile.vacationStart = v } }
            NumberField(title: L("settings_sick_start"), value: s.profile.sickStart, range: -365...365) { v in set { $0.profile.sickStart = v } }
            if let l = Leave.balance(s.goal, s.profile) {
                Text(verbatim: L("leave_line", Fmt.plain((l.vacation * 10).rounded() / 10), Fmt.plain((l.sick * 10).rounded() / 10))).font(.subheadline.weight(.semibold))
            }
            Text(verbatim: L("settings_leave_hint")).font(.footnote).foregroundStyle(.secondary)
        }
    }

    var reportSection: some View {
        Section(L("settings_section_report")) {
            TextField(L("settings_name"), text: Binding(get: { s.profile.name }, set: { v in set { $0.profile.name = String(v.prefix(80)) } }))
            TextField(L("settings_employer"), text: Binding(get: { s.profile.employer }, set: { v in set { $0.profile.employer = String(v.prefix(80)) } }))
            Toggle(L("settings_weekly_totals"), isOn: Binding(get: { s.profile.weeklyTotals }, set: { v in set { $0.profile.weeklyTotals = v } }))
            Text(verbatim: L("settings_report_hint")).font(.footnote).foregroundStyle(.secondary)
        }
    }

    var privacySection: some View {
        Section(L("settings_section_privacy")) {
            Toggle(L("settings_lock"), isOn: Binding(get: { s.profile.appLock }, set: { v in
                if v && !AppLock.canLock { message = L("lock_needs_screen_lock"); return }
                set { $0.profile.appLock = v }
            }))
            Text(verbatim: L("settings_lock_hint")).font(.footnote).foregroundStyle(.secondary)
            Button { showPassword = true } label: {
                VStack(alignment: .leading) {
                    Text(verbatim: L("settings_backup_password"))
                    Text(verbatim: L(BackupPassword.isSet ? "backup_password_on" : "backup_password_off")).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    var dataSection: some View {
        Section(L("settings_section_data")) {
            Button(L("backup")) {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(DataBackup.fileName())
                do { try BackupFile.bytes().write(to: url, options: .atomic); file = SharedFile(url: url) }
                catch { message = L("backup_failed", error.localizedDescription) }
            }
            .accessibilityIdentifier("backup")
            Button(L("restore")) { picking = .restore }
            if Env.data.canUndoRestore {
                Button(L("undo") + " · " + L("restore")) {
                    if Env.data.undoRestore() { AutoCheckIn.shared.register(); model.changed(); message = L("restore_undone") }
                }
            }
            Button(L("import_title")) { picking = .importHours }
            Toggle(L("settings_auto_backup"), isOn: Binding(get: { s.local.autoBackup }, set: { v in
                set { $0.local.autoBackup = v }
                if v { AutoBackup.runIfDue(force: true) }
            }))
            Text(verbatim: s.local.autoBackup
                 ? (s.local.lastAutoBackup > 0 ? L("auto_backup_last", Fmt.shortDay(LocalDate(ms: s.local.lastAutoBackup))) : L("auto_backup_never"))
                 : L("auto_backup_off"))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    // ---------------- restore and import ----------------

    func readBackup(_ data: Data, password: String?) {
        do {
            restore = try BackupFile.read(data, password: password)
            passwordWrong = false
        } catch let e as BackupFile.NeedPassword {
            passwordWrong = e.wrong
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { askPassword = data }
        } catch let e as DataBackup.BadBackup {
            message = L(e.reason)
        } catch {
            message = L("backup_err_not_backup")
        }
    }

    func applyRestore(replace: Bool) {
        guard let c = restore else { return }
        let n = Env.data.apply(c, replace: replace)
        model.changed()
        AutoCheckIn.shared.register()
        message = Env.data.work.problem ? L("err_not_saved") : LP(replace ? "restore_done_replace" : "restore_done_merge", n)
    }

    func readImport(_ data: Data) {
        do { importFound = try Importer.read(data, inflate: Inflate.raw) }
        catch { message = L("import_failed") }
    }
}

/// A number typed in, saved when it is valid.
struct NumberField: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let save: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            Text(verbatim: title)
            Spacer()
            TextField("0", text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 120)
                .focused($focused)
                .onChange(of: text) { _, t in
                    let v = Double(t.replacingOccurrences(of: ",", with: ".")) ?? (t.isEmpty ? 0 : -.infinity)
                    if range.contains(v) { save(v) }
                }
        }
        .onAppear { text = value == 0 ? "" : Fmt.plain(value).replacingOccurrences(of: ",", with: "") }
    }
}

struct JobsView: View {
    @EnvironmentObject var model: AppModel
    @State private var editing: Job?

    var body: some View {
        List {
            Section { Text(verbatim: L("jobs_explain")).font(.footnote).foregroundStyle(.secondary) }
            Section {
                Text(verbatim: L("job_main"))
                ForEach(model.profile.jobs) { j in
                    Button { editing = j } label: {
                        Text(verbatim: j.hourlyRate > 0 ? L("job_with_rate", j.name, Fmt.money(j.hourlyRate)) : j.name)
                    }
                }
                .onDelete { idx in
                    let ids = idx.map { model.profile.jobs[$0].id }
                    model.editSettings { s in
                        s.profile.jobs.removeAll { ids.contains($0.id) }
                        if ids.contains(s.profile.currentJob) { s.profile.currentJob = 0 }
                    }
                }
                if model.profile.jobs.count < 20 {
                    Button(L("job_add")) { editing = Job(id: (model.profile.jobs.map { $0.id }.max() ?? 0) + 1, name: "", hourlyRate: 0) }
                }
            }
        }
        .navigationTitle(L("settings_jobs"))
        .sheet(item: $editing) { j in JobEditor(job: j).localized() }
    }
}

struct JobEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State var job: Job

    var body: some View {
        NavigationStack {
            Form {
                TextField(L("job_name"), text: $job.name)
                NumberField(title: L("settings_rate"), value: job.hourlyRate, range: 0...100_000) { job.hourlyRate = $0 }
            }
            .navigationTitle(L("job_edit"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("save")) {
                        let j = Job(id: job.id, name: String(job.name.trimmingCharacters(in: .whitespaces).prefix(40)), hourlyRate: job.hourlyRate)
                        guard !j.name.isEmpty else { return }
                        model.editSettings { s in
                            if let i = s.profile.jobs.firstIndex(where: { $0.id == j.id }) { s.profile.jobs[i] = j } else { s.profile.jobs.append(j) }
                        }
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct BackupPasswordSheet: View {
    @Environment(\.dismiss) var dismiss
    @State private var a = ""
    @State private var b = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(L("backup_password"), text: $a)
                    SecureField(L("backup_password_again"), text: $b)
                } footer: { Text(verbatim: L("backup_password_explain")) }
                if let e = error { Text(verbatim: e).foregroundStyle(.red) }
                if BackupPassword.isSet {
                    Button(L("backup_password_remove"), role: .destructive) { BackupPassword.save(nil); dismiss() }
                }
            }
            .navigationTitle(L("settings_backup_password"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("save")) {
                        if a.count < 6 { error = L("backup_password_short"); return }
                        if a != b { error = L("backup_password_mismatch"); return }
                        BackupPassword.save(a)
                        dismiss()
                    }
                }
            }
        }
    }
}

/// A daily window: its start and end time (the end may be after midnight).
struct WindowRow: View {
    let title: String
    let from: Int
    let to: Int
    let save: (Int, Int) -> Void

    func date(_ m: Int) -> Date { Date(ms: LocalDate.today().at(m / 60, m % 60)) }
    func minutes(_ d: Date) -> Int { let (h, m) = hourMinute(d.ms); return h * 60 + m }

    var body: some View {
        HStack {
            Text(verbatim: title)
            Spacer()
            DatePicker(L("settings_shift_from"), selection: Binding(get: { date(from) }, set: { save(minutes($0), to) }), displayedComponents: .hourAndMinute)
                .labelsHidden()
            Text(verbatim: "–")
            DatePicker(L("settings_shift_to"), selection: Binding(get: { date(to) }, set: { save(from, minutes($0)) }), displayedComponents: .hourAndMinute)
                .labelsHidden()
        }
    }
}
