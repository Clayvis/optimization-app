import Foundation

/// Values Today's insights stack loads for the cards that render nothing
/// until they exist. A card cannot load its own first value: SwiftUI never
/// runs `.task` or `.onAppear` on a view that renders nothing.
struct TodayInsightsContent: Equatable, Sendable {
    /// Today's surprise, when the variable schedule picked one.
    var surprise: SurpriseInsight?
    /// The readiness breakdown; RecoveryCard hides it without same-day data.
    var readiness: RecoveryDetail?
    /// The weekly persona question to show today, decided once per day so
    /// marking it asked (when it scrolls into view) cannot hide it mid-scroll.
    /// Cleared when the user answers or dismisses it.
    var weeklyQuestion: PersonaQuestion?
    /// True once today's weekly-question decision has been made.
    var weeklyQuestionDecided = false
}
