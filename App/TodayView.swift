import SwiftUI

struct TodayView: View {
    @EnvironmentObject var model: AppModel
    @Binding var showSettings: Bool
    @State private var pickTime = false
    @State private var showPay = false
    @State private var showYear = false
    @State private var fixStale: WorkSession?

    var greeting: String {
        let h = hourMinute(model.now).0
        return L(h < 12 ? "greeting_morning" : h < 18 ? "greeting_afternoon" : "greeting_evening")
    }

    var status: (String, String) {
        if let a = model.active { return (L("status_checked_in_at", formatClock(a.checkIn ?? model.now)), "") }
        if model.onBreak, let last = model.todaySessions.last(where: { $0.checkOut != nil })?.checkOut {
            return (L("status_on_break", formatClock(last)), L("hint_end_break"))
        }
        let done = model.todaySessions.filter { $0.isComplete }.count
        if done > 0 { return (LP("status_checked_out_sessions", done), L("hint_break")) }
        return (L("status_not_checked_in"), L("hint_start"))
    }

    /// A check-in from an earlier day that was never closed.
    var stale: WorkSession? {
        model.sessions.last { $0.hasOnlyCheckIn && !$0.isActive(model.now) && model.now - ($0.checkIn ?? 0) < 14 * 24 * hourMs }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                header
                if let s = stale { staleCard(s) }
                bigButton
                progress
                if !model.todaySessions.isEmpty { todayList }
                if let b = banner { b }
                let lines = model.payLines(YearMonth.now())
                if !lines.isEmpty {
                    Button { showPay = true } label: {
                        Card {
                            ForEach(lines, id: \.self) { Text(verbatim: $0).font(.subheadline).foregroundStyle(.primary) }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("earnings")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(L("app_name"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { showYear = true } label: { Image(systemName: "chart.bar.xaxis") }.accessibilityLabel(L("year_title"))
            }
            ToolbarItem(placement: .topBarTrailing) { SettingsButton(show: $showSettings) }
        }
        .sheet(isPresented: $pickTime) { TimePickSheet().localized() }
        .sheet(isPresented: $showPay) { NavigationStack { PayView() }.localized() }
        .sheet(isPresented: $showYear) { NavigationStack { YearView() }.localized() }
    }

    var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: greeting).font(.title2.bold()).foregroundStyle(.white)
            Text(verbatim: Fmt.longDay(model.today)).font(.subheadline).foregroundStyle(.white.opacity(0.85))
            HStack(spacing: 8) {
                jobChip
                Text(verbatim: status.0).font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(.white.opacity(0.2)))
                    .foregroundStyle(.white)
                    .accessibilityIdentifier("status")
                Spacer(minLength: 0)
                if model.active != nil {
                    Button { model.startBreak() } label: {
                        Label(L("take_break"), systemImage: "cup.and.saucer.fill").font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered).tint(.white)
                    .accessibilityIdentifier("breakButton")
                }
            }
            .padding(.top, 6)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22).fill(Theme.header))
        .padding(.top, 8)
    }

    @ViewBuilder var jobChip: some View {
        if model.profile.hasJobs {
            Menu {
                Picker(L("choose_job"), selection: Binding(get: { model.profile.currentJob }, set: { model.setJob($0) })) {
                    Text(verbatim: L("job_main")).tag(0)
                    ForEach(model.profile.jobs) { j in Text(verbatim: j.name).tag(j.id) }
                }
            } label: {
                Label(model.profile.jobName(model.profile.currentJob, main: L("job_main")), systemImage: "briefcase.fill")
                    .font(.subheadline.weight(.semibold)).lineLimit(1)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(.white.opacity(0.2)))
                    .foregroundStyle(.white)
            }
        }
    }

    var bigButton: some View {
        let active = model.active
        let title = active != nil ? L("btn_check_out") : model.onBreak ? L("btn_end_break") : L("btn_check_in")
        return VStack(spacing: 10) {
            Button { model.mainTapped() } label: {
                ZStack {
                    Circle().fill(active != nil ? AnyShapeStyle(Color(red: 0.93, green: 0.27, blue: 0.33).gradient) : AnyShapeStyle(Theme.header))
                        .shadow(color: Theme.accent.opacity(0.35), radius: 16, y: 8)
                    VStack(spacing: 6) {
                        Image(systemName: active != nil ? "rectangle.portrait.and.arrow.right" : "play.fill").font(.system(size: 30, weight: .bold))
                        Text(verbatim: title).font(.title3.weight(.heavy)).multilineTextAlignment(.center).minimumScaleFactor(0.6)
                        if let a = active {
                            Text(verbatim: formatStopwatch(a.duration(model.now))).font(.system(.title3, design: .rounded).monospacedDigit())
                                .accessibilityIdentifier("stopwatch")
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(20)
                }
                .frame(width: 210, height: 210)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("mainButton")
            .accessibilityLabel(title)
            .contextMenu {
                Button { pickTime = true } label: {
                    Label(L(active == nil ? "pick_check_in_at" : "pick_check_out_at"), systemImage: "clock.arrow.circlepath")
                }
            }
            if !status.1.isEmpty { Text(verbatim: status.1).font(.footnote).foregroundStyle(.secondary) }
            Text(verbatim: L("long_press_hint")).font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8)
    }

    var progress: some View {
        let w = model.week
        let goal = w.isWorkDayToday && w.todayTargetMillis > 0
        let fraction = goal ? min(1, Double(w.workedTodayMillis) / Double(w.todayTargetMillis)) : 0
        let done = w.todayReached || w.weekDoneBeforeToday
        let color = w.todayReached ? Theme.good : Theme.accent
        let status: String = {
            if !w.isWorkDayToday { return L("day_off") }
            if w.weekDoneBeforeToday { return L("week_goal_reached_line") }
            if w.todayReached {
                let extra = w.workedTodayMillis - w.todayTargetMillis
                return extra >= 60_000 ? L("widget_today_extra", formatDuration(extra)) : L("today_goal_reached_line")
            }
            if let at = goalReachedAt(model.sessions, model.goal, now: model.now) {
                return L("widget_today_left_at", formatDurationUp(w.todayLeftMillis), formatClock(at))
            }
            return L("today_left_line", formatDurationUp(w.todayLeftMillis))
        }()
        return Card {
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(Theme.accent.opacity(0.15), lineWidth: 8)
                    // from the top, clockwise (counter-clockwise in Hebrew)
                    Circle().trim(from: Lang.isHebrew ? 1 - fraction : 0, to: Lang.isHebrew ? 1 : fraction)
                        .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if goal {
                        Text(verbatim: L("percent", Int(w.workedTodayMillis * 100 / w.todayTargetMillis)))
                            .font(.system(.subheadline, design: .rounded).weight(.bold)).monospacedDigit()
                    }
                }
                .frame(width: 72, height: 72)
                .environment(\.layoutDirection, .leftToRight)
                .animation(.easeInOut, value: fraction)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: L("today_goal")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    Text(verbatim: goal ? L("today_of_goal", formatDuration(w.workedTodayMillis), formatDuration(w.todayTargetMillis))
                         : L(w.weekDoneBeforeToday ? "today_only" : "today_day_off", formatDuration(w.workedTodayMillis)))
                        .font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                    Text(verbatim: status).font(.subheadline).foregroundStyle(done ? Theme.good : Theme.accent)
                }
                Spacer(minLength: 0)
            }
            Divider()
            HStack {
                Text(verbatim: L("widget_week_line", formatDuration(w.workedMillis), formatDuration(w.targetMillis))).font(.subheadline)
                Spacer()
                Text(verbatim: L("percent", w.targetMillis > 0 ? Int(min(999, w.workedMillis * 100 / w.targetMillis)) : 0))
                    .font(.subheadline.bold()).foregroundStyle(Theme.accent)
            }
            Bar(value: w.targetMillis > 0 ? Double(w.workedMillis) / Double(w.targetMillis) : 0, height: 6)
        }
        .accessibilityIdentifier("todayCard")
    }

    var todayList: some View {
        Card {
            Text(verbatim: L("widget_entries_title")).font(.headline)
            ForEach(model.todaySessions) { s in
                Button { model.editing = EntryDraft(session: s, isNew: false) } label: { SessionRow(session: s, now: model.now) }
                    .buttonStyle(.plain)
            }
        }
    }

    var banner: AnyView? {
        let last = YearMonth.now().plusMonths(-1)
        guard model.today.day <= 10, !model.settings.local.exportedMonths.contains(last.description),
              model.sessions.contains(where: { $0.day.yearMonth == last }) else { return nil }
        return AnyView(Button {
            model.shownMonth = last
            model.tab = .month
        } label: {
            Card {
                HStack {
                    Text(verbatim: L("emoji_report")).font(.title2)
                    Text(verbatim: L("banner_ready", Fmt.month(last))).font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: "chevron.forward").foregroundStyle(.secondary)
                }
            }
        }.buttonStyle(.plain))
    }

    func staleCard(_ s: WorkSession) -> some View {
        Card {
            Text(verbatim: L("stale_title")).font(.headline)
            Text(verbatim: L("stale_msg", Fmt.shortDay(s.day), formatClock(s.checkIn ?? 0))).font(.subheadline)
            Button(L("stale_fix")) { model.editing = EntryDraft(session: s, isNew: false) }.buttonStyle(.borderedProminent).tint(Theme.accent)
        }
    }
}

/// One entry: "08:00 → 16:30 · 8h 30m".
struct SessionRow: View {
    let session: WorkSession
    let now: Int64
    var showDay = false

    var body: some View {
        let s = session
        let from = s.checkIn.map(formatClock) ?? L("time_missing")
        var to = s.checkOut.map(formatClock) ?? (s.isActive(now) ? L("session_now") : L("time_missing"))
        if let i = s.checkIn, let o = s.checkOut, LocalDate(ms: i) != LocalDate(ms: o) { to = L("session_next_day", to) }
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                if showDay { Text(verbatim: Fmt.shortDay(s.day)).font(.caption).foregroundStyle(.secondary) }
                Text(verbatim: L("session_range", from, to)).font(.body.monospacedDigit())
                if !s.isComplete && !s.isActive(now) {
                    Text(verbatim: L(s.hasOnlyCheckIn ? "only_check_in" : "only_check_out")).font(.caption).foregroundStyle(Theme.warn)
                }
                if let n = s.note, !n.isEmpty { Text(verbatim: n).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer()
            Text(verbatim: s.isComplete || s.isActive(now) ? formatDuration(s.duration(now)) : L("no_value"))
                .font(.body.weight(.semibold).monospacedDigit())
                .foregroundStyle(s.isActive(now) ? Theme.accent : .primary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

/// Long-press on the main button: check in or out at another time today.
struct TimePickSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var time = Date()
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                DatePicker(L(model.active == nil ? "pick_check_in" : "pick_check_out"), selection: $time,
                           in: Date().addingTimeInterval(-24 * 3600)...Date().addingTimeInterval(60))
                    .datePickerStyle(.wheel)
                    .environment(\.locale, Lang.locale)
                if let e = error { Text(verbatim: e).foregroundStyle(.red) }
            }
            .navigationTitle(L(model.active == nil ? "pick_check_in_at" : "pick_check_out_at"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("save")) {
                        if let e = model.checkAt(time.ms) { error = e } else { dismiss() }
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
