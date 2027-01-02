import SwiftUI

/// Simulator and TestFlight only: the analytics events sent since launch, newest first.
struct DebugEventsView: View {
    @State private var events = Analytics.recentEvents()

    var body: some View {
        List(events) { event in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(verbatim: event.name).font(.subheadline.bold())
                    Spacer()
                    Text(event.at, style: .time).font(.caption).foregroundColor(.secondary)
                }
                Text(verbatim: event.properties).font(.caption).foregroundColor(.secondary)
            }
        }
        .navigationTitle(Text(verbatim: "Events"))
        .refreshable { events = Analytics.recentEvents() }
    }
}
