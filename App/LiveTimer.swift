import Foundation
import ActivityKit

/// The Live Activity shown on the Lock Screen and in the Dynamic Island while at work
/// (started from the app's process: the app, or an intent from a widget or Siri).
enum LiveTimer {
    static func state(_ s: StatusData, _ active: WorkSession) -> WorkActivityAttributes.ContentState {
        let since = Date(ms: active.checkIn ?? s.now)
        let before = Double(max(0, s.todayWorked - active.duration(s.now))) / 1000
        let goalAt = goalReachedAt(s.sessions, s.settings.goal, now: s.now).map { Date(ms: $0) }
        return .init(since: since, before: before, goalAt: goalAt, goalReached: s.week.todayReached)
    }

    /// iOS ends a Live Activity after 8 hours, whatever the app does; only a new one goes on. A new one can start only
    /// while the app is open or from a button (a widget, the timer itself, Siri), not in the background.
    static let renewAfter: TimeInterval = 4 * 3600
    /// From here on the timer offers a button to keep it going.
    static let offerAfter: TimeInterval = 7 * 3600

    /// Starts, updates or ends the Live Activity to match the data. [renew]: start a new one even if one is running.
    static func update(renew: Bool = false) {
        guard Env.isApp, !Env.data.isLocked else { return }
        let s = StatusData.load()
        let want = s.settings.goal.ongoingNotification && ActivityAuthorizationInfo().areActivitiesEnabled
        let all = Activity<WorkActivityAttributes>.activities
        guard want, let active = s.active else {
            for a in all { Task { await a.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        let st = state(s, active)
        let running = all.filter { $0.activityState == .active || $0.activityState == .stale }
        let oldest = running.map { $0.attributes.started ?? .distantPast }.min()
        if renew || oldest.map({ Date().timeIntervalSince($0) >= renewAfter }) ?? true {
            let now = Date()
            let job = s.settings.profile.hasJobs ? s.settings.profile.jobName(active.job, main: L("job_main")) : ""
            let content = ActivityContent(state: st, staleDate: now.addingTimeInterval(offerAfter))
            // the old one goes only when the new one is there: in the background iOS says no
            if (try? Activity.request(attributes: WorkActivityAttributes(job: job, started: now), content: content)) != nil {
                for a in all { Task { await a.end(nil, dismissalPolicy: .immediate) } }
                return
            }
        }
        for a in running {
            let content = ActivityContent(state: st, staleDate: a.attributes.started?.addingTimeInterval(offerAfter))
            Task { await a.update(content) }
        }
    }
}
