import SwiftUI
import CoreLocation
import Compression

/// Optional, off by default: check in when arriving at a workplace and out when leaving.
/// Uses region monitoring (iOS wakes the app for it, even when closed). Only the spots are saved,
/// on this iPhone; the location is never stored or sent. Each automatic action shows a notification with Undo.
final class AutoCheckIn: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = AutoCheckIn()
    let manager = CLLocationManager()
    @Published var authorization: CLAuthorizationStatus = .notDetermined
    @Published var precise = true
    private var oneShot: ((CLLocation?) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        authorization = manager.authorizationStatus
        precise = manager.accuracyAuthorization == .fullAccuracy
    }

    /// Called at launch (also when iOS relaunches the app for a region event).
    func start() { register() }

    var hasAlways: Bool { authorization == .authorizedAlways }

    func stateText(_ s: SettingsStore.Snapshot) -> String {
        if !s.local.autoEnabled { return L("auto_state_off") }
        if !s.local.workplaces.contains(where: { !$0.spots.isEmpty }) { return L("auto_state_no_place") }
        if authorization == .notDetermined || authorization == .denied || authorization == .restricted { return L("auto_state_need_permission") }
        if !hasAlways { return L("auto_state_need_always") }
        return LP("auto_state_places", s.local.workplaces.filter { !$0.spots.isEmpty }.count)
    }

    func requestWhenInUse() { manager.requestWhenInUseAuthorization() }
    func requestAlways() { manager.requestAlwaysAuthorization() }

    /// Watches the spots of every workplace (iOS allows 20 regions per app). Regions that didn't change stay as they are.
    func register() {
        // after a restart the settings can't be read until the first unlock: leave the regions alone until then
        guard !Env.data.isLocked else { AfterUnlock.run { [weak self] in self?.register() }; return }
        let s = Env.data.settings.load()
        let on = s.local.autoEnabled && hasAlways && CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self)
        var want: [String: CLCircularRegion] = [:]
        for w in Workplace.watched(s.local.workplaces) {
            let radius = min(Double(w.radius), manager.maximumRegionMonitoringDistance)
            let r = CLCircularRegion(center: CLLocationCoordinate2D(latitude: w.spot.lat, longitude: w.spot.lng), radius: radius, identifier: w.id)
            r.notifyOnEntry = true
            r.notifyOnExit = true
            want[w.id] = r
        }
        // a spot that was removed must not count as "still at work"
        let gone = s.local.autoInside.subtracting(want.keys)
        if !gone.isEmpty { Env.data.settings.edit { $0.local.autoInside.subtract(gone) } }
        if !on { want = [:] }
        for r in manager.monitoredRegions {
            if let c = r as? CLCircularRegion, let w = want[c.identifier], c.radius == w.radius,
               abs(c.center.latitude - w.center.latitude) < 1e-7, abs(c.center.longitude - w.center.longitude) < 1e-7 { continue }
            manager.stopMonitoring(for: r)
        }
        let kept = Set(manager.monitoredRegions.compactMap { r -> String? in
            guard let c = r as? CLCircularRegion, let w = want[c.identifier], c.radius == w.radius,
                  abs(c.center.latitude - w.center.latitude) < 1e-7, abs(c.center.longitude - w.center.longitude) < 1e-7 else { return nil }
            return c.identifier
        })
        for (id, r) in want {
            if !kept.contains(id) { manager.startMonitoring(for: r) }
            manager.requestState(for: r)
        }
    }

    /// The current position, once (for "Add the spot I'm at now").
    func currentLocation(_ done: @escaping (CLLocation?) -> Void) {
        oneShot = done
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.requestLocation()
    }

    // ---------------- delegate ----------------

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        DispatchQueue.main.async {
            self.authorization = m.authorizationStatus
            self.precise = m.accuracyAuthorization == .fullAccuracy
        }
        register()
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let f = oneShot
        oneShot = nil
        DispatchQueue.main.async { f?(locations.last) }
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        let f = oneShot
        oneShot = nil
        DispatchQueue.main.async { f?(nil) }
    }

    func locationManager(_ m: CLLocationManager, didEnterRegion region: CLRegion) { transition(true, region.identifier) }
    func locationManager(_ m: CLLocationManager, didExitRegion region: CLRegion) { transition(false, region.identifier) }

    func locationManager(_ m: CLLocationManager, didDetermineState state: CLRegionState, for region: CLRegion) {
        // remember where we are without acting: arriving or leaving is what checks in and out
        guard !Env.data.isLocked else { return }
        let inside = Env.data.settings.load().local.autoInside.contains(region.identifier)
        if state == .inside && !inside { Env.data.settings.edit { $0.local.autoInside.insert(region.identifier) } }
        if state == .outside && inside { Env.data.settings.edit { $0.local.autoInside.remove(region.identifier) } }
    }

    private func transition(_ enter: Bool, _ id: String) {
        let at = nowMs()                 // the moment of arriving or leaving, also when it is written down later
        AfterUnlock.run {
            guard Env.data.settings.load().local.autoEnabled else { return }
            if let r = Env.data.autoTransition(enter: enter, ids: [id], now: at) {
                Notifier.auto(r.0, r.1)
                DispatchQueue.main.async { AppSync.changed() }
            }
        }
    }
}

/// After a restart the iPhone keeps the app's files locked until the first unlock. What happens until then
/// (arriving at work, a check-in from the watch) waits here instead of being written over the user's history.
enum AfterUnlock {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var waiting: [() -> Void] = []

    static func run(_ work: @escaping () -> Void) {
        guard Env.data.isLocked else {
            unlocked()                   // earlier ones first
            work()
            return
        }
        lock.lock(); waiting.append(work); lock.unlock()
    }

    /// Call when the files may be readable again.
    static func unlocked() {
        lock.lock()
        guard !waiting.isEmpty else { lock.unlock(); return }
        lock.unlock()
        guard !Env.data.isLocked else { return }
        lock.lock()
        let list = waiting
        waiting = []
        lock.unlock()
        list.forEach { $0() }
    }
}

/// Raw DEFLATE, for reading .xlsx files.
enum Inflate {
    static func raw(_ data: Data, _ size: Int) -> Data? {
        guard size > 0, size < 64 * 1024 * 1024 else { return size == 0 ? Data() : nil }
        var out = Data(count: size)
        let n = out.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, size,
                                          src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        return n == size ? out : nil
    }
}

struct WorkplacesView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var auto = AutoCheckIn.shared
    @State private var disclosure = false
    @State private var editing: Workplace?

    var s: SettingsStore.Snapshot { model.settings }
    var spotsUsed: Int { s.local.workplaces.reduce(0) { $0 + $1.spots.count } }

    var body: some View {
        Form {
            Section {
                Text(verbatim: L("auto_explain")).font(.subheadline)
                Toggle(L("auto_switch"), isOn: Binding(get: { s.local.autoEnabled }, set: { v in
                    if v && auto.authorization == .notDetermined { disclosure = true; return }
                    model.editSettings { $0.local.autoEnabled = v }
                    if v && !auto.hasAlways { auto.requestAlways() }
                    auto.register()
                }))
                .accessibilityIdentifier("autoSwitch")
                Text(verbatim: auto.stateText(s)).font(.footnote).foregroundStyle(.secondary)
                if s.local.autoEnabled && (auto.authorization == .denied || auto.authorization == .authorizedWhenInUse || !auto.precise) {
                    Text(verbatim: auto.precise ? L("auto_open_settings") : L("auto_need_precise")).font(.footnote)
                    Button(L("auto_open_settings_btn")) {
                        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                    }
                }
            }
            Section {
                ForEach(s.local.workplaces) { w in
                    Button { editing = w } label: {
                        Text(verbatim: LP("place_row", w.spots.count, w.name, w.spots.count, w.radius))
                    }
                }
                .onDelete { idx in
                    let ids = idx.map { s.local.workplaces[$0].id }
                    model.editSettings { $0.local.workplaces.removeAll { ids.contains($0.id) } }
                    auto.register()
                }
                if s.local.workplaces.count < Workplace.maxPlaces {
                    Button(L("workplace_add")) {
                        let id = (s.local.workplaces.map { $0.id }.max() ?? 0) + 1
                        editing = Workplace(id: id, name: s.local.workplaces.isEmpty ? L("workplace_default_name") : L("workplace_numbered", id), spots: [])
                    }
                }
                if spotsUsed > 0 {
                    Text(verbatim: L("places_spots_used", min(spotsUsed, Workplace.maxRegions), Workplace.maxRegions))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if spotsUsed > Workplace.maxRegions {
                    Label(L("places_too_many", spotsUsed, Workplace.maxRegions), systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(.orange)
                }
            } footer: { Text(verbatim: L("auto_privacy")) }
        }
        .navigationTitle(L("auto_title"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(L("auto_disclosure_title"), isPresented: $disclosure) {
            Button(L("auto_disclosure_ok")) {
                model.editSettings { $0.local.autoEnabled = true }
                auto.requestAlways()
            }
            Button(L("auto_disclosure_no"), role: .cancel) {}
        } message: { Text(verbatim: L("auto_disclosure")) }
        .sheet(item: $editing) { w in WorkplaceEditor(place: w).localized() }
    }
}

struct WorkplaceEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State var place: Workplace
    @State private var coords = ""
    @State private var finding = false
    @State private var note: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L("workplace_name"), text: $place.name)
                    VStack(alignment: .leading) {
                        Text(verbatim: L("workplace_radius", place.radius))
                        Slider(value: Binding(get: { Double(place.radius) }, set: { place.radius = Int($0 / 50) * 50 }),
                               in: Double(Workplace.minRadius)...Double(Workplace.maxRadius))
                    }
                    Text(verbatim: L("workplace_tip")).font(.footnote).foregroundStyle(.secondary)
                    if model.profile.hasJobs {
                        Picker(L("workplace_job"), selection: $place.job) {
                            Text(verbatim: L("job_main")).tag(0)
                            ForEach(model.profile.jobs) { j in Text(verbatim: j.name).tag(j.id) }
                        }
                    }
                }
                Section {
                    Text(verbatim: place.spots.isEmpty ? L("workplace_no_spots") : LP("workplace_spots", place.spots.count))
                    ForEach(Array(place.spots.enumerated()), id: \.offset) { _, sp in
                        Text(verbatim: String(format: "%.5f, %.5f", sp.lat, sp.lng)).font(.footnote.monospacedDigit())
                    }
                    Button(finding ? L("auto_finding") : L("workplace_add_here")) { addHere() }.disabled(finding || place.spots.count >= Workplace.maxSpots)
                    HStack {
                        TextField(L("workplace_coords_help"), text: $coords).keyboardType(.numbersAndPunctuation)
                        Button(L("add")) {
                            if let sp = Workplace.parseCoordinates(coords) { add(sp); coords = "" } else { note = L("workplace_bad_coords") }
                        }
                    }
                    if !place.spots.isEmpty { Button(L("workplace_remove_spot"), role: .destructive) { place.spots.removeLast() } }
                    if let n = note { Text(verbatim: n).font(.footnote).foregroundStyle(.secondary) }
                } footer: { Text(verbatim: L("workplace_explain")) }
            }
            .navigationTitle(L("workplace_title"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("save")) {
                        var w = place
                        w.name = String(w.name.trimmingCharacters(in: .whitespaces).prefix(40))
                        if w.name.isEmpty { w.name = L("workplace_default_name") }
                        model.editSettings { s in
                            if let i = s.local.workplaces.firstIndex(where: { $0.id == w.id }) { s.local.workplaces[i] = w } else { s.local.workplaces.append(w) }
                        }
                        AutoCheckIn.shared.register()
                        dismiss()
                    }
                }
            }
        }
    }

    func add(_ sp: Workplace.Spot) {
        guard place.spots.count < Workplace.maxSpots else { note = L("workplace_full"); return }
        let others = model.settings.local.workplaces.filter { $0.id != place.id }.reduce(0) { $0 + $1.spots.count }
        guard others + place.spots.count < Workplace.maxRegions else { note = L("places_no_more_spots", Workplace.maxRegions); return }
        place.spots.append(sp)
        note = L("auto_place_saved")
    }

    func addHere() {
        let a = AutoCheckIn.shared
        if a.authorization == .notDetermined { a.requestWhenInUse() }
        finding = true
        a.currentLocation { loc in
            finding = false
            guard let l = loc else { note = L("auto_no_location"); return }
            add(.init(lat: l.coordinate.latitude, lng: l.coordinate.longitude))
        }
    }
}
