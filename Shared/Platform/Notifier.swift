#if os(iOS)
import Foundation
import UserNotifications
import ActivityKit

/// Local notifications: today's goal reached, "forgot to check out?", smart reminders and
/// automatic check-in. All scheduled ahead, so they arrive while the app is closed.
enum Notifier {
    static let goalId = "goal"
    static let forgotId = "forgot"
    static let smartStartId = "smart-start"
    static let smartEndId = "smart-end"
    static let autoId = "auto"

    static let catCheckOut = "CHECK_OUT"
    static let catForgot = "FORGOT"
    static let catCheckIn = "CHECK_IN"
    static let catAuto = "AUTO"
    static let actCheckOut = "CHECK_OUT_NOW"
    static let actStill = "STILL_WORKING"
    static let actCheckIn = "CHECK_IN_NOW"
    static let actUndo = "UNDO"

    static func registerCategories() {
        let out = UNNotificationAction(identifier: actCheckOut, title: L("action_check_out_now"))
        let still = UNNotificationAction(identifier: actStill, title: L("action_still_working"))
        let inn = UNNotificationAction(identifier: actCheckIn, title: L("action_check_in"))
        let undo = UNNotificationAction(identifier: actUndo, title: L("undo"))
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: catCheckOut, actions: [out], intentIdentifiers: []),
            UNNotificationCategory(identifier: catForgot, actions: [out, still], intentIdentifiers: []),
            UNNotificationCategory(identifier: catCheckIn, actions: [inn], intentIdentifiers: []),
            UNNotificationCategory(identifier: catAuto, actions: [undo], intentIdentifiers: [])
        ])
    }

    static func requestPermission(_ done: @escaping (Bool) -> Void = { _ in }) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { ok, _ in
            DispatchQueue.main.async { done(ok); if ok { reschedule() } }
        }
    }

    static func content(_ title: String, _ body: String, category: String? = nil) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        if let cat = category { c.categoryIdentifier = cat }
        return c
    }

    static func when(_ ms: Int64) -> UNNotificationTrigger {
        UNTimeIntervalNotificationTrigger(timeInterval: max(1, Double(ms - nowMs()) / 1000), repeats: false)
    }

    /// Brings every scheduled notification in line with the data.
    static func reschedule(_ now: Int64 = nowMs()) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [goalId, forgotId, smartStartId, smartEndId])
        let s = StatusData.load(now)
        let goal = s.settings.goal
        let today = LocalDate(ms: now)

        if let active = s.active, let start = active.checkIn {
            center.removeDeliveredNotifications(withIdentifiers: [smartStartId])
            // today's goal
            if goal.notifications, s.settings.local.goalNotifiedDay != today.description,
               let at = goalReachedAt(s.sessions, goal, now: now) {
                let w = computeWeek(s.sessions, goal, now: at)
                let c = content(L("notif_goal_title"),
                                L("notif_goal_text", formatDuration(w.workedTodayMillis), formatDuration(w.todayTargetMillis),
                                  formatDuration(w.workedMillis), formatDuration(w.targetMillis)), category: catCheckOut)
                center.add(UNNotificationRequest(identifier: goalId, content: c, trigger: when(at)))
            }
            // forgot to check out
            if let due = forgotReminderAt(active, hours: goal.reminderHours, snoozedTo: s.settings.local.reminderAt,
                                          snoozedFor: s.settings.local.reminderFor, now: now) {
                let ago = formatDuration(due - start)
                let c = content(L("notif_forgot_title"), L("notif_forgot_text", formatClock(start), ago), category: catForgot)
                center.add(UNNotificationRequest(identifier: forgotId, content: c, trigger: when(due)))
            }
            // smart: "still at work?" an hour after the usual finish
            if s.settings.profile.smartReminders, let u = usualTimes(s.sessions, weekday: today.dayOfWeek, today: today) {
                let at = today.at(u.end.0, u.end.1) + hourMs
                if start < at && at > now {
                    let c = content(L("smart_end_title"), L("smart_end_text", String(format: "%d:%02d", u.end.0, u.end.1)), category: catCheckOut)
                    center.add(UNNotificationRequest(identifier: smartEndId, content: c, trigger: when(at)))
                }
            }
            return
        }
        center.removeDeliveredNotifications(withIdentifiers: [smartEndId, forgotId])
        // smart: "not checked in yet" 30 minutes after the usual start, on the next work day
        guard s.settings.profile.smartReminders else { return }
        for i in 0...7 {
            let d = today.plusDays(i)
            if !goal.workDays.contains(d.dayOfWeek) || goal.isOff(d) { continue }
            if i == 0 && s.sessions.contains(where: { $0.day == d }) { continue }
            guard let u = usualTimes(s.sessions, weekday: d.dayOfWeek, today: today) else { continue }
            let at = d.at(u.start.0, u.start.1) + 30 * 60_000
            if at <= now { continue }
            let c = content(L("smart_start_title"), L("smart_start_text", String(format: "%d:%02d", u.start.0, u.start.1)), category: catCheckIn)
            center.add(UNNotificationRequest(identifier: smartStartId, content: c, trigger: when(at)))
            return
        }
    }

    /// "Still working": ask again in an hour.
    static func snooze(_ now: Int64 = nowMs()) {
        guard let a = Env.data.work.activeSession(now) else { return }
        Env.data.settings.edit { $0.local.reminderAt = now + hourMs; $0.local.reminderFor = a.id }
        reschedule(now)
    }

    /// Shown right away after an automatic check-in or check-out, with Undo.
    static func auto(_ kind: WorkLogData.AutoKind, _ s: WorkSession) {
        let c: UNMutableNotificationContent
        switch kind {
        case .checkedIn:
            // iOS doesn't let an app start the live timer from the background: opening the app does it
            let timer = Env.data.settings.load().goal.ongoingNotification && ActivityAuthorizationInfo().areActivitiesEnabled
            c = content(L("auto_checked_in_title"),
                        L("auto_checked_in_text", formatClock(s.checkIn ?? nowMs())) + (timer ? "\n" + L("auto_tap_for_timer") : ""), category: catAuto)
        case .checkedOut: c = content(L("auto_checked_out_title"),
                                      L("auto_checked_out_text", formatClock(s.checkOut ?? nowMs()), formatDuration(s.duration())), category: catAuto)
        case .resumed: return
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: autoId, content: c, trigger: nil))
    }

    /// Remembers that today's goal notification was shown, so it comes once a day.
    static func markGoalShown() {
        Env.data.settings.edit { $0.local.goalNotifiedDay = LocalDate.today().description }
    }
}
#endif
