import SwiftUI

struct MonthView: View {
    @EnvironmentObject var model: AppModel
    @Binding var showSettings: Bool
    @State private var dayAction: LocalDate?
    @State private var showReport = false
    @State private var showPay = false

    var m: YearMonth { model.shownMonth }

    var forecast: String {
        let s = model.month(m)
        if s.workDaysInMonth == 0 { return L("month_no_workdays") }
        if s.reached { return s.extraMillis >= 60_000 ? L("month_reached_extra", formatDuration(s.extraMillis)) : L("month_reached") }
        if s.isPastMonth { return L("month_past_short", formatDurationUp(s.leftMillis)) }
        if !s.isCurrentMonth { return "" }
        if s.workDaysAfterToday == 0 { return L("month_forecast_last_day", formatDurationUp(s.leftMillis)) }
        return LP("month_forecast", s.workDaysAfterToday, formatDurationUp(s.leftMillis), formatDurationUp(s.perDayAfterTodayMillis), s.workDaysAfterToday)
    }

    var body: some View {
        let list = model.sessions.sessions(in: m)
        let sum = list.summarize()
        let status = model.month(m)
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    Button { model.shownMonth = m.plusMonths(-1) } label: { Image(systemName: "chevron.backward") }
                        .accessibilityLabel(L("prev_month"))
                    Spacer()
                    Text(verbatim: Fmt.month(m)).font(.title2.bold()).accessibilityIdentifier("monthTitle")
                    Spacer()
                    Button { model.shownMonth = m.plusMonths(1) } label: { Image(systemName: "chevron.forward") }
                        .accessibilityLabel(L("next_month"))
                        .disabled(m >= YearMonth.now())
                }
                .padding(.horizontal, 8)

                HStack(spacing: 12) {
                    stat(L("work_days"), String(sum.workDays), id: "workDays")
                    stat(L("total_hours"), formatDuration(sum.totalMillis), id: "totalHours")
                }

                Card {
                    HeatmapView(month: m, totals: dailyTotals(model.sessions, now: model.now), goal: model.goal, today: model.today) { d in
                        dayAction = d
                    }
                }

                Card {
                    Text(verbatim: L("month_progress_value", formatDuration(status.workedMillis), formatDuration(status.targetMillis))).font(.subheadline.weight(.semibold))
                    Bar(value: status.targetMillis > 0 ? Double(status.workedMillis) / Double(status.targetMillis) : 0, color: status.reached ? Theme.good : Theme.accent)
                    if !forecast.isEmpty { Text(verbatim: forecast).font(.subheadline).foregroundStyle(.secondary) }
                }

                let lines = model.payLines(m)
                if !lines.isEmpty {
                    Button { showPay = true } label: {
                        Card { ForEach(lines, id: \.self) { Text(verbatim: $0).font(.subheadline) } }
                    }.buttonStyle(.plain)
                }

                Button { showReport = true } label: {
                    Label(L("download_pdf"), systemImage: "doc.richtext").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent).tint(Theme.accent)
                .accessibilityIdentifier("reportButton")
                if list.isEmpty {
                    Text(verbatim: L("no_entries_month", Fmt.month(m))).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(L("tab_month"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsButton(show: $showSettings) } }
        .confirmationDialog(dayTitle, isPresented: Binding(get: { dayAction != nil }, set: { if !$0 { dayAction = nil } }), titleVisibility: .visible) {
            if let d = dayAction { dayButtons(d) }
        }
        .sheet(isPresented: $showReport) { ReportSheet(month: m) }
        .sheet(isPresented: $showPay) { NavigationStack { PayView() } }
    }

    var dayTitle: String {
        guard let d = dayAction else { return "" }
        let kind = model.goal.offKind(d).map { "\n" + L($0 == .vacation ? "day_vacation" : $0 == .sick ? "day_sick" : "day_holiday") } ?? ""
        return Fmt.longDay(d) + kind
    }

    @ViewBuilder func dayButtons(_ d: LocalDate) -> some View {
        let kind = model.goal.daysOff[d]
        if d <= model.today {
            Button(L("day_add_entry")) {
                model.editing = EntryDraft(session: WorkSession(id: 0, checkIn: d.at(9, 0), checkOut: d.at(17, 0), job: model.profile.currentJob), isNew: true)
            }
        }
        if kind != .vacation { Button(L("day_mark_vacation")) { model.markDay(d, .vacation) } }
        if kind != .sick { Button(L("day_mark_sick")) { model.markDay(d, .sick) } }
        if kind != .holiday { Button(L("day_mark_holiday")) { model.markDay(d, .holiday) } }
        if kind != nil { Button(L("day_clear"), role: .destructive) { model.markDay(d, nil) } }
        Button(L("cancel"), role: .cancel) {}
    }

    func stat(_ title: String, _ value: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: value).font(.title2.bold()).monospacedDigit().accessibilityIdentifier(id)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(.secondarySystemGroupedBackground)))
    }
}

/// The month as a calendar; each day is coloured by the hours worked. Tap a day for actions.
struct HeatmapView: View {
    let month: YearMonth
    let totals: [LocalDate: Int64]
    let goal: GoalSettings
    let today: LocalDate
    let tap: (LocalDate) -> Void

    var body: some View {
        let first = month.atDay(1)
        let lead = LocalDate.floorMod(first.dayOfWeek - goal.weekStart, 7)
        let cells: [LocalDate?] = Array(repeating: nil, count: lead) + month.days.map { Optional($0) }
        let cols = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
        let share = max(1, goal.dailyShareMillis)
        VStack(spacing: 6) {
            LazyVGrid(columns: cols, spacing: 6) {
                ForEach(0..<7, id: \.self) { i in
                    Text(verbatim: Fmt.weekday(LocalDate.floorMod(goal.weekStart - 1 + i, 7) + 1, narrow: true))
                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, d in
                    if let d = d {
                        let ms = totals[d] ?? 0
                        let off = goal.offKind(d)
                        let level = min(1.0, Double(ms) / Double(share))
                        Button { tap(d) } label: {
                            VStack(spacing: 1) {
                                Text(verbatim: "\(d.day)").font(.caption.weight(d == today ? .heavy : .medium))
                                if ms > 0 { Text(verbatim: Fmt.plain((Double(ms) / 360_000.0).rounded() / 10)).font(.system(size: 9)).opacity(0.85) }
                                else if off != nil { Text(verbatim: off == .vacation ? "🏖" : off == .sick ? "🤒" : "🎉").font(.system(size: 9)) }
                            }
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .foregroundStyle(level > 0.55 ? Color.white : Color.primary)
                            .background(
                                RoundedRectangle(cornerRadius: 8).fill(ms > 0 ? Theme.accent.opacity(0.18 + 0.82 * level) :
                                    (off != nil ? Theme.warn.opacity(0.18) : Color(.tertiarySystemFill)))
                            )
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(d == today ? Theme.accent : .clear, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Fmt.longDay(d) + ", " + formatDuration(ms))
                    } else {
                        Color.clear.frame(minHeight: 40)
                    }
                }
            }
        }
        .accessibilityIdentifier("heatmap")
    }
}

/// Choose the format (and job), then share the report file.
struct ReportSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    let month: YearMonth
    @State private var format: ReportFormat = .pdf
    @State private var job: Int = -1
    @State private var file: SharedFile?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section(L("download_as")) {
                    Picker(L("download_as"), selection: $format) {
                        ForEach(ReportFormat.allCases) { f in Text(verbatim: f.label).tag(f) }
                    }
                    .pickerStyle(.inline).labelsHidden()
                }
                if model.profile.hasJobs {
                    Section(L("report_which_job")) {
                        Picker(L("report_which_job"), selection: $job) {
                            Text(verbatim: L("report_all_jobs")).tag(-1)
                            Text(verbatim: L("job_main")).tag(0)
                            ForEach(model.profile.jobs) { j in Text(verbatim: j.name).tag(j.id) }
                        }
                        .pickerStyle(.inline).labelsHidden()
                    }
                }
                Section {
                    Text(verbatim: L("settings_report_hint")).font(.footnote).foregroundStyle(.secondary)
                }
                if let e = error { Text(verbatim: e).foregroundStyle(.red) }
            }
            .navigationTitle(Fmt.month(month))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("close")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("share")) {
                        if let url = ReportMaker.make(format, month: month, job: job >= 0 ? job : nil) {
                            file = SharedFile(url: url)
                            model.reload()
                        } else { error = L("report_error", "") }
                    }
                    .accessibilityIdentifier("shareReport")
                }
            }
            .sheet(item: $file) { f in ShareSheet(items: [f.url]) }
        }
    }
}
