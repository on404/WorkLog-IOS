import AppIntents

/// Siri and Shortcuts: "Check in with Work Log", "Check out with Work Log", "My hours this week".
struct WorkLogShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CheckInIntent(), phrases: [
            "Check in with \(.applicationName)",
            "Start work in \(.applicationName)",
            "I'm at work \(.applicationName)"
        ], shortTitle: "action_check_in", systemImageName: "play.fill")
        AppShortcut(intent: CheckOutIntent(), phrases: [
            "Check out with \(.applicationName)",
            "Finish work in \(.applicationName)"
        ], shortTitle: "action_check_out", systemImageName: "rectangle.portrait.and.arrow.right")
        AppShortcut(intent: ToggleWorkIntent(), phrases: [
            "Check in or out with \(.applicationName)"
        ], shortTitle: "shortcut_toggle", systemImageName: "arrow.left.arrow.right")
        AppShortcut(intent: WeekHoursIntent(), phrases: [
            "My hours this week in \(.applicationName)",
            "How many hours this week in \(.applicationName)"
        ], shortTitle: "shortcut_week_long", systemImageName: "chart.bar")
    }
}
