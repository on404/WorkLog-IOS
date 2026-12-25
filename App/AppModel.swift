import SwiftUI
import Combine

/// The app's state for the screens: entries and settings, refreshed whenever the data changes
/// (here, from a widget, Siri, the watch or automatic check-in).
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var sessions: [WorkSession] = []
    @Published private(set) var settings = SettingsStore.Snapshot()
    @Published var now: Int64 = nowMs()
    @Published var shownMonth: YearMonth = .now()
    @Published var toast: Toast?
    @Published var editing: EntryDraft?
    @Published var langTick = 0
    @Published var tab: Tab = .today

    enum Tab: Hashable { case today, week, month, entries }

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let text: String
        var undo: (() -> Void)? = nil
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }

    private var timer: AnyCancellable?
    private var observer: NSObjectProtocol?
    let data = Env.data

    init() {
        reload()
        switch DemoData.value("-tab") {
        case "week": tab = .week
        case "month": tab = .month
        case "entries": tab = .entries
        default: break
        }
        observer = NotificationCenter.default.addObserver(forName: AppSync.didChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
        timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            guard let self else { return }
            if self.active != nil || self.now / 60_000 != nowMs() / 60_000 { self.now = nowMs() }
        }
    }

    func reload() {
        sessions = data.work.all()
        settings = data.settings.load()
        now = nowMs()
    }

    var goal: GoalSettings { settings.goal }
    var profile: Profile { settings.profile }
    var active: WorkSession? { sessions.activeSession(now) }
    var onBreak: Bool { active == nil && profile.onBreak }
    var today: LocalDate { LocalDate(ms: now) }
    var week: WeekStatus { computeWeek(sessions, goal, now: now) }
    var todaySessions: [WorkSession] { sessions.filter { $0.day == today } }
    func month(_ m: YearMonth) -> MonthStatus { computeMonth(sessions, goal, month: m, now: now) }
    var jobMainName: String { L("job_main") }

    // ---------------- actions ----------------

    func changed() {
        AppSync.changed()
        reload()
    }

    func show(_ text: String, undo: (() -> Void)? = nil) {
        toast = Toast(text: text, undo: undo)
        let id = toast?.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.toast?.id == id { self?.toast = nil }
        }
    }

    /// Says what was done, or that it could not be saved.
    private func done(_ text: String, undo: (() -> Void)? = nil) {
        if data.work.problem || data.settings.problem { show(L("err_not_saved")) } else { show(text, undo: undo) }
    }

    func mainButton() {
        let t = nowMs()
        switch data.toggle(t) {
        case .checkedIn(let s):
            show(onBreakBefore ? L("snack_break_over", formatClock(s.checkIn ?? t)) : L("snack_checked_in", formatClock(s.checkIn ?? t)))
        case .checkedOut(let s):
            show(L("snack_checked_out", formatClock(s.checkOut ?? t), formatDuration(s.duration())))
        case .unchanged: if data.work.problem { show(L("err_not_saved")) }
        }
        onBreakBefore = false
        changed()
    }

    private var onBreakBefore = false

    func mainTapped() {
        onBreakBefore = onBreak
        mainButton()
    }

    func startBreak() {
        let t = nowMs()
        if case .checkedOut = data.startBreak(t) { show(L("snack_break_started", formatClock(t))) }
        changed()
    }

    /// Long-press: check in or out at another time today.
    func checkAt(_ ms: Int64) -> String? {
        if ms > nowMs() + 60_000 { return L(active == nil ? "err_in_future" : "err_out_future") }
        if let a = active {
            guard let start = a.checkIn, ms > start else { return L("err_out_after_in", formatClock(a.checkIn ?? 0)) }
            var s = a
            s.checkOut = ms
            data.work.update(s)
            if data.work.problem { return L("err_not_saved") }
            show(L("snack_checked_out", formatClock(ms), formatDuration(s.duration())))
        } else {
            let joined = data.work.addCheckInOnly(ms, job: profile.currentJob)
            if data.work.problem { return L("err_not_saved") }
            show(joined ? L("snack_in_joined_today", formatClock(ms)) : L("snack_checked_in_plain", formatClock(ms)))
            if profile.onBreak { data.settings.edit { $0.profile.onBreak = false } }
        }
        changed()
        return nil
    }

    /// A new entry for a day: 9:00–17:00, or up to now when that is still in the future today.
    func newDraft(_ d: LocalDate) -> EntryDraft {
        let now = nowMs() / 60_000 * 60_000
        var a = d.at(9, 0), b: Int64? = d.at(17, 0)
        if a > now { a = max(d.startMs, now - hourMs) }
        if let x = b, x > now { b = now > a ? now : nil }
        return EntryDraft(session: WorkSession(id: 0, checkIn: a, checkOut: b, job: profile.currentJob), isNew: true)
    }

    func delete(_ s: WorkSession) {
        data.work.delete(s.id)
        changed()
        done(L("entry_deleted")) { [weak self] in
            self?.data.work.putBack(s)
            self?.changed()
        }
    }

    func save(_ s: WorkSession) {
        data.work.put(s)
        changed()
        done(L("entry_saved", Fmt.shortDay(s.day)))
    }

    func markDay(_ d: LocalDate, _ kind: DayOff?) {
        data.settings.edit { s in
            if let k = kind { s.goal.daysOff[d] = k } else { s.goal.daysOff.removeValue(forKey: d) }
        }
        changed()
        done(kind == nil ? L("day_cleared") : L("day_marked"))
    }

    func editSettings(_ f: (inout SettingsStore.Snapshot) -> Void) {
        data.settings.edit(f)
        if data.settings.problem { show(L("err_not_saved")) }
        changed()
    }

    func setLanguage(_ code: String) {
        editSettings { $0.local.language = code }
        Lang.use(code)
        Notifier.registerCategories()
        langTick += 1
    }

    func setJob(_ id: Int) { editSettings { $0.profile.currentJob = id } }

    /// Earnings / overtime / leave lines for a month (app only, never in the report).
    func payLines(_ m: YearMonth) -> [String] {
        let p = profile
        let b = PayCalc.forMonth(sessions, goal, p, month: m, now: now)
        var lines: [String] = []
        if p.hasPay { lines.append(L(p.monthly ? "pay_estimate" : "earnings", Fmt.money(b.pay.rounded()))) }
        if b.overtimeMs >= 60_000 { lines.append(L("month_overtime", formatDuration(b.ot125Ms + b.rest175Ms), formatDuration(b.ot150Ms + b.rest200Ms))) }
        if p.monthly && p.globalOvertime > 0 && b.globalShortfall >= 1 { lines.append(L("global_short", Fmt.money(b.globalShortfall.rounded()))) }
        if p.jobScope < 100, let sc = b.actualScope { lines.append(L("pay_scope", sc, p.jobScope)) }
        if p.travelFare > 0 && b.workDays > 0 { lines.append(L("pay_travel", b.workDays, Fmt.money(PayCalc.travel(b, p)))) }
        if m == YearMonth.now(), let l = Leave.balance(goal, p) {
            lines.append(L("leave_line", Fmt.plain((l.vacation * 10).rounded() / 10), Fmt.plain((l.sick * 10).rounded() / 10)))
        }
        return lines
    }
}

/// An entry being added or changed.
struct EntryDraft: Identifiable {
    let id = UUID()
    var session: WorkSession
    var isNew: Bool
}
