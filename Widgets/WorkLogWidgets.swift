import WidgetKit
import SwiftUI
import AppIntents
import ActivityKit

@main
struct WorkLogWidgets: WidgetBundle {
    var body: some Widget {
        CheckInWidget()
        TodayGoalWidget()
        WeekWidget()
        MonthWidget()
        EntriesWidget()
        WorkLiveActivity()
        if #available(iOS 18.0, *) { CheckInControl() }
    }
}

// ---------------- timeline ----------------

struct WorkEntry: TimelineEntry {
    let date: Date
    let data: StatusData
}

struct WorkProvider: TimelineProvider {
    func placeholder(in context: Context) -> WorkEntry { WorkEntry(date: Date(), data: StatusData.load()) }

    func getSnapshot(in context: Context, completion: @escaping (WorkEntry) -> Void) {
        Env.applyLanguage()
        completion(WorkEntry(date: Date(), data: StatusData.load()))
    }

    /// While at work: an entry every 5 minutes for the next hour (the timer itself runs live).
    /// Otherwise: refresh at midnight.
    func getTimeline(in context: Context, completion: @escaping (Timeline<WorkEntry>) -> Void) {
        Env.applyLanguage()
        let now = Date()
        let first = StatusData.load(now.ms)
        var entries = [WorkEntry(date: now, data: first)]
        if first.active != nil {
            for i in 1...12 {
                let t = now.addingTimeInterval(Double(i) * 300)
                entries.append(WorkEntry(date: t, data: StatusData.load(t.ms)))
            }
            completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(3600))))
        } else {
            let midnight = Date(ms: LocalDate.today(now).plusDays(1).startMs + 60_000)
            completion(Timeline(entries: entries, policy: .after(midnight)))
        }
    }
}

extension View {
    @ViewBuilder func widgetBackground() -> some View {
        containerBackground(for: .widget) { Color(.systemBackground) }
    }
    func localized() -> some View {
        environment(\.locale, Lang.locale).environment(\.layoutDirection, Lang.layoutDirection)
    }
}

let accent = Color(red: 0x4F / 255, green: 0x46 / 255, blue: 0xE5 / 255)
let goodGreen = Color(red: 0x10 / 255, green: 0xB9 / 255, blue: 0x81 / 255)

// ---------------- check in / out ----------------

struct CheckInWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CheckIn", provider: WorkProvider()) { e in
            CheckInView(d: e.data).widgetBackground().localized()
        }
        .configurationDisplayName(L("widget_checkin_name"))
        .description(L("widget_checkin_desc"))
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct CheckInView: View {
    let d: StatusData
    @Environment(\.widgetFamily) var family

    var todayLine: String {
        let w = d.week
        if w.isWorkDayToday && w.todayTargetMillis > 0 { return L("widget_today_short", formatDuration(w.workedTodayMillis), formatDuration(w.todayTargetMillis)) }
        return L(w.weekDoneBeforeToday ? "today_only" : "widget_today_off", formatDuration(w.workedTodayMillis))
    }

    var timerStart: Date { Date(ms: d.now - d.todayWorked) }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Button(intent: ToggleWorkIntent()) {
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Image(systemName: d.active != nil ? "briefcase.fill" : "play.fill").font(.caption)
                        if d.active != nil {
                            Text(timerStart, style: .timer).font(.system(size: 11, weight: .semibold)).monospacedDigit().multilineTextAlignment(.center)
                        } else {
                            Text(verbatim: shortHours(d.todayWorked)).font(.system(size: 12, weight: .semibold))
                        }
                    }
                }
            }
            .buttonStyle(.plain)
        case .accessoryInline:
            if let a = d.active { Text(verbatim: L("widget_status_on", formatClock(a.checkIn ?? d.now))) }
            else { Text(verbatim: L("widget_status_off")) }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: d.active.map { L("widget_status_on", formatClock($0.checkIn ?? d.now)) } ?? L("widget_status_off")).font(.headline).lineLimit(1)
                if d.active != nil { Text(timerStart, style: .timer).monospacedDigit() }
                Text(verbatim: todayLine).font(.caption).lineLimit(1)
            }
        case .systemMedium:
            HStack(spacing: 14) {
                button.frame(width: 120)
                VStack(alignment: .leading, spacing: 6) {
                    status
                    Text(verbatim: todayLine).font(.caption).foregroundStyle(.secondary)
                    progress(d.week.isWorkDayToday && d.week.todayTargetMillis > 0 ? Double(d.week.workedTodayMillis) / Double(d.week.todayTargetMillis) : 0)
                    Text(verbatim: L("widget_week_line", formatDuration(d.week.workedMillis), formatDuration(d.week.targetMillis))).font(.caption2).foregroundStyle(.secondary)
                }
            }
        default:
            VStack(alignment: .leading, spacing: 6) {
                status
                Spacer(minLength: 0)
                button
            }
        }
    }

    func shortHours(_ ms: Int64) -> String { let m = ms / 60_000; return String(format: "%d:%02d", m / 60, m % 60) }

    var status: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let a = d.active {
                Text(verbatim: L("widget_status_on", formatClock(a.checkIn ?? d.now))).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(timerStart, style: .timer).font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit().foregroundStyle(accent)
            } else {
                Text(verbatim: d.onBreak ? L("take_break") : L("widget_status_off")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(verbatim: formatDuration(d.todayWorked)).font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit()
            }
        }
    }

    @ViewBuilder var button: some View {
        if d.active != nil {
            Button(intent: CheckOutIntent()) {
                Label(L("action_check_out"), systemImage: "rectangle.portrait.and.arrow.right").font(.caption.bold()).frame(maxWidth: .infinity)
            }
            .tint(.red)
        } else {
            Button(intent: CheckInIntent()) {
                Label(L(d.onBreak ? "btn_end_break" : "action_check_in"), systemImage: "play.fill").font(.caption.bold()).frame(maxWidth: .infinity)
            }
            .tint(accent)
        }
    }

    func progress(_ v: Double) -> some View {
        ProgressView(value: min(max(v, 0), 1)).tint(v >= 1 ? goodGreen : accent)
    }
}

// ---------------- today's goal ----------------

struct TodayGoalWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TodayGoal", provider: WorkProvider()) { e in
            TodayGoalView(d: e.data).widgetBackground().localized()
        }
        .configurationDisplayName(L("widget_today_name"))
        .description(L("widget_today_desc"))
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

/// A ring that fills as today's goal is reached (green when done), today's hours inside it.
struct TodayGoalView: View {
    let d: StatusData
    @Environment(\.widgetFamily) var family

    var w: WeekStatus { d.week }
    var goal: Bool { w.isWorkDayToday && w.todayTargetMillis > 0 }
    var fraction: Double { goal ? min(1, Double(w.workedTodayMillis) / Double(w.todayTargetMillis)) : 0 }
    var color: Color { w.todayReached ? goodGreen : accent }

    var status: String {
        if !goal { return L(w.weekDoneBeforeToday ? "week_goal_reached_line" : "day_off") }
        if w.todayReached {
            let extra = w.workedTodayMillis - w.todayTargetMillis
            return extra >= 60_000 ? L("widget_today_extra", formatDuration(extra)) : L("today_goal_reached_line")
        }
        if let at = goalReachedAt(d.sessions, d.settings.goal, now: d.now) {
            return L("widget_today_left_at", formatDurationUp(w.todayLeftMillis), formatClock(at))
        }
        return L("widget_today_left", formatDurationUp(w.todayLeftMillis))
    }

    func ring(_ width: CGFloat) -> some View {
        ZStack {
            Circle().stroke(accent.opacity(0.15), lineWidth: width)
            // from the top, clockwise (counter-clockwise in Hebrew)
            Circle().trim(from: Lang.isHebrew ? 1 - fraction : 0, to: Lang.isHebrew ? 1 : fraction)
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    var center: some View {
        VStack(spacing: 0) {
            Text(verbatim: formatDuration(w.workedTodayMillis)).font(.system(.headline, design: .rounded).weight(.heavy))
                .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
            Text(verbatim: goal ? L("widget_today_of", formatDuration(w.todayTargetMillis)) : L("day_off"))
                .font(.caption2).foregroundStyle(.secondary).minimumScaleFactor(0.7).lineLimit(1)
        }
        .padding(.horizontal, 14)
    }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: fraction) {
                Image(systemName: "target")
            } currentValueLabel: {
                Text(verbatim: shortHours(w.workedTodayMillis)).font(.system(size: 12, weight: .semibold))
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetURL(URL(string: "worklog://today"))
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: L("widget_today_name")).font(.headline).lineLimit(1)
                Text(verbatim: goal ? L("widget_today_short", formatDuration(w.workedTodayMillis), formatDuration(w.todayTargetMillis))
                     : L("widget_today_off", formatDuration(w.workedTodayMillis))).font(.caption).lineLimit(1)
                Gauge(value: fraction) { EmptyView() }.gaugeStyle(.accessoryLinearCapacity)
            }
        case .systemMedium:
            HStack(spacing: 16) {
                ZStack { ring(12); center }.padding(4)
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: L("widget_today_name")).font(.caption.bold()).foregroundStyle(accent)
                    Text(verbatim: status).font(.subheadline.weight(.semibold)).foregroundStyle(w.todayReached ? goodGreen : .primary)
                    Text(verbatim: L("widget_week_line", formatDuration(w.workedMillis), formatDuration(w.targetMillis)))
                        .font(.caption2).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    toggle
                }
            }
            .widgetURL(URL(string: "worklog://today"))
        default:
            VStack(spacing: 6) {
                HStack {
                    Text(verbatim: L("today_goal")).font(.caption.bold()).foregroundStyle(accent).lineLimit(1)
                    Spacer(minLength: 0)
                }
                ZStack { ring(10); center }
                Text(verbatim: status).font(.system(size: 11, weight: .medium)).multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.8).foregroundStyle(w.todayReached ? goodGreen : .primary)
            }
            .widgetURL(URL(string: "worklog://today"))
        }
    }

    func shortHours(_ ms: Int64) -> String { let m = ms / 60_000; return String(format: "%d:%02d", m / 60, m % 60) }

    @ViewBuilder var toggle: some View {
        if d.active != nil {
            Button(intent: CheckOutIntent()) { Label(L("action_check_out"), systemImage: "rectangle.portrait.and.arrow.right").font(.caption.bold()) }
                .tint(.red)
        } else {
            Button(intent: CheckInIntent()) { Label(L("action_check_in"), systemImage: "play.fill").font(.caption.bold()) }
                .tint(accent)
        }
    }
}

// ---------------- the week ----------------

struct WeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Week", provider: WorkProvider()) { e in
            WeekWidgetView(d: e.data).widgetBackground().localized()
        }
        .configurationDisplayName(L("widget_week_name"))
        .description(L("widget_week_desc"))
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

struct WeekWidgetView: View {
    let d: StatusData
    @Environment(\.widgetFamily) var family

    var body: some View {
        let w = d.week
        let pct = w.targetMillis > 0 ? Double(w.workedMillis) / Double(w.targetMillis) : 0
        let today = !w.isWorkDayToday ? L("day_off")
            : w.weekDoneBeforeToday ? L("week_goal_reached_line")
            : w.todayReached ? L("widget_week_today_done", formatDuration(w.workedTodayMillis))
            : L("widget_week_today", formatDuration(w.workedTodayMillis), formatDurationUp(w.todayLeftMillis))
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: L("week_title")).font(.caption.bold()).foregroundStyle(accent)
            Text(verbatim: formatDuration(w.workedMillis)).font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit()
            Text(verbatim: L("week_of_target", formatDuration(w.targetMillis))).font(.caption).foregroundStyle(.secondary)
            ProgressView(value: min(pct, 1)).tint(w.weekReached ? goodGreen : accent)
            if family != .accessoryRectangular { Text(verbatim: today).font(.caption2).lineLimit(2) }
            if family == .systemMedium { bars }
        }
        .widgetURL(URL(string: "worklog://week"))
    }

    var bars: some View {
        let totals = dailyTotals(d.sessions, now: d.now)
        let start = LocalDate(ms: d.now).previousOrSame(d.settings.goal.weekStart)
        let share = Double(max(1, d.settings.goal.dailyShareMillis))
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(0..<7, id: \.self) { i in
                let day = start.plusDays(i)
                let v = Double(totals[day] ?? 0) / share
                VStack(spacing: 2) {
                    Capsule().fill(day == LocalDate(ms: d.now) ? accent : accent.opacity(0.45)).frame(width: 10, height: max(3, 34 * min(v, 1.3)))
                    Text(verbatim: Fmt.weekday(day.dayOfWeek, narrow: true)).font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
        }
        .environment(\.layoutDirection, Lang.layoutDirection)
    }
}

// ---------------- the month ----------------

struct MonthWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Month", provider: WorkProvider()) { e in
            MonthWidgetView(d: e.data).widgetBackground().localized()
        }
        .configurationDisplayName(L("widget_month_name"))
        .description(L("widget_month_desc"))
        .supportedFamilies([.systemSmall, .systemLarge])
    }
}

struct MonthWidgetView: View {
    let d: StatusData
    @Environment(\.widgetFamily) var family

    var body: some View {
        let m = d.month
        let sum = d.sessions.sessions(in: m.month).summarize()
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: Fmt.month(m.month)).font(.caption.bold()).foregroundStyle(accent)
            Text(verbatim: L("widget_month_short", formatDuration(m.workedMillis), formatDuration(m.targetMillis))).font(.headline).monospacedDigit()
            ProgressView(value: m.targetMillis > 0 ? min(1, Double(m.workedMillis) / Double(m.targetMillis)) : 0).tint(m.reached ? goodGreen : accent)
            Text(verbatim: LP("widget_month_summary", sum.workDays, sum.workDays, formatDuration(sum.totalMillis), formatDuration(m.targetMillis)))
                .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            if family == .systemLarge { grid(m.month) }
        }
        .widgetURL(URL(string: "worklog://month"))
    }

    func grid(_ month: YearMonth) -> some View {
        let goal = d.settings.goal
        let totals = dailyTotals(d.sessions, now: d.now)
        let lead = LocalDate.floorMod(month.atDay(1).dayOfWeek - goal.weekStart, 7)
        let cells: [LocalDate?] = Array(repeating: nil, count: lead) + month.days.map { Optional($0) }
        let share = Double(max(1, goal.dailyShareMillis))
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                if let day {
                    let v = min(1, Double(totals[day] ?? 0) / share)
                    Text(verbatim: "\(day.day)").font(.system(size: 10, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .foregroundStyle(v > 0.55 ? Color.white : Color.primary)
                        .background(RoundedRectangle(cornerRadius: 5).fill(v > 0 ? accent.opacity(0.18 + 0.82 * v) : (goal.isOff(day) ? Color.orange.opacity(0.2) : Color.gray.opacity(0.12))))
                } else { Color.clear.frame(minHeight: 26) }
            }
        }
        .environment(\.layoutDirection, Lang.layoutDirection)
    }
}

// ---------------- today's entries ----------------

struct EntriesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Entries", provider: WorkProvider()) { e in
            EntriesWidgetView(d: e.data).widgetBackground().localized()
        }
        .configurationDisplayName(L("widget_entries_name"))
        .description(L("widget_entries_desc"))
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct EntriesWidgetView: View {
    let d: StatusData
    @Environment(\.widgetFamily) var family

    var body: some View {
        let list = d.todaySessions
        let max = family == .systemLarge ? 8 : 3
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: L("widget_entries_title")).font(.caption.bold()).foregroundStyle(accent)
                Spacer()
                Text(verbatim: formatDuration(d.todayWorked)).font(.caption.bold()).monospacedDigit()
            }
            if list.isEmpty { Text(verbatim: L("widget_entries_empty")).font(.caption).foregroundStyle(.secondary) }
            ForEach(list.prefix(max)) { s in
                HStack {
                    Text(verbatim: L("session_range", s.checkIn.map(formatClock) ?? L("time_missing"),
                                     s.checkOut.map(formatClock) ?? (s.isActive(d.now) ? L("session_now") : L("time_missing"))))
                        .font(.caption.monospacedDigit())
                    Spacer()
                    Text(verbatim: s.isComplete || s.isActive(d.now) ? formatDuration(s.duration(d.now)) : L("no_value")).font(.caption.bold().monospacedDigit())
                }
            }
            if list.count > max { Text(verbatim: LP("widget_entries_more", list.count - max)).font(.caption2).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
        }
        .widgetURL(URL(string: "worklog://entries"))
    }
}

// ---------------- Live Activity ----------------

struct WorkLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkActivityAttributes.self) { ctx in
            LiveView(ctx: ctx).padding(16).activityBackgroundTint(Color(.systemBackground).opacity(0.9)).localized()
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(L("tile_at_work"), systemImage: "briefcase.fill").font(.caption).foregroundStyle(accent)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(ctx.state.since, style: .timer).font(.title3.bold()).monospacedDigit().multilineTextAlignment(.trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(verbatim: L("live_today")).font(.caption).foregroundStyle(.secondary)
                        Text(ctx.state.since.addingTimeInterval(-ctx.state.before), style: .timer).font(.caption.bold()).monospacedDigit()
                        Spacer()
                        Button(intent: CheckOutIntent()) { Text(verbatim: L("action_check_out")).font(.caption.bold()) }.tint(.red)
                    }
                }
            } compactLeading: {
                Image(systemName: "briefcase.fill").foregroundStyle(accent)
            } compactTrailing: {
                Text(ctx.state.since, style: .timer).monospacedDigit().frame(maxWidth: 52)
            } minimal: {
                Image(systemName: "briefcase.fill").foregroundStyle(accent)
            }
            .widgetURL(URL(string: "worklog://today"))
        }
    }
}

struct LiveView: View {
    let ctx: ActivityViewContext<WorkActivityAttributes>
    var body: some View {
        VStack(spacing: 8) {
            main
            if ctx.isStale {
                Button(intent: KeepTimerIntent()) {
                    Label(L("live_keep"), systemImage: "arrow.clockwise").font(.caption.bold()).frame(maxWidth: .infinity)
                }
                .tint(accent)
            }
        }
    }

    var main: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: L("notif_at_work_since", formatClock(ctx.state.since.ms)) + (ctx.attributes.job.isEmpty ? "" : " · " + ctx.attributes.job))
                    .font(.caption).foregroundStyle(.secondary)
                Text(ctx.state.since, style: .timer).font(.system(.title, design: .rounded).weight(.bold)).monospacedDigit().foregroundStyle(accent)
                HStack(spacing: 4) {
                    Text(verbatim: L("live_today"))
                    Text(ctx.state.since.addingTimeInterval(-ctx.state.before), style: .timer).monospacedDigit()
                    if let g = ctx.state.goalAt { Text(verbatim: "· " + L("notif_at_work_goal_at", formatClock(g.ms))) }
                    else if ctx.state.goalReached { Text(verbatim: "· " + L("goal_done")) }
                }
                .font(.caption)
            }
            Spacer()
            Button(intent: CheckOutIntent()) {
                Label(L("action_check_out"), systemImage: "rectangle.portrait.and.arrow.right").font(.caption.bold())
            }
            .tint(.red)
        }
    }
}

// ---------------- Control Center (iOS 18) ----------------

@available(iOS 18.0, *)
struct CheckInControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "io.github.on404.worklog.control", provider: AtWorkProvider()) { atWork in
            ControlWidgetToggle(isOn: atWork, action: SetAtWorkIntent()) {
                Label(L("widget_control_name"), systemImage: atWork ? "briefcase.fill" : "briefcase")
            } valueLabel: { on in
                Text(verbatim: on ? L("tile_at_work") : L("tile_not_at_work"))
            }
            .tint(accent)
        }
        .displayName(LocalizedStringResource("widget_control_name"))
        .description(LocalizedStringResource("widget_control_desc"))
    }
}

@available(iOS 18.0, *)
struct AtWorkProvider: ControlValueProvider {
    var previewValue: Bool { false }
    func currentValue() async throws -> Bool {
        Env.applyLanguage()
        return Env.data.work.activeSession() != nil
    }
}
