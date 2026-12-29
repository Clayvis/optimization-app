import Foundation

/// Grand Line skin wording for achievements, keyed by registry id. The
/// standard name and description stay in the registry; this table is read
/// only while the skin is on (`AchievementDefinition.title` and `detail`).
/// It covers the first catalog and the health and habit expansion. Active-day
/// series already take their island names from the Voyage map.
enum AchievementPirateCopy {
    struct Line: Sendable, Equatable {
        let name: String
        let description: String
    }

    static func line(for id: String) -> Line? { lines[id] }

    static let lines: [String: Line] = original.merging(healthAndHabits) { first, _ in first }

    private static let original: [String: Line] = [
        "first_lift": Line(name: "First Armament", description: "Coated your arms in Armament Haki: your first lift."),
        "first_basketball": Line(name: "Davy Back Debut",
                    description: "Played your first game on deck: your first basketball session."),
        "first_swim": Line(name: "No Devil Fruit Here",
                    description: "Swam the sea a fruit user never could: your first swim."),
        "first_custom_activity": Line(name: "Own Fighting Style", description: "Logged your first custom activity."),
        "first_hydration": Line(name: "First Barrel Tapped", description: "Logged your first ounce of fresh water."),
        "first_fast_complete": Line(name: "Rations Held", description: "Closed your first fasting window."),
        "first_intention": Line(name: "Course Plotted", description: "Set your first implementation intention."),
        "first_coach_insight": Line(name: "Word from the Navigator", description: "Got your first Coach insight."),
        "ten_workouts": Line(name: "Ten Battles", description: "Logged 10 total workouts."),
        "fifty_workouts": Line(name: "Fifty Battles", description: "Logged 50 total workouts."),
        "tonnage_25k": Line(name: "Anchor Hauler I", description: "Hauled 25,000 lb total."),
        "tonnage_100k": Line(name: "Anchor Hauler II", description: "Hauled 100,000 lb total."),
        "pool_2000m": Line(name: "Calm Belt Crossing", description: "2,000 meters of swim distance."),
        "hydration_30days": Line(name: "Barrels Never Dry", description: "Filled your water barrels on 30 days."),
        "fasts_30": Line(name: "Galley Discipline I", description: "Closed 30 fasting windows."),
        "learning_10h": Line(name: "Ten Hours of Charts", description: "Logged 10 hours of Observation Haki training."),
        "two_weeks_two_disciplines": Line(name: "Two Swords Style",
                    description: "Armament and Observation streaks at 14 or more at once."),
        "three_disciplines_week": Line(name: "Three Swords Style",
                    description: "Workout, water and learning streaks at 7 or more at once."),
        "all_eight_states": Line(name: "Every Face of the Crew", description: "Saw all 8 captain moods at least once."),
        "schedule_customized": Line(name: "Charted Your Own Course",
                    description: "Edited or added at least 3 custom schedule blocks."),
        "five_intentions": Line(name: "Master Shipwright", description: "Have 5 active implementation intentions."),
        "diagnostics_clean": Line(name: "Below the Waterline", description: "Opened Diagnostics and checked the hull."),
        "three_in_a_row": Line(name: "Three Islands Running",
                    description: "3 days in a row at 75% of the voyage or better."),
        "perfect_week": Line(name: "Perfect Voyage", description: "7 days where every scheduled goal was completed.")
    ]

    private static let healthAndHabits: [String: Line] = [
        "water_streak_3": Line(name: "Fresh Water Stocked", description: "Filled the water barrels 3 days running."),
        "water_streak_5": Line(name: "Fish-Man Island Warrior",
                    description: "Filled the water barrels 5 days running. The sea is on your side."),
        "water_streak_14": Line(name: "Aqua Laguna Survivor", description: "Filled the water barrels 14 days running."),
        "water_streak_30": Line(name: "Water 7 Shipwright", description: "Filled the water barrels 30 days running."),
        "morning_water_7": Line(name: "Dawn Watch", description: "Tapped a barrel before 10 AM on 7 days."),
        "morning_water_30": Line(name: "Dawn Patrol", description: "Tapped a barrel before 10 AM on 30 days."),
        "workout_streak_3": Line(name: "Gear Second", description: "Armament Haki streak of 3."),
        "workout_streak_7": Line(name: "Gear Third", description: "Armament Haki streak of 7."),
        "workout_streak_30": Line(name: "Gear Fourth", description: "Armament Haki streak of 30."),
        "learning_streak_7": Line(name: "Poneglyph Reader", description: "Observation Haki goal met 7 days running."),
        "learning_streak_30": Line(name: "Scholar of Ohara", description: "Observation Haki goal met 30 days running."),
        "fasting_streak_7": Line(name: "Rations Kept", description: "Rations streak of 7."),
        "fasting_streak_30": Line(name: "Hunger of the Grand Line", description: "Rations streak of 30."),
        "food_streak_7": Line(name: "Galley Regular", description: "Logged meals 7 days running."),
        "food_streak_30": Line(name: "Seeker of the All Blue", description: "Logged meals 30 days running."),
        "active_run_14": Line(name: "Unbroken Voyage", description: "On deck 14 days running."),
        "active_run_30": Line(name: "Will of D.", description: "On deck 30 days running."),
        "active_run_100": Line(name: "Endless Voyage", description: "On deck 100 days running."),
        "perfect_day_first": Line(name: "Made Port", description: "Every voyage goal done in a single day."),
        "perfect_days_30": Line(name: "Emperor of the Sea", description: "Every voyage goal done on 30 days."),
        "comeback": Line(name: "Escaped Impel Down", description: "Back in the fight after 7 or more days away."),
        "comeback_3": Line(name: "Unsinkable", description: "Back in the fight after 7 or more days away, 3 times."),
        "weekend_workouts_10": Line(name: "Shore Leave Drills", description: "Trained on 10 weekend days."),
        "four_streaks_7": Line(name: "Grand Fleet",
                    description: "Armament, rations, water and Observation streaks all at 7 or more at once."),
        "water_workout_30": Line(name: "Conqueror's Awakening",
                    description: "Water and Armament streaks both at 30 or more at once."),
        "rested_and_hydrated": Line(name: "Sunny Repairs",
                    description: "Slept 7 hours and filled the water barrels on the same day, 7 times."),
        "sleep_first": Line(name: "Hammock Hung", description: "Your first night of sleep logged below deck."),
        "sleep_7h_3": Line(name: "Swordsman's Nap", description: "7 or more hours of sleep 3 nights running."),
        "sleep_7h_7": Line(name: "Calm Seas", description: "7 or more hours of sleep 7 nights running."),
        "sleep_7h_30": Line(name: "Dreams of Laugh Tale", description: "7 or more hours of sleep on 30 nights."),
        "sleep_7h_100": Line(name: "Hammock Legend", description: "7 or more hours of sleep on 100 nights."),
        "mindful_first": Line(name: "Mantra", description: "Your first mindful minutes. Hear the voice of all things."),
        "mindful_100": Line(name: "Skypiea Calm", description: "100 mindful minutes in total."),
        "mindful_500": Line(name: "Voice of All Things", description: "500 mindful minutes in total."),
        "daylight_7": Line(name: "Sunny Days", description: "30 or more minutes of daylight on 7 days."),
        "daylight_30": Line(name: "Sun on the Lawn Deck", description: "30 or more minutes of daylight on 30 days."),
        "stand_12_10": Line(name: "All Hands on Deck", description: "12 stand hours on 10 days."),
        "steps_10k_first": Line(name: "Land Ho", description: "Your first 10,000-step day on land."),
        "steps_10k_7": Line(name: "Long Ring Long Land", description: "10,000 steps 7 days running."),
        "steps_10k_30": Line(name: "Thirty Islands Walked", description: "10,000 steps on 30 days."),
        "steps_1m": Line(name: "Walked the Grand Line", description: "1,000,000 steps in total."),
        "exercise_30_7": Line(name: "Rumble Ball", description: "30 or more exercise minutes 7 days running."),
        "fast_16h": Line(name: "Ration Discipline", description: "Held rations for 16 hours or more."),
        "fast_16h_25": Line(name: "Ration Master", description: "Held rations for 16 hours or more, 25 times."),
        "fast_18h_10": Line(name: "Adrift and Unbroken", description: "Held rations for 18 hours or more, 10 times."),
        "fasts_100": Line(name: "Galley Discipline II", description: "Closed 100 fasting windows."),
        "weigh_in_10": Line(name: "Bounty Weigh-In", description: "Stepped on the scale on 10 days."),
        "weigh_in_50": Line(name: "Bounty Scale", description: "Stepped on the scale on 50 days."),
        "inbody_first": Line(name: "Doctor's Checkup", description: "Your first InBody scan in the sick bay."),
        "inbody_3": Line(name: "Doctor's Regular", description: "3 InBody scans in the sick bay."),
        "labs_first": Line(name: "Reindeer Doctor's Lab", description: "Added your first lab results.")
    ]
}
