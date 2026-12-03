import WidgetKit
import SwiftUI

/// Watch face complications: at work (with a live timer) or today's hours.
@main
struct WatchComplications: WidgetBundle {
    var body: some Widget { WorkComplication() }
}

struct ComplicationEntry: TimelineEntry {
    let date: Date
    let data: StatusData
}

struct ComplicationProvider: TimelineProvider {
    func placeholder(in context: Context) -> ComplicationEntry { ComplicationEntry(date: Date(), data: StatusData.load()) }
    func getSnapshot(in context: Context, completion: @escaping (ComplicationEntry) -> Void) {
        Env.applyLanguage()
        completion(ComplicationEntry(date: Date(), data: StatusData.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ComplicationEntry>) -> Void) {
        Env.applyLanguage()
        let now = Date()
        let d = StatusData.load(now.ms)
        let next = d.active != nil ? now.addingTimeInterval(15 * 60) : Date(ms: LocalDate.today(now).plusDays(1).startMs + 60_000)
        completion(Timeline(entries: [ComplicationEntry(date: now, data: d)], policy: .after(next)))
    }
}

struct WorkComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WorkComplication", provider: ComplicationProvider()) { e in
            ComplicationView(d: e.data).containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName(L("widget_checkin_name"))
        .description(L("widget_checkin_desc"))
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct ComplicationView: View {
    let d: StatusData
    @Environment(\.widgetFamily) var family

    var start: Date { Date(ms: d.now - d.todayWorked) }
    func short(_ ms: Int64) -> String { let m = ms / 60_000; return String(format: "%d:%02d", m / 60, m % 60) }

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: d.active != nil ? "briefcase.fill" : "briefcase").font(.caption2)
                    if d.active != nil { Text(start, style: .timer).font(.system(size: 11, weight: .semibold)).monospacedDigit().multilineTextAlignment(.center) }
                    else { Text(verbatim: short(d.todayWorked)).font(.system(size: 12, weight: .semibold)) }
                }
            }
        case .accessoryCorner:
            Image(systemName: d.active != nil ? "briefcase.fill" : "briefcase")
                .widgetLabel { d.active != nil ? Text(start, style: .timer) : Text(verbatim: short(d.todayWorked)) }
        case .accessoryInline:
            if let a = d.active { Text(verbatim: L("widget_status_on", formatClock(a.checkIn ?? d.now))) } else { Text(verbatim: L("widget_status_off")) }
        default:
            VStack(alignment: .leading) {
                Text(verbatim: d.active.map { L("widget_status_on", formatClock($0.checkIn ?? d.now)) } ?? L("widget_status_off")).font(.headline).lineLimit(1)
                if d.active != nil { Text(start, style: .timer).monospacedDigit() }
                Text(verbatim: L("widget_week_line", formatDuration(d.week.workedMillis), formatDuration(d.week.targetMillis))).font(.caption2).lineLimit(1)
            }
        }
    }
}
