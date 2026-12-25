import SwiftUI
import UserNotifications
import LocalAuthentication

@main
struct WorkLogApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()
    @StateObject private var lock = AppLock()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(lock)
                .environment(\.locale, Lang.locale)
                .environment(\.layoutDirection, Lang.layoutDirection)
                .id(model.langTick)
                .onOpenURL { url in handle(url) }
                .onReceive(NotificationCenter.default.publisher(for: QuickActions.note)) { _ in runQuickAction() }
                .onAppear { runQuickAction() }
        }
        .onChange(of: phase) { _, p in
            switch p {
            case .active:
                QuickActions.install()
                AfterUnlock.unlocked()
                model.reload()
                lock.becameActive(enabled: model.profile.appLock)
                AppSync.changed()
                AutoBackup.runIfDue()
            case .background:
                lock.wentAway(enabled: model.profile.appLock)
            default: break
            }
        }
    }

    func runQuickAction() {
        guard let t = QuickActions.pending else { return }
        QuickActions.pending = nil
        if t == "toggle" { model.mainTapped() } else { open(t) }
    }

    /// worklog://add, worklog://week, worklog://report (from the widgets). A link only opens a screen: any web page
    /// can open one, so checking in or out is left to the buttons, the widgets, the quick actions and Siri.
    func handle(_ url: URL) {
        if url.scheme == "worklog" { open(url.host ?? "") }
    }

    func open(_ screen: String) {
        switch screen {
        case "add": model.editing = model.newDraft(model.today)
        case "week": model.tab = .week
        case "month", "report": model.tab = .month
        default: model.tab = .today
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Env.applyLanguage()
        DemoData.applyLaunchArguments()
        UNUserNotificationCenter.current().delegate = self
        Notifier.registerCategories()
        Env.data.keepPayslipsOutOfDeviceBackup()
        SafeFile.keepOutOfDeviceBackup(AutoBackup.folder)
        AppSync.renewTimer = { LiveTimer.update(renew: true) }
        // relaunched in the background for a workplace arrival or departure
        AutoCheckIn.shared.start()
        PhoneSync.shared.start()
        AppSync.hooks.append { PhoneSync.shared.push() }
        AppSync.hooks.append { LiveTimer.update() }
        return true
    }

    /// The first unlock after a restart.
    func applicationProtectedDataDidBecomeAvailable(_ application: UIApplication) {
        Env.applyLanguage()
        AfterUnlock.unlocked()
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { QuickActions.handle(item.type) }
        let c = UISceneConfiguration(name: nil, sessionRole: session.role)
        c.delegateClass = SceneDelegate.self
        return c
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions {
        if n.request.identifier == Notifier.goalId { Notifier.markGoalShown() }
        return [.banner, .sound, .list]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let id = r.notification.request.identifier
        if id == Notifier.goalId { Notifier.markGoalShown() }
        switch r.actionIdentifier {
        case Notifier.actCheckOut: _ = Env.data.checkOut()
        case Notifier.actCheckIn: _ = Env.data.checkIn()
        case Notifier.actStill: Notifier.snooze()
        case Notifier.actUndo: _ = Env.data.autoUndo()
        default: break
        }
        await MainActor.run { AppSync.changed() }
    }
}

/// Asks for Face ID / Touch ID / the passcode when the app opens after a minute away (if turned on).
@MainActor
final class AppLock: ObservableObject {
    @Published var locked = false
    @Published var covered = false
    private var awayAt: Date?
    private var asking = false
    static let grace: TimeInterval = 60

    func wentAway(enabled: Bool) {
        if awayAt == nil { awayAt = Date() }
        covered = enabled
    }

    func becameActive(enabled: Bool) {
        covered = false
        guard enabled else { locked = false; awayAt = nil; return }
        let away = awayAt.map { Date().timeIntervalSince($0) } ?? .infinity
        awayAt = nil
        if locked || away >= AppLock.grace { locked = true; unlock() }
    }

    func unlock() {
        guard !asking else { return }
        let ctx = LAContext()
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { locked = false; return }
        asking = true
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: L("lock_title")) { ok, _ in
            DispatchQueue.main.async {
                self.asking = false
                if ok { self.locked = false }
            }
        }
    }

    static var canLock: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }
}

/// Home Screen quick actions (touch and hold the app icon): check in / out, add an entry, this week, the report.
enum QuickActions {
    static let note = Notification.Name("WorkLogQuickAction")
    nonisolated(unsafe) static var pending: String?

    static func install() {
        UIApplication.shared.shortcutItems = [
            UIApplicationShortcutItem(type: "toggle", localizedTitle: L("shortcut_toggle"), localizedSubtitle: L("shortcut_toggle_long"),
                                      icon: UIApplicationShortcutIcon(systemImageName: "arrow.left.arrow.right"), userInfo: nil),
            UIApplicationShortcutItem(type: "add", localizedTitle: L("shortcut_add"), localizedSubtitle: L("shortcut_add_long"),
                                      icon: UIApplicationShortcutIcon(systemImageName: "plus"), userInfo: nil),
            UIApplicationShortcutItem(type: "week", localizedTitle: L("week_title"), localizedSubtitle: L("shortcut_week_long"),
                                      icon: UIApplicationShortcutIcon(systemImageName: "chart.bar"), userInfo: nil),
            UIApplicationShortcutItem(type: "report", localizedTitle: L("shortcut_report"), localizedSubtitle: L("shortcut_report_long"),
                                      icon: UIApplicationShortcutIcon(systemImageName: "doc.richtext"), userInfo: nil)
        ]
    }

    static func handle(_ type: String) {
        pending = type
        NotificationCenter.default.post(name: note, object: type)
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor item: UIApplicationShortcutItem) async -> Bool {
        QuickActions.handle(item.type)
        return true
    }
}
