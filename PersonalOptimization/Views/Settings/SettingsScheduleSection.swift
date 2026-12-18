import SwiftUI

extension SettingsView {

    @ViewBuilder
    func scheduleSection(profile: UserProfile) -> some View {
        Section {
            NavigationLink {
                ScheduleGenerationView()
            } label: {
                HStack {
                    Label("Generate with AI", systemImage: "sparkles")
                    if let last = profile.lastGeneratedAt {
                        Spacer()
                        Text(lastGeneratedText(last))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            NavigationLink {
                ScheduleEditorView()
            } label: {
                Label("Edit schedule", systemImage: "calendar")
            }
            NavigationLink {
                ScheduleTemplateChooserView()
            } label: {
                Label("Start fresh from template", systemImage: "doc.badge.gearshape")
            }
            NavigationLink {
                ScheduleAnchorEditorView()
            } label: {
                Label("Time anchors", systemImage: "clock.arrow.circlepath")
            }
            NavigationLink {
                ImplementationIntentionsView()
            } label: {
                Label("Implementation intentions", systemImage: "arrow.right.circle.fill")
            }
        } header: {
            Text("Schedule")
        } footer: {
            if profile.lastGeneratedAt == nil {
                Text("Build your week from goals + constraints, or pick a template.")
            }
        }
    }

    /// Friendly relative timestamp for "Last generated: ..." in the Schedule
    /// section. Drops to absolute date when older than a week.
    private func lastGeneratedText(_ date: Date) -> String {
        let elapsed = Date().timeIntervalSince(date)
        let day: TimeInterval = 86_400
        switch elapsed {
        case ..<3600:               return "just now"
        case ..<day:                return "today"
        case ..<(2 * day):          return "yesterday"
        case ..<(7 * day):          return "\(Int(elapsed / day))d ago"
        default:
            let formatter = DateFormatter()
            formatter.dateFormat = "MMM d"
            return formatter.string(from: date)
        }
    }
}
