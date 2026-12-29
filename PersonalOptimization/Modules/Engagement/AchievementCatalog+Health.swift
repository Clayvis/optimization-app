import Foundation

/// Health and habit expansion (Dec 2026): days in a row for water, training,
/// learning, fasting, food and showing up; sleep and movement from Health;
/// fast length and body check-ins. Only what the first catalog and the
/// progression series do not already cover. Pirate wording for each id is in
/// `AchievementPirateCopy`.
extension AchievementRegistry {
    static let healthAndHabits: [AchievementDefinition] = streaks + combos + recovery + body

    private static func item(_ id: String, _ name: String, _ description: String, _ category: AchievementCategory,
                             _ glyph: String, _ metric: AchievementMetric, _ target: Int) -> AchievementDefinition {
        AchievementDefinition(id: id, name: name, description: description, category: category,
                              glyph: glyph, metric: metric, target: target)
    }

    private static let streaks: [AchievementDefinition] = [
        item("water_streak_3", "Steady Sipper", "Reach your water goal 3 days in a row.",
             .consistency, "drop", .waterRun, 3),
        item("water_streak_5", "Water Warrior", "Reach your water goal 5 days in a row.",
             .consistency, "drop.circle", .waterRun, 5),
        item("water_streak_14", "Tidal Habit", "Reach your water goal 14 days in a row.",
             .consistency, "water.waves", .waterRun, 14),
        item("water_streak_30", "Wellspring", "Reach your water goal 30 days in a row.",
             .consistency, "humidity.fill", .waterRun, 30),
        item("morning_water_7", "Morning Tide", "Log a drink before 10 AM on 7 days.",
             .consistency, "sunrise.fill", .morningWater, 7),
        item("morning_water_30", "Sunrise Ritual", "Log a drink before 10 AM on 30 days.",
             .consistency, "sun.horizon.fill", .morningWater, 30),
        item("workout_streak_3", "Momentum", "Reach a workout streak of 3.",
             .consistency, "flame", .workoutRun, 3),
        item("workout_streak_7", "Week of Work", "Reach a workout streak of 7.",
             .consistency, "flame.fill", .workoutRun, 7),
        item("workout_streak_30", "Iron Month", "Reach a workout streak of 30.",
             .consistency, "bolt.heart.fill", .workoutRun, 30),
        item("learning_streak_7", "Student Week", "Meet your learning goal 7 days in a row.",
             .consistency, "book.closed.fill", .studyRun, 7),
        item("learning_streak_30", "Scholar's Month", "Meet your learning goal 30 days in a row.",
             .consistency, "building.columns.fill", .studyRun, 30),
        item("fasting_streak_7", "Fasting Week", "Reach a fasting streak of 7.",
             .consistency, "timer", .fastingRun, 7),
        item("fasting_streak_30", "Fasting Month", "Reach a fasting streak of 30.",
             .consistency, "timer.circle.fill", .fastingRun, 30),
        item("food_streak_7", "Week of Plates", "Log food 7 days in a row.",
             .consistency, "takeoutbag.and.cup.and.straw.fill", .foodRun, 7),
        item("food_streak_30", "Mindful Eater", "Log food 30 days in a row.",
             .consistency, "carrot.fill", .foodRun, 30),
        item("active_run_14", "Never Skipped a Beat", "Log water or learning, train or close a fast 14 days in a row.",
             .activity, "waveform.path.ecg", .activeRun, 14),
        item("active_run_30", "Daily Ritual", "Log water or learning, train or close a fast 30 days in a row.",
             .activity, "repeat.circle.fill", .activeRun, 30),
        item("active_run_100", "Unbroken", "Log water or learning, train or close a fast 100 days in a row.",
             .activity, "infinity.circle.fill", .activeRun, 100),
        item("perfect_day_first", "Perfect Day", "Complete every scheduled goal in one day.",
             .consistency, "checkmark.circle.fill", .perfect, 1),
        item("perfect_days_30", "Perfect Thirty", "Complete every scheduled goal on 30 days.",
             .consistency, "crown.fill", .perfect, 30),
        item("comeback", "Comeback", "Finish a workout after 7 or more days away.",
             .activity, "arrow.uturn.backward.circle.fill", .comebacks, 1),
        item("comeback_3", "Always Back", "Come back to training after 7 or more days away, 3 times.",
             .activity, "arrow.triangle.2.circlepath.circle.fill", .comebacks, 3),
        item("weekend_workouts_10", "Weekend Regular", "Finish workouts on 10 weekend days.",
             .activity, "sun.max.fill", .weekendDays, 10)
    ]

    private static let combos: [AchievementDefinition] = [
        item("four_streaks_7", "Full Stack", "Workout, fasting, water and learning streaks all at 7 or more at once.",
             .combo, "square.stack.3d.up.fill", .fourStreaks, 7),
        item("water_workout_30", "Fuel and Fire", "Water and workout streaks both at 30 or more at once.",
             .combo, "drop.triangle.fill", .waterWorkoutStreak, 30),
        item("rested_and_hydrated", "Recharged", "Sleep 7 or more hours and reach your water goal on the same day, 7 times.",
             .combo, "battery.100.bolt", .restedWaterDays, 7)
    ]

    private static let recovery: [AchievementDefinition] = [
        item("sleep_first", "Logged Rest", "Your first night of sleep data from Health.",
             .recovery, "bed.double.fill", .sleepNights, 1),
        item("sleep_7h_3", "Well Rested", "Sleep 7 or more hours 3 nights in a row.",
             .recovery, "moon.fill", .restedRun, 3),
        item("sleep_7h_7", "Sleep Streak", "Sleep 7 or more hours 7 nights in a row.",
             .recovery, "moon.stars.fill", .restedRun, 7),
        item("sleep_7h_30", "Sleep Champion", "Sleep 7 or more hours on 30 nights.",
             .recovery, "powersleep", .restedNights, 30),
        item("sleep_7h_100", "Dream Keeper", "Sleep 7 or more hours on 100 nights.",
             .recovery, "zzz", .restedNights, 100),
        item("mindful_first", "First Breath", "Your first mindful minutes in Health.",
             .recovery, "wind", .mindful, 1),
        item("mindful_100", "Calm Hundred", "100 mindful minutes in total.",
             .recovery, "leaf.fill", .mindful, 100),
        item("mindful_500", "Still Water", "500 mindful minutes in total.",
             .recovery, "drop.halffull", .mindful, 500),
        item("daylight_7", "Sun Seeker", "30 or more minutes of daylight on 7 days.",
             .recovery, "sun.min.fill", .daylightDays, 7),
        item("daylight_30", "Fresh Air", "30 or more minutes of daylight on 30 days.",
             .recovery, "tree.fill", .daylightDays, 30),
        item("stand_12_10", "On Your Feet", "12 stand hours on 10 days.",
             .recovery, "figure.stand", .standDays, 10),
        item("steps_10k_first", "Ten Thousand Steps", "Your first 10,000-step day.",
             .recovery, "shoeprints.fill", .stepDays, 1),
        item("steps_10k_7", "Step Streak", "10,000 steps 7 days in a row.",
             .recovery, "figure.walk", .stepRun, 7),
        item("steps_10k_30", "Thirty Strong Days", "10,000 steps on 30 days.",
             .recovery, "figure.walk.motion", .stepDays, 30),
        item("steps_1m", "Million Steps", "1,000,000 steps in total.",
             .recovery, "map.fill", .steps, 1_000_000),
        item("exercise_30_7", "Thirty a Day", "30 or more exercise minutes in Health 7 days in a row.",
             .recovery, "figure.run.circle.fill", .exerciseRun, 7)
    ]

    private static let body: [AchievementDefinition] = [
        item("fast_16h", "Sixteen Hours", "Close a fast of 16 hours or more.",
             .body, "clock.fill", .longFasts, 1),
        item("fast_16h_25", "Window Keeper", "Close 25 fasts of 16 hours or more.",
             .body, "clock.badge.checkmark.fill", .longFasts, 25),
        item("fast_18h_10", "Lean Window", "Close 10 fasts of 18 hours or more.",
             .body, "hourglass", .extraLongFasts, 10),
        item("fasts_100", "Kitchen Discipline II", "Close 100 fasting windows.",
             .body, "fork.knife.circle.fill", .fasts, 100),
        item("weigh_in_10", "Check-In", "Record your weight on 10 days.",
             .body, "scalemass", .weighIns, 10),
        item("weigh_in_50", "On the Scale", "Record your weight on 50 days.",
             .body, "chart.line.downtrend.xyaxis", .weighIns, 50),
        item("inbody_first", "First Scan", "Add your first InBody scan.",
             .body, "figure.arms.open", .scans, 1),
        item("inbody_3", "Tracking Progress", "Add 3 InBody scans.",
             .body, "chart.line.uptrend.xyaxis", .scans, 3),
        item("labs_first", "Know Your Numbers", "Add your first lab results.",
             .body, "testtube.2", .labs, 1)
    ]
}
