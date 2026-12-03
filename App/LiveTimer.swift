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

    /// Starts, updates or ends the Live Activity to match the data.
    static func update() {
        guard Env.isApp else { return }
        let s = StatusData.load()
        let want = s.settings.goal.ongoingNotification && ActivityAuthorizationInfo().areActivitiesEnabled
        let running = Activity<WorkActivityAttributes>.activities
        guard want, let active = s.active else {
            for a in running { Task { await a.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        let st = state(s, active)
        let content = ActivityContent(state: st, staleDate: Date(ms: (active.checkIn ?? s.now) + activeWindowMs))
        if running.isEmpty {
            let job = s.settings.profile.hasJobs ? s.settings.profile.jobName(active.job, main: L("job_main")) : ""
            _ = try? Activity.request(attributes: WorkActivityAttributes(job: job), content: content)
        } else {
            for a in running { Task { await a.update(content) } }
        }
    }
}
