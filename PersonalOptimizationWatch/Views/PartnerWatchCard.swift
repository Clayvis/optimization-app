import SwiftUI
import WatchKit

struct PartnerWatchCard: View {
    @AppStorage(PartnerGlance.key) private var data = Data()
    @State private var result = ""
    @State private var feedback = false

    var body: some View {
        if let partner = PartnerGlance.decode(data), partner.enabled {
            VStack(spacing: 5) {
                Label(partner.sea ? "Crew · Lv \(partner.level)" : "Dojo · Lv \(partner.level)",
                      systemImage: partner.sea ? "sailboat.fill" : "house.fill")
                    .font(.headline)
                Text("You \(partner.mine)%")
                Text(partner.awaitingWeek ? "Awaiting partner" : "\(partner.name) \(partner.theirs)%")
                if let date = partner.updated {
                    Text(date, style: .relative).font(.caption2).foregroundStyle(.secondary)
                }
                if let five = partner.lastFive {
                    Label("High five", systemImage: "hand.raised.fill").foregroundStyle(.yellow)
                    Text(five, style: .time).font(.caption2)
                }
                Button("Send high five", systemImage: "hand.raised.fill") {
                    do {
                        let data = try JSONEncoder().encode(PartnerFive(id: UUID(), pair: partner.pair))
                        let sent = WatchConnectivityService.shared.sendPartner(data, key: PartnerGlance.fiveKey)
                        result = sent ? "Queued for iPhone" : "Reconnect your iPhone"
                        if sent { feedback.toggle() }
                    } catch { result = "Could not send" }
                }
                if !result.isEmpty { Text(result).font(.caption2) }
            }
            .padding(.vertical, 6)
            .privacySensitive()
            .sensoryFeedback(.success, trigger: feedback)
            .onChange(of: partner.lastFive) { _, date in
                if date != nil { WKInterfaceDevice.current().play(.notification) }
            }
        }
    }
}
