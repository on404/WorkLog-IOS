import SwiftUI
import Charts

struct WeekView: View {
    @EnvironmentObject var model: AppModel
    @Binding var showSettings: Bool

    struct DayBar: Identifiable {
        let date: LocalDate
        let label: String
        let hours: Double
        let isToday: Bool
        let off: Bool
        var id: Int { date.epochDay }
    }

    var bars: [DayBar] {
        let w = model.week
        let totals = dailyTotals(model.sessions, now: model.now)
        let start = model.today.previousOrSame(model.goal.weekStart)
        return (0..<7).map { i in
            let d = start.plusDays(i)
            return DayBar(date: d, label: Fmt.weekday(d.dayOfWeek), hours: Double(totals[d] ?? 0) / 3_600_000.0,
                          isToday: d == model.today, off: !model.goal.workDays.contains(d.dayOfWeek) || model.goal.isOff(d) || d < w.weekStart || d > w.weekEnd)
        }
    }

    var forecast: String {
        let w = model.week
        if w.workDaysInWeek == 0 { return L("forecast_no_workdays") }
        if w.weekReached { return w.extraMillis >= 60_000 ? L("forecast_reached_extra", formatDuration(w.extraMillis)) : L("forecast_reached") }
        if w.workDaysAfterToday.isEmpty { return L("forecast_last_day", formatDurationUp(w.weekLeftMillis), formatDuration(w.targetMillis)) }
        return LP("forecast_days", w.workDaysAfterToday.count, formatDurationUp(w.weekLeftMillis),
                  formatDurationUp(w.perDayAfterTodayMillis), w.workDaysAfterToday.count)
    }

    var subtitle: String {
        let w = model.week
        let range = "\(Fmt.shortDay(w.weekStart)) – \(Fmt.shortDay(w.weekEnd))"
        if w.isPartial { return LP("week_subtitle_partial", w.workDaysInWeek, range, w.workDaysInWeek, w.workDaysPerWeek) }
        return L("week_subtitle", range, LP("day_sessions", model.sessions.filter { $0.day >= w.weekStart && $0.day <= w.weekEnd }.count))
    }

    var body: some View {
        let w = model.week
        ScrollView {
            VStack(spacing: 16) {
                Card {
                    Text(verbatim: subtitle).font(.subheadline).foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: formatDuration(w.workedMillis)).font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.5).layoutPriority(1)
                            .accessibilityIdentifier("weekTotal")
                        Text(verbatim: L("week_of_target", formatDuration(w.targetMillis))).font(.title3).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Bar(value: w.targetMillis > 0 ? Double(w.workedMillis) / Double(w.targetMillis) : 0, color: w.weekReached ? Theme.good : Theme.accent, height: 12)
                    Text(verbatim: forecast).font(.subheadline).padding(.top, 4)
                }
                Card {
                    Chart(bars) { b in
                        BarMark(x: .value("day", b.label), y: .value("h", b.hours))
                            .foregroundStyle(b.isToday ? Theme.accent : (b.off ? Color.gray.opacity(0.45) : Theme.accent.opacity(0.55)))
                            .cornerRadius(6)
                            .annotation(position: .top) {
                                if b.hours > 0 { Text(verbatim: Fmt.plain((b.hours * 10).rounded() / 10)).font(.caption2).foregroundStyle(.secondary) }
                            }
                        if model.goal.dailyShareMillis > 0 {
                            RuleMark(y: .value("goal", Double(model.goal.dailyShareMillis) / 3_600_000.0))
                                .foregroundStyle(Theme.warn.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        }
                    }
                    .chartYAxis { AxisMarks(position: .leading) }
                    .frame(height: 220)
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityIdentifier("weekChart")
                }
                Card {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: L("today_goal")).font(.caption).foregroundStyle(.secondary)
                            Text(verbatim: w.weekDoneBeforeToday ? L("no_value") : (w.isWorkDayToday ? formatDuration(w.todayTargetMillis) : L("day_off"))).font(.title3.bold())
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(verbatim: L("left_today")).font(.caption).foregroundStyle(.secondary)
                            Text(verbatim: !w.isWorkDayToday ? L("no_value") : (w.todayReached || w.weekDoneBeforeToday ? L("goal_done") : formatDurationUp(w.todayLeftMillis)))
                                .font(.title3.bold()).foregroundStyle(w.todayReached || w.weekDoneBeforeToday ? Theme.good : .primary)
                        }
                    }
                }
                Card {
                    ForEach(bars.filter { !$0.off || $0.hours > 0 }) { b in
                        HStack {
                            Text(verbatim: Fmt.shortDay(b.date)).fontWeight(b.isToday ? .bold : .regular)
                            if let k = model.goal.offKind(b.date) {
                                Text(verbatim: L(k == .vacation ? "day_vacation" : k == .sick ? "day_sick" : "day_holiday"))
                                    .font(.caption).padding(.horizontal, 8).padding(.vertical, 2)
                                    .background(Capsule().fill(Theme.warn.opacity(0.2)))
                            }
                            Spacer()
                            Text(verbatim: formatDuration(Int64(b.hours * 3_600_000))).monospacedDigit()
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(L("week_title"))
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsButton(show: $showSettings) } }
    }
}
