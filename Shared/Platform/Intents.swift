#if os(iOS)
import AppIntents
import Foundation
import WidgetKit

/// Check in / out from anywhere: widgets, the Live Activity, Control Center, Siri and Shortcuts.
/// They run in the app's process (LiveActivityIntent), so the Live Activity can start and stop.
struct CheckInIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "action_check_in"
    static var description = IntentDescription("tile_desc_in")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        Env.applyLanguage()
        let r = Env.data.checkIn()
        AppSync.changed()
        switch r {
        case .checkedIn(let s): return .result(dialog: IntentDialog(stringLiteral: L("snack_checked_in_plain", formatClock(s.checkIn ?? nowMs()))))
        default:
            let since = Env.data.work.activeSession()?.checkIn ?? nowMs()
            return .result(dialog: IntentDialog(stringLiteral: L("siri_already_in", formatClock(since))))
        }
    }
}

struct CheckOutIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "action_check_out"
    static var description = IntentDescription("action_check_out_now")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        Env.applyLanguage()
        let r = Env.data.checkOut()
        AppSync.changed()
        if case .checkedOut(let s) = r {
            return .result(dialog: IntentDialog(stringLiteral: L("snack_checked_out", formatClock(s.checkOut ?? nowMs()), formatDuration(s.duration()))))
        }
        return .result(dialog: IntentDialog(stringLiteral: L("siri_not_checked_in")))
    }
}

struct ToggleWorkIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "shortcut_toggle"
    static var description = IntentDescription("shortcut_toggle_long")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        Env.applyLanguage()
        let r = Env.data.toggle()
        AppSync.changed()
        switch r {
        case .checkedIn(let s): return .result(dialog: IntentDialog(stringLiteral: L("snack_checked_in_plain", formatClock(s.checkIn ?? nowMs()))))
        case .checkedOut(let s):
            return .result(dialog: IntentDialog(stringLiteral: L("snack_checked_out", formatClock(s.checkOut ?? nowMs()), formatDuration(s.duration()))))
        case .unchanged: return .result(dialog: IntentDialog(stringLiteral: L("siri_not_checked_in")))
        }
    }
}

struct StartBreakIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "take_break"

    func perform() async throws -> some IntentResult {
        Env.applyLanguage()
        _ = Env.data.startBreak()
        AppSync.changed()
        return .result()
    }
}

/// The button on a timer that iOS is about to end: 8 more hours.
struct KeepTimerIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "live_keep"
    static var isDiscoverable = false

    func perform() async throws -> some IntentResult {
        Env.applyLanguage()
        AppSync.renewTimer?()
        return .result()
    }
}

/// "How many hours this week?"
struct WeekHoursIntent: AppIntent {
    static var title: LocalizedStringResource = "shortcut_week_long"

    func perform() async throws -> some IntentResult & ProvidesDialog {
        Env.applyLanguage()
        let w = StatusData.load().week
        return .result(dialog: IntentDialog(stringLiteral: L("siri_week", formatDuration(w.workedMillis), formatDuration(w.targetMillis))))
    }
}

/// The Control Center / Lock Screen button (iOS 18): on = at work.
@available(iOS 18.0, *)
struct SetAtWorkIntent: SetValueIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = "shortcut_toggle"

    @Parameter(title: "tile_at_work")
    var value: Bool

    func perform() async throws -> some IntentResult {
        Env.applyLanguage()
        _ = value ? Env.data.checkIn() : Env.data.checkOut()
        AppSync.changed()
        return .result()
    }
}
#endif
