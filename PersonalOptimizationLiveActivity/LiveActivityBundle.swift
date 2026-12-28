import WidgetKit
import SwiftUI

@main
struct LiveActivityBundle: WidgetBundle {
    var body: some Widget {
        FastingLiveActivity()
        WorkoutLiveActivity()
        DailyGoalLiveActivity()
        MascotHomeWidget()
        PartnerWidget()
    }
}
