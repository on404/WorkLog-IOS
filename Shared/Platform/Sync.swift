import Foundation
import WidgetKit
#if os(iOS)
import ActivityKit
#endif

/// One place that brings everything up to date after entries or settings change:
/// widgets, the Control Center button, the Live Activity, notifications and the watch.
enum AppSync {
    /// Extra work the app adds (the watch, automatic backup), run after every change.
    nonisolated(unsafe) static var hooks: [() -> Void] = []

    /// Starts the Live Activity again for another 8 hours (set by the app).
    nonisolated(unsafe) static var renewTimer: (() -> Void)?

    static func changed() {
        WidgetCenter.shared.reloadAllTimelines()
        #if os(iOS)
        if #available(iOS 18.0, *) { ControlCenter.shared.reloadAllControls() }
        Notifier.reschedule()
        #endif
        hooks.forEach { $0() }
        NotificationCenter.default.post(name: AppSync.didChange, object: nil)
    }

    static let didChange = Notification.Name("WorkLogDataChanged")
}

/// What widgets show: computed once from the data.
struct StatusData {
    let now: Int64
    let sessions: [WorkSession]
    let settings: SettingsStore.Snapshot
    let active: WorkSession?
    let week: WeekStatus
    let month: MonthStatus
    let todayWorked: Int64

    static func load(_ now: Int64 = nowMs()) -> StatusData {
        let d = Env.data
        let sessions = d.work.all()
        let s = d.settings.load()
        let week = computeWeek(sessions, s.goal, now: now)
        return StatusData(now: now, sessions: sessions, settings: s, active: sessions.activeSession(now), week: week,
                        month: computeMonth(sessions, s.goal, month: YearMonth.now(Date(ms: now)), now: now),
                        todayWorked: week.workedTodayMillis)
    }

    var onBreak: Bool { active == nil && settings.profile.onBreak }
    var todaySessions: [WorkSession] { sessions.filter { $0.day == LocalDate(ms: now) } }
}

#if os(iOS)
/// The Live Activity shown on the Lock Screen and in the Dynamic Island while at work.
struct WorkActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// When this session started.
        var since: Date
        /// Worked today before this session (to show today's total).
        var before: TimeInterval
        /// When today's goal is reached (nil: no goal today, or reached).
        var goalAt: Date?
        var goalReached: Bool
    }
    var job: String
    /// When this Live Activity (not the work) started: iOS ends it 8 hours later.
    var started: Date? = nil
}

#endif
