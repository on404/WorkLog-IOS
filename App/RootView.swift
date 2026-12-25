import SwiftUI

enum Theme {
    static let accent = Color(red: 0x4F / 255, green: 0x46 / 255, blue: 0xE5 / 255)
    static let accent2 = Color(red: 0x7C / 255, green: 0x3A / 255, blue: 0xED / 255)
    static let good = Color(red: 0x10 / 255, green: 0xB9 / 255, blue: 0x81 / 255)
    static let warn = Color(red: 0xF5 / 255, green: 0x9E / 255, blue: 0x0B / 255)
    static let header = LinearGradient(colors: [accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var lock: AppLock
    @State private var showSettings = false
    @State private var showTips = false
    @State private var demoSheet: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $model.tab) {
                NavigationStack { TodayView(showSettings: $showSettings) }
                    .tabItem { Label(L("tab_today"), systemImage: "clock") }
                    .tag(AppModel.Tab.today)
                NavigationStack { WeekView(showSettings: $showSettings) }
                    .tabItem { Label(L("tab_week"), systemImage: "chart.bar") }
                    .tag(AppModel.Tab.week)
                NavigationStack { MonthView(showSettings: $showSettings) }
                    .tabItem { Label(L("tab_month"), systemImage: "calendar") }
                    .tag(AppModel.Tab.month)
                NavigationStack { EntriesView(showSettings: $showSettings) }
                    .tabItem { Label(L("entries"), systemImage: "list.bullet") }
                    .tag(AppModel.Tab.entries)
            }
            .tint(Theme.accent)

            if let t = model.toast {
                ToastView(toast: t) { model.toast = nil }
                    .padding(.bottom, 60)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityIdentifier("toast")
            }
        }
        .animation(.spring(duration: 0.3), value: model.toast)
        .sheet(isPresented: $showSettings) { NavigationStack { SettingsView() }.localized() }
        .sheet(item: Binding(get: { demoSheet.map { SheetName(id: $0) } }, set: { demoSheet = $0?.id })) { s in
            NavigationStack { if s.id == "pay" { PayView() } else if s.id == "places" { WorkplacesView() } else if s.id == "car" { CarPreview() } else { YearView() } }.localized()
        }
        .sheet(item: $model.editing) { d in NavigationStack { EntryEditor(draft: d) }.localized() }
        .alert(L("tips_title"), isPresented: $showTips) {
            Button(L("tips_ok")) { model.editSettings { $0.profile.tipsSeen = true } }
        } message: { Text(verbatim: L("tips_body")) }
        .onAppear {
            switch DemoData.value("-sheet") {
            case "settings": showSettings = true
            case "pay", "year", "places", "car": demoSheet = DemoData.value("-sheet")
            default: break
            }
            if !model.profile.tipsSeen && !DemoData.isScreenshotRun { showTips = true }
            if !model.settings.local.notificationsAsked && !DemoData.isScreenshotRun {
                model.editSettings { $0.local.notificationsAsked = true }
                Notifier.requestPermission()
            }
        }
        .overlay {
            if lock.locked || lock.covered { LockView() }
        }
    }
}

struct ToastView: View {
    let toast: AppModel.Toast
    let close: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: toast.text).font(.subheadline).foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
            if let u = toast.undo {
                Button(L("undo")) { u(); close() }.font(.subheadline.bold()).foregroundStyle(Color(red: 0.75, green: 0.78, blue: 1))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(white: 0.15)))
        .padding(.horizontal, 16)
    }
}

struct LockView: View {
    @EnvironmentObject var lock: AppLock
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThickMaterial).ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(Theme.accent)
                Text(verbatim: L("lock_title")).font(.title2.bold())
                if lock.locked {
                    Button(L("lock_unlock")) { lock.unlock() }.buttonStyle(.borderedProminent).tint(Theme.accent)
                }
            }
        }
    }
}

/// The gear button in every page's toolbar.
struct SettingsButton: View {
    @Binding var show: Bool
    var body: some View {
        Button { show = true } label: { Image(systemName: "gearshape") }
            .accessibilityLabel(L("settings"))
            .accessibilityIdentifier("settingsButton")
    }
}

/// A rounded card.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color(.secondarySystemGroupedBackground)))
    }
}

/// A progress bar.
struct Bar: View {
    var value: Double
    var color: Color = Theme.accent
    var height: CGFloat = 10
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.15))
                Capsule().fill(color).frame(width: max(height, g.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: height)
        .environment(\.layoutDirection, Lang.layoutDirection)
    }
}

/// A share sheet for report and backup files.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct SheetName: Identifiable { let id: String }
