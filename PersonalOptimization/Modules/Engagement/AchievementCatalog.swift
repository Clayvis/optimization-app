import Foundation

extension AchievementRegistry {
    /// Keep the metric keys and numeric thresholds stable across title changes.
    static let progression: [AchievementDefinition] = {
        var items: [AchievementDefinition] = []
        func series(_ metric: AchievementMetric, _ group: AchievementCategory, _ symbol: String,
                    _ levels: [(Int, String)], _ detail: (Int) -> String) {
            for (target, title) in levels {
                items.append(AchievementDefinition(id: "\(metric.rawValue)_\(target)", name: title,
                    description: detail(target), category: group, glyph: symbol, metric: metric, target: target))
            }
        }

        series(.workouts, .cumulative, "figure.mixed.cardio", [
            (3, "Finding Your Feet"), (5, "First Five"), (25, "Quarter Century"),
            (100, "Triple Digits"), (200, "Second Century"), (300, "Veteran"), (500, "Five Hundred Strong")
        ]) { "Finish \($0) workouts." }
        series(.lifts, .cumulative, "dumbbell.fill", [
            (5, "Under the Bar"), (15, "Steady Hands"), (35, "Iron Grip"),
            (75, "Forged in Iron"), (150, "Iron Will")
        ]) { "Log \($0) lifting sessions." }
        series(.swims, .cumulative, "figure.pool.swim", [
            (3, "Off the Blocks"), (10, "Lane Regular"), (25, "Smooth Stroke"), (50, "Open Water")
        ]) { "Log \($0) swims." }
        series(.games, .cumulative, "basketball.fill", [
            (3, "Tipoff"), (10, "Starting Five"), (25, "Court Regular"), (50, "All-Star")
        ]) { "Log \($0) basketball sessions." }
        series(.custom, .cumulative, "figure.walk", [
            (3, "Your Own Pace"), (10, "Off the Beaten Path"), (25, "Trailblazer"), (50, "Signature Move")
        ]) { "Log \($0) custom activities." }
        series(.volume, .mastery, "scalemass.fill", [
            (250_000, "Tonnage III"), (500_000, "Half a Million"), (1_000_000, "Million Pound Club")
        ]) { "Lift \($0.formatted()) lb in total." }
        series(.meters, .mastery, "water.waves", [
            (5_000, "Across the Bay"), (10_000, "Channel Crossing"), (25_000, "Ocean Passage")
        ]) { "Swim \($0.formatted()) meters in total." }

        // The standard app and the themed map share milestones, including the
        // first arrival and two targets beyond the last island.
        let stops = GrandLineProgress.islands.dropFirst().map {
            ($0.daysNeeded, "\($0.daysNeeded) Active Days")
        }
        series(.activeDays, .activity, "flag.fill", stops + [(500, "The Long Haul"), (730, "Two Years of Practice")]) {
            "On \($0) days, log water or learning, finish a workout, or close a fast."
        }
        series(.waterDays, .consistency, "drop.fill", [
            (1, "First Refill"), (5, "Refreshing Start"), (15, "Steady Flow"), (60, "Strong Current"),
            (100, "Deep Blue"), (180, "High Tide"), (365, "Water Keeper")
        ]) { $0 == 1 ? "Reach your daily water goal." : "Reach your water goal on \($0) days." }
        series(.foodDays, .consistency, "fork.knife", [
            (1, "First Plate"), (5, "At the Table"), (15, "Kitchen Notes"), (30, "Menu Planner"),
            (100, "House Special"), (365, "Chef’s Table")
        ]) { $0 == 1 ? "Log a food in Nutrition." : "Log food on \($0) different days." }
        series(.studyDays, .practice, "book.fill", [
            (1, "Lesson One"), (5, "Open Book"), (15, "Taking Notes"), (30, "Study Habit"),
            (60, "Deep Focus"), (100, "Scholar"), (180, "Mentor"), (365, "Lifelong Learner")
        ]) {
            let days = $0 == 1 ? "one day" : "\($0) days"
            return "Learn for at least \(ProtocolRules.learningGoalMinutes) minutes on \(days)."
        }
        series(.minutes, .practice, "clock.fill", [
            (60, "The First Hour"), (300, "Study Breaks"), (1_500, "Apprentice"),
            (3_000, "Journeyman"), (6_000, "A Hundred Hours"), (9_000, "Fellow"), (15_000, "Expert")
        ]) { $0 == 60 ? "Log one hour of learning." : "Log \($0 / 60) hours of learning." }
        series(.japanese, .practice, "character.book.closed", [
            (60, "Hajimemashite"), (600, "Conversation Starter"), (3_000, "Language Explorer")
        ]) { "Log \($0.formatted()) minutes of Japanese." }
        series(.guitar, .practice, "guitars.fill", [
            (60, "First Chords"), (600, "In the Groove"), (3_000, "Lead Guitar")
        ]) { "Log \($0.formatted()) minutes of guitar." }
        series(.coursework, .practice, "graduationcap.fill", [
            (60, "Class in Session"), (600, "Hit the Books"), (3_000, "Dean’s List")
        ]) { "Log \($0.formatted()) minutes of coursework." }
        series(.music, .practice, "music.note", [
            (60, "Sound Check"), (600, "Rehearsal"), (3_000, "Encore")
        ]) { "Log \($0.formatted()) minutes in Music." }

        series(.trainStudy, .combo, "brain.head.profile", [
            (1, "Body and Mind"), (10, "Double Duty"), (50, "Student Athlete"), (100, "Perfect Balance")
        ]) { $0 == 1 ? "Finish a workout and meet your learning goal on the same day."
                     : "Finish a workout and meet your learning goal on \($0) days." }
        series(.trainWater, .combo, "drop.circle.fill", [
            (1, "Cool Down"), (10, "Water Break"), (50, "Well Supplied"), (100, "Full Reservoir")
        ]) { $0 == 1 ? "Finish a workout and meet your water goal on the same day."
                     : "Finish a workout and meet your water goal on \($0) days." }
        series(.multiStudy, .combo, "books.vertical.fill", [
            (1, "Double Major"), (5, "Cross Training"), (20, "Curious Mind"),
            (50, "Many Talents"), (100, "Polymath")
        ]) { $0 == 1 ? "Practice two learning subjects on one day." : "Practice two or more subjects on \($0) days." }
        series(.activities, .mastery, "square.grid.2x2.fill", [
            (2, "Change of Pace"), (3, "Triple Play"), (4, "All Rounder")
        ]) { "Complete \($0) workout types across lifting, swimming, basketball and custom activities." }
        series(.balancedWeeks, .consistency, "calendar.badge.checkmark", [
            (1, "All Hands"), (4, "Finding a Rhythm"), (12, "Seasoned"), (26, "Half a Year"), (52, "Full Circle")
        ]) {
            let period = $0 == 1 ? "one week" : "\($0) separate weeks"
            return "In \(period), finish a workout, hit a water goal and meet a learning goal. Different days count."
        }
        return items
    }()
}
