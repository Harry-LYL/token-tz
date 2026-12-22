import SwiftUI

private typealias LocalState<Value> = SwiftUI.State<Value>

struct ZonePicker: View {
    @Binding var selection: String
    @Binding var presented: Bool
    @LocalState private var query = ""
    private static let zones = TimeZone.knownTimeZoneIdentifiers.sorted {
        let a = ZoneLabel.cities[$0] != nil, b = ZoneLabel.cities[$1] != nil
        return a == b ? $0 < $1 : a
    }
    var body: some View {
        let available = Self.zones.filter {
            query.isEmpty || ($0 + " " + (ZoneLabel.cities[$0] ?? "")).localizedCaseInsensitiveContains(query)
        }
        VStack {
            TextField("搜索城市或时区", text: $query).textFieldStyle(.roundedBorder)
            if available.isEmpty { Spacer(); Text("没有匹配的时区").foregroundStyle(.secondary); Spacer() }
            else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(available, id: \.self) { id in
                            Button {
                                selection = id
                                presented = false
                            } label: {
                                HStack {
                                    Text(id)
                                    Spacer()
                                    Text(ZoneLabel.cities[id] ?? "").foregroundStyle(.secondary)
                                    if selection == id { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                                }.padding(.horizontal, 5).frame(height: 28).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }.padding(12).frame(width: 320, height: 270)
    }
}
