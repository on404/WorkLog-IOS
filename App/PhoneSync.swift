import Foundation
import WatchConnectivity

/// The iPhone side of the Apple Watch link.
final class PhoneSync: NSObject, WCSessionDelegate {
    static let shared = PhoneSync()

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Sends the latest entries and settings to the watch.
    func push() {
        guard WCSession.isSupported() else { return }
        let s = WCSession.default
        guard s.activationState == .activated, s.isPaired, s.isWatchAppInstalled, !Env.data.isLocked else { return }
        try? s.updateApplicationContext(WatchLink.context(Env.data))
        if s.isComplicationEnabled { s.transferCurrentComplicationUserInfo(["sent": nowMs()]) }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) { push() }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        handle(message)
        replyHandler(WatchLink.context(Env.data))
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { handle(message) }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) { handle(userInfo) }

    private func handle(_ m: [String: Any]) {
        if m["action"] as? String == "sync" { push(); return }
        var action = m
        if J.int64(m["at"]) == nil { action["at"] = nowMs() }
        AfterUnlock.run {
            WatchLink.perform(action, on: Env.data)
            DispatchQueue.main.async { AppSync.changed() }
        }
    }
}
