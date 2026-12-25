#if os(iOS)
import AppIntents
import SwiftUI
import UIKit
import WidgetKit

// The small widgets and the small Live Activity. These are what CarPlay (iOS 26) and StandBy show:
// there the background is gone and they are read from a distance, so [far] makes the type larger.

extension View {
    /// The app's own language and direction. Needed on every sheet too: a sheet takes them from the iPhone,
    /// so Hebrew in the app on an English iPhone was laid out left to right.
    func localized() -> some View {
        environment(\.locale, Lang.locale).environment(\.layoutDirection, Lang.layoutDirection)
    }
}

/// A lighter shade on dark backgrounds, where the app's indigo is hard to read.
let accent = Color(UIColor { $0.userInterfaceStyle == .dark
    ? UIColor(red: 0x81 / 255, green: 0x8C / 255, blue: 0xF8 / 255, alpha: 1)
    : UIColor(red: 0x4F / 255, green: 0x46 / 255, blue: 0xE5 / 255, alpha: 1) })
/// Behind white text.
let accentFill = Color(red: 0x4F / 255, green: 0x46 / 255, blue: 0xE5 / 255)
let goodGreen = Color(red: 0x10 / 255, green: 0xB9 / 255, blue: 0x81 / 255)

/// Check in / out: the time since check-in and one big button (it works on a car's touch screen too).
struct SmallCheckIn: View {
    let d: StatusData
    var far = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: line).font(far ? .subheadline : .caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                Group {
                    if d.active != nil {
                        Text(Date(ms: d.now - d.todayWorked), style: .timer).foregroundStyle(accent)
                    } else {
                        Text(verbatim: formatDuration(d.todayWorked))
                    }
                }
                .font(.system(far ? .largeTitle : .title2, design: .rounded).weight(.bold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            }
            Spacer(minLength: 0)
            button
        }
    }

    var line: String {
        if let a = d.active { return L("widget_status_on", formatClock(a.checkIn ?? d.now)) }
        return d.onBreak ? L("take_break") : L("widget_status_off")
    }

    @ViewBuilder var button: some View {
        if d.active != nil {
            Button(intent: CheckOutIntent()) { label("action_check_out", "rectangle.portrait.and.arrow.right") }.tint(.red)
        } else {
            Button(intent: CheckInIntent()) { label(d.onBreak ? "btn_end_break" : "action_check_in", "play.fill") }.tint(accent)
        }
    }

    func label(_ key: String, _ icon: String) -> some View {
        Label(L(key), systemImage: icon).font(far ? .headline : .caption.bold())
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: far ? 34 : nil)
    }
}

/// Today's goal: the ring, with what is left (and until when) under it.
struct SmallTodayGoal: View {
    let d: StatusData
    var far = false

    var w: WeekStatus { d.week }
    var goal: Bool { w.isWorkDayToday && w.todayTargetMillis > 0 }
    var fraction: Double { goal ? min(1, Double(w.workedTodayMillis) / Double(w.todayTargetMillis)) : 0 }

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

    var body: some View {
        VStack(spacing: 6) {
            if !far {
                HStack {
                    Text(verbatim: L("today_goal")).font(.caption.bold()).foregroundStyle(accent).lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            GoalDial(w: w, fraction: fraction, width: far ? 12 : 10, far: far)
            Text(verbatim: status).font(far ? .subheadline.weight(.semibold) : .system(size: 11, weight: .medium))
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
                .foregroundStyle(w.todayReached ? goodGreen : .primary)
        }
    }
}

/// The ring with the hours inside it, always clear of the ring.
struct GoalDial: View {
    let w: WeekStatus
    let fraction: Double
    let width: CGFloat
    var far = false

    var body: some View {
        GeometryReader { g in
            let side = min(g.size.width, g.size.height)
            ZStack {
                GoalRing(fraction: fraction, done: w.todayReached, width: width)
                GoalCenter(w: w, far: far).frame(width: max(0, side - 2 * width) * 0.84)
            }
            .frame(width: side, height: side)
            .position(x: g.size.width / 2, y: g.size.height / 2)
        }
    }
}

/// The ring itself: from the top, clockwise (counter-clockwise in Hebrew).
struct GoalRing: View {
    let fraction: Double
    let done: Bool
    let width: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(accent.opacity(0.2), lineWidth: width)
            Circle().trim(from: Lang.isHebrew ? 1 - fraction : 0, to: Lang.isHebrew ? 1 : fraction)
                .stroke(done ? goodGreen : accent, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(width / 2)
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct GoalCenter: View {
    let w: WeekStatus
    var far = false

    var body: some View {
        VStack(spacing: 0) {
            Text(verbatim: formatDuration(w.workedTodayMillis)).font(.system(far ? .title3 : .headline, design: .rounded).weight(.heavy))
                .monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
            Text(verbatim: w.isWorkDayToday && w.todayTargetMillis > 0 ? L("widget_today_of", formatDuration(w.todayTargetMillis))
                 : L(w.weekDoneBeforeToday ? "goal_done" : "day_off"))
                .font(far ? .caption : .caption2).foregroundStyle(.secondary).minimumScaleFactor(0.6).lineLimit(1)
        }
    }
}

/// Hours done of the goal, for the week and for the month.
struct SmallTotal: View {
    let title: String
    let worked: Int64
    let target: Int64
    let note: String
    var far = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title).font(far ? .headline : .caption.bold()).foregroundStyle(accent).lineLimit(1).minimumScaleFactor(0.7)
            Text(verbatim: formatDuration(worked)).font(.system(far ? .title : .title2, design: .rounded).weight(.bold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(verbatim: L("week_of_target", formatDuration(target))).font(far ? .subheadline : .caption).foregroundStyle(.secondary).lineLimit(1)
            ProgressView(value: target > 0 ? min(1, Double(worked) / Double(target)) : 0).tint(target > 0 && worked >= target ? goodGreen : accent)
            Text(verbatim: note).font(far ? .footnote : .caption2).lineLimit(2).minimumScaleFactor(0.7)
        }
    }
}

/// The live timer in CarPlay's Dashboard and in the Apple Watch's Smart Stack.
struct SmallLive: View {
    let state: WorkActivityAttributes.ContentState
    let job: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label { Text(verbatim: L("tile_at_work") + (job.isEmpty ? "" : " · " + job)).lineLimit(1) } icon: { Image(systemName: "briefcase.fill") }
                .font(.caption.weight(.semibold)).foregroundStyle(accent)
            Text(state.since, style: .timer).font(.system(.title, design: .rounded).weight(.bold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            if let g = state.goalAt {
                Text(verbatim: L("live_goal_at", formatClock(g.ms))).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            } else if state.goalReached {
                Text(verbatim: L("today_goal_reached_line")).font(.caption).foregroundStyle(goodGreen).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
