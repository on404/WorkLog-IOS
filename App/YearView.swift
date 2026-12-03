import SwiftUI
import Charts

/// The year at a glance: hours per month, totals, the longest day, overtime and days off.
struct YearView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var year = LocalDate.today().year

    struct MonthBar: Identifiable {
        let month: Int
        let label: String
        let hours: Double
        var id: Int { month }
    }

    var body: some View {
        let list = model.sessions.filter { $0.day.year == year && ($0.isComplete || $0.isActive(model.now)) }
        let totals = dailyTotals(list, now: model.now)
        let total = totals.values.reduce(0, +)
        let bars = (1...12).map { m in
            MonthBar(month: m, label: Fmt.date(YearMonth(year, m).atDay(1), "MMM"),
                     hours: Double(totals.filter { $0.key.month == m }.values.reduce(0, +)) / 3_600_000)
        }
        let longest = totals.max { $0.value < $1.value }
        let off = model.goal.daysOff.filter { $0.key.year == year }
        let pays = (1...12).map { PayCalc.forMonth(model.sessions, model.goal, model.profile, month: YearMonth(year, $0), now: model.now) }
        let overtime = pays.reduce(Int64(0)) { $0 + $1.overtimeMs }
        let pay = pays.enumerated().filter { i, p in p.totalMs > 0 || (model.profile.monthly && YearMonth(year, i + 1) <= YearMonth.now()) }.reduce(0.0) { $0 + $1.1.pay }
        List {
            Section {
                HStack {
                    Button { year -= 1 } label: { Image(systemName: "chevron.backward") }.buttonStyle(.borderless).accessibilityLabel(L("prev_year"))
                    Spacer()
                    Text(verbatim: String(year)).font(.title2.bold())
                    Spacer()
                    Button { year += 1 } label: { Image(systemName: "chevron.forward") }.buttonStyle(.borderless)
                        .disabled(year >= LocalDate.today().year).accessibilityLabel(L("next_year"))
                }
            }
            if total == 0 {
                Text(verbatim: L("year_empty")).foregroundStyle(.secondary)
            } else {
                Section {
                    Chart(bars) { b in
                        BarMark(x: .value("m", b.label), y: .value("h", b.hours)).foregroundStyle(Theme.accent.gradient).cornerRadius(4)
                    }
                    .frame(height: 200)
                    .environment(\.layoutDirection, .leftToRight)
                }
                Section {
                    Text(verbatim: L("year_total", formatDuration(total))).font(.headline)
                    Text(verbatim: L("year_days", totals.count))
                    Text(verbatim: L("year_average", formatDuration(total / Int64(max(1, totals.count)))))
                    if let l = longest { Text(verbatim: L("year_longest", formatDuration(l.value), Fmt.shortDay(l.key))) }
                    if overtime >= 60_000 { Text(verbatim: L("year_overtime", formatDuration(overtime))) }
                    if model.profile.hasPay { Text(verbatim: L("year_pay", Fmt.money(pay.rounded()))) }
                    Text(verbatim: L("year_off", off.values.filter { $0 == .vacation }.count, off.values.filter { $0 == .sick }.count))
                }
            }
        }
        .navigationTitle(L("year_title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("done")) { dismiss() } } }
    }
}
