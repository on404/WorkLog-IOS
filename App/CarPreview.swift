import SwiftUI

/// Only for the screenshots (-demo -sheet car): how the small widgets and the live timer look in CarPlay and StandBy,
/// on a dark background and read from a distance, next to their normal look.
struct CarPreview: View {
    let d = StatusData.load()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                tiles(far: true).environment(\.colorScheme, .dark)
                if let a = d.active {
                    SmallLive(state: LiveTimer.state(d, a), job: "").padding(12)
                        .frame(width: 240).background(Color(white: 0.12)).clipShape(RoundedRectangle(cornerRadius: 18))
                        .environment(\.colorScheme, .dark)
                }
                tiles(far: false).environment(\.colorScheme, .light)
            }
            .padding(.vertical, 20).frame(maxWidth: .infinity)
        }
        .background(Color.black)
        .foregroundStyle(.primary)
    }

    func tiles(far: Bool) -> some View {
        let w = d.week, m = d.month
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                tile(far) { SmallCheckIn(d: d, far: far) }
                tile(far) { SmallTodayGoal(d: d, far: far) }
            }
            HStack(spacing: 10) {
                tile(far) { SmallTotal(title: L("week_title"), worked: w.workedMillis, target: w.targetMillis,
                                       note: L("widget_week_today", formatDuration(w.workedTodayMillis), formatDurationUp(w.todayLeftMillis)), far: far) }
                tile(far) { SmallTotal(title: Fmt.month(m.month), worked: m.workedMillis, target: m.targetMillis, note: "", far: far) }
            }
        }
    }

    func tile<V: View>(_ far: Bool, @ViewBuilder _ view: () -> V) -> some View {
        view().buttonStyle(.bordered).padding(far ? 6 : 16).frame(width: 164, height: 164)
            .background(far ? Color(white: 0.06) : Color(.systemBackground)).clipShape(RoundedRectangle(cornerRadius: 22))
    }
}
