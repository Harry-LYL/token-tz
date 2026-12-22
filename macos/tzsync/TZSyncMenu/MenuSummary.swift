import SwiftUI

/// The menu timer supplies dates only while the menu is tracking.
/// No command, file read or network request is needed for a clock tick.
final class MenuState: ObservableObject {
    @Published var date = Date()
    @Published var zones: Snapshot?
    @Published var usage: UsageSnapshot?
    @Published var tracking = false
}

private struct CityClock: View {
    let id: String
    let app: Bool
    let date: Date
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let zone = TimeZone(identifier: id)
        var calendar: Calendar {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = zone ?? .gmt
            return cal
        }
        let parts = calendar.dateComponents([.hour,.minute,.second], from: date)
        let night = !(6..<19).contains(parts.hour ?? 12)
        let dim = night || scheme == .dark
        let name = ZoneLabel.cities[id] ?? id.split(separator: "/").last.map(String.init)?.replacingOccurrences(of: "_", with: " ") ?? "—"
        let time = String(format:"%02d:%02d",parts.hour ?? 0,parts.minute ?? 0)
        ZStack(alignment: .topLeading) {
            Skyline(city: id, cool: app, dim: dim, night: night).equatable().accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text((app ? "应用 · " : "本地 · ") + name)
                    .lineLimit(1).minimumScaleFactor(0.75).font(.system(size: 11,weight: .medium))
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(zone == nil ? "––:––" : time).font(.system(size: 21,weight: .semibold,design: .rounded))
                    Text(zone == nil ? "" : String(format:":%02d",parts.second ?? 0))
                        .font(.system(size: 12,weight: .semibold,design: .rounded)).opacity(0.72)
                }.monospacedDigit()
            }.padding(.vertical, 7).padding(.horizontal, 10)
        }
        .foregroundStyle(dim ? .white : Color(rgb: app ? 0x102f54 : 0x532e20))
        .clipShape(RoundedRectangle(cornerRadius: 10,style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10,style: .continuous).strokeBorder(.primary.opacity(0.08)))
        .accessibilityElement(children: .combine).help(id)
    }
}

struct MenuSummary: View {
    @ObservedObject var state: MenuState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    private var orange: Color { Color(rgb: scheme == .dark ? 0xffad71 : 0xc45619) }

    var body: some View {
        VStack(spacing: 10) {
            if let z = state.zones {
                status(z).frame(height: 21)
                HStack(spacing: 8) {
                    CityClock(id: z.application, app: true, date: state.date)
                    CityClock(id: z.clock, app: false, date: state.date)
                }.frame(height: 94)
            } else {
                Text("正在读取时区…").font(.callout).frame(height:125)
            }
            if let usage = state.usage { week(usage) }
        }.padding(.horizontal, 13).padding(.top, 7).padding(.bottom, 5)
            .frame(width: 322)
    }

    private func status(_ z: Snapshot) -> some View {
        let remaining = z.remaining(at: state.date)
        let symbol = z.warning ? "exclamationmark.triangle.fill" : z.automatic ? "checkmark.circle.fill" : "pause.circle"
        return HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(z.warning ? .orange : z.automatic ? .green : .secondary)
            Text(z.state).font(.system(size: 12, weight: .semibold))
            Spacer(minLength: 4)
            if let remaining, remaining > 0 {
                Circle().stroke(.secondary.opacity(0.18),lineWidth: 2)
                    .overlay(Circle().trim(from: 0, to: Double(remaining)/Double(max(1,z.seconds)))
                        .stroke(.secondary,style: StrokeStyle(lineWidth: 2,lineCap: .round)).rotationEffect(.degrees(-90)))
                    .frame(width: 10,height: 10)
                Text("约 " + String(remaining) + " 秒后检查")
            } else if z.warning {
                Text(z.detail).truncationMode(.middle)
            } else if z.automatic {
                Text("等待检查结果")
            } else { Text("自动同步已停用") }
        }.font(.system(size:11)).monospacedDigit().lineLimit(1).foregroundStyle(.secondary)
          .accessibilityElement(children: .combine).accessibilityHint(z.detail).help(z.summary)
    }

    private func week(_ u: UsageSnapshot) -> some View {
        let days = Array(u.days.suffix(7))
        let peak = max(1,days.map(\.tokens).max() ?? 0)
        let bad = u.stale || u.failed
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(bad || u.refreshing ? u.status : "今日 Token").font(.system(size: 11))
                    .foregroundStyle(bad ? Color.orange : .secondary).lineLimit(1).minimumScaleFactor(0.8)
                Text(UsageSnapshot.format(u.today)).font(.system(size: 21,weight: .semibold, design: .rounded))
                    .monospacedDigit().foregroundStyle(orange)
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(Array(days.enumerated()), id: \.element.id) { index,d in
                    let last = index == days.count - 1
                    let bar = last ? orange : Color(rgb: 0xf09c5f)
                    let height = 29 * Double(d.tokens)/Double(peak)
                    VStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 3,style: .continuous).fill(bar.gradient)
                            .frame(width: 10, height: d.tokens == 0 ? 0 : max(1, height))
                            .scaleEffect(x: 1, y: state.tracking || reduceMotion ? 1 : 0.05, anchor: .bottom)
                            .animation(reduceMotion || !state.tracking ? nil : .easeOut(duration: 0.25).delay(0.025 * Double(index)),value: state.tracking)
                        Text(last ? "今" : String(d.id.suffix(2))).font(.system(size:10))
                            .foregroundStyle(last ? orange : .secondary)
                    }.frame(width: 15).help(d.id + " · " + d.tokens.formatted() + " tokens")
                }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("近七天用量")
            .accessibilityValue(days.map { $0.id + " " + UsageSnapshot.format($0.tokens) }.joined(separator: "，"))
        }.frame(height: 47)
    }
}
