import SwiftUI
import WatchConnectivity
import WidgetKit

@main
struct WorkLogWatchApp: App {
    @StateObject private var sync = WatchSync.shared
    @Environment(\.scenePhase) private var phase

    init() {
        WatchDemo.applyLaunchArguments()
        Env.applyLanguage()
        WatchSync.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            WatchHome()
                .environmentObject(sync)
                .environment(\.locale, Lang.locale)
                .environment(\.layoutDirection, Lang.layoutDirection)
                .id(sync.langTick)
        }
        .onChange(of: phase) { _, p in if p == .active { sync.reload(); sync.askPhone() } }
    }
}

/// The watch side of the iPhone link. The watch keeps a copy of the recent entries;
/// check-ins made on the watch go to the iPhone (right away, or queued until it is near).
@MainActor
final class WatchSync: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchSync()
    @Published var data = StatusData.load()
    @Published var connected = false
    @Published var langTick = 0
    @Published var now = nowMs()
    private var timer: Timer?

    func start() {
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in WatchSync.shared.now = nowMs() }
        }
    }

    func reload() { data = StatusData.load() }

    func askPhone() {
        guard WCSession.default.activationState == .activated, WCSession.default.isReachable else { return }
        WCSession.default.sendMessage(WatchLink.action("sync", at: nowMs()), replyHandler: nil, errorHandler: nil)
    }

    /// Check in / out / break now: done here at once, and sent to the iPhone.
    func send(_ kind: String) {
        let at = nowMs()
        switch kind {
        case "in": _ = Env.data.checkIn(at)
        case "out": _ = Env.data.checkOut(at)
        case "break": _ = Env.data.startBreak(at)
        default: break
        }
        changed()
        let msg = WatchLink.action(kind, at: at)
        let s = WCSession.default
        guard s.activationState == .activated else { return }
        if s.isReachable {
            s.sendMessage(msg, replyHandler: { ctx in
                Task { @MainActor in WatchLink.apply(ctx, to: Env.data); WatchSync.shared.changed() }
            }, errorHandler: { _ in s.transferUserInfo(msg) })
        } else {
            s.transferUserInfo(msg)
        }
    }

    func changed() {
        let lang = Lang.code
        Env.applyLanguage()
        if Lang.code != lang { langTick += 1 }
        reload()
        WidgetCenter.shared.reloadAllTimelines()
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let ctx = session.receivedApplicationContext
        Task { @MainActor in
            if !ctx.isEmpty { WatchLink.apply(ctx, to: Env.data); self.changed() }
            self.connected = state == .activated
            self.askPhone()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext ctx: [String: Any]) {
        Task { @MainActor in WatchLink.apply(ctx, to: Env.data); self.changed() }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        Task { @MainActor in self.reload(); WidgetCenter.shared.reloadAllTimelines() }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.askPhone() }
    }
}

struct WatchHome: View {
    @EnvironmentObject var sync: WatchSync

    var body: some View {
        let d = sync.data
        let active = d.sessions.activeSession(sync.now)
        let w = computeWeek(d.sessions, d.settings.goal, now: sync.now)
        ScrollView {
            VStack(spacing: 10) {
                if let a = active {
                    Text(verbatim: L("status_checked_in_at", formatClock(a.checkIn ?? sync.now))).font(.footnote).foregroundStyle(.secondary)
                    Text(verbatim: formatStopwatch(a.duration(sync.now))).font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit()
                } else {
                    Text(verbatim: d.onBreak ? L("take_break") : L("status_not_checked_in")).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                Button { sync.send(active == nil ? "in" : "out") } label: {
                    Text(verbatim: active != nil ? L("action_check_out") : (d.onBreak ? L("btn_end_break") : L("action_check_in")))
                        .font(.headline).frame(maxWidth: .infinity)
                }
                .tint(active != nil ? .red : Color(red: 0.31, green: 0.27, blue: 0.9))
                .accessibilityIdentifier("watchMainButton")
                if active != nil {
                    Button { sync.send("break") } label: { Label(L("take_break"), systemImage: "cup.and.saucer.fill") }
                }
                VStack(alignment: .leading, spacing: 4) {
                    if w.isWorkDayToday && w.todayTargetMillis > 0 {
                        Text(verbatim: L("today_of_goal", formatDuration(w.workedTodayMillis), formatDuration(w.todayTargetMillis))).font(.caption)
                        ProgressView(value: min(1, Double(w.workedTodayMillis) / Double(w.todayTargetMillis)))
                    } else {
                        Text(verbatim: L(w.weekDoneBeforeToday ? "today_only" : "today_day_off", formatDuration(w.workedTodayMillis))).font(.caption)
                    }
                    Text(verbatim: L("widget_week_line", formatDuration(w.workedMillis), formatDuration(w.targetMillis))).font(.caption2).foregroundStyle(.secondary)
                    ProgressView(value: w.targetMillis > 0 ? min(1, Double(w.workedMillis) / Double(w.targetMillis)) : 0)
                }
                if !sync.connected { Text(verbatim: L("watch_waiting")).font(.caption2).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle(L("app_name"))
    }
}

/// For screenshots only: -demo fills this week with sample hours, -lang en|he.
enum WatchDemo {
    static func applyLaunchArguments() {
        let args = ProcessInfo.processInfo.arguments
        let d = Env.data
        if let i = args.firstIndex(of: "-lang"), i + 1 < args.count { let l = args[i + 1]; d.settings.edit { $0.local.language = l } }
        guard args.contains("-demo") else { return }
        let today = LocalDate.today()
        var list: [WorkSession] = []
        var id: Int64 = 1
        for back in 1...6 {
            let day = today.minusDays(back)
            guard [7, 1, 2, 3, 4].contains(day.dayOfWeek) else { continue }
            list.append(WorkSession(id: id, checkIn: day.at(8, 10), checkOut: day.at(17, 0))); id += 1
        }
        if today.at(8, 5) < nowMs() { list.append(WorkSession(id: id, checkIn: today.at(8, 5), checkOut: nil)) }
        d.work.replaceAll(list)
        d.settings.edit { $0.goal.weekStart = 7 }
    }
}
