import Foundation

/// Where today's watch reading sits against the user's own 7-day average.
enum WatchTrend: Equatable, Sendable {
    case above, below, near
}

/// Plain-language explanations of each Apple Watch reading on Today: what the
/// number is, what it says, which way is good and what moves it, with a few
/// concrete ways to improve it. Plain Swift (Foundation only) so the copy is
/// unit-tested for completeness and house style.
///
/// The copy is general information for a healthy adult, kept to well-supported
/// levers (sleep, easy aerobic work, alcohol, hydration, stress, illness,
/// consistency). No diagnosis. Training tips stay low impact and never suggest
/// running (the user has Achilles tendonosis).
enum WatchMetricGuide: String, CaseIterable, Identifiable, Sendable {
    case hrv, restingHeartRate, sleep, respiratoryRate, bloodOxygen, wristTemperature, steps, daylight

    var id: String { rawValue }

    /// Which way the reading should move, for the "today versus usual" line.
    enum BetterDirection: Equatable, Sendable {
        case higher, lower, steady
    }

    /// The label on the card's tile.
    var cardLabel: String {
        switch self {
        case .hrv:              return "HRV"
        case .restingHeartRate: return "Resting heart rate"
        case .sleep:            return "Sleep"
        case .respiratoryRate:  return "Respiratory rate"
        case .bloodOxygen:      return "Blood oxygen"
        case .wristTemperature: return "Wrist temperature"
        case .steps:            return "Steps"
        case .daylight:         return "Daylight"
        }
    }

    /// The explainer's title.
    var title: String {
        switch self {
        case .hrv:              return "Heart rate variability (HRV)"
        case .restingHeartRate: return "Resting heart rate"
        case .sleep:            return "Sleep"
        case .respiratoryRate:  return "Respiratory rate"
        case .bloodOxygen:      return "Blood oxygen"
        case .wristTemperature: return "Wrist temperature"
        case .steps:            return "Steps"
        case .daylight:         return "Time in daylight"
        }
    }

    /// What the number is, in one or two sentences.
    var meaning: String {
        switch self {
        case .hrv:
            return "Your heart does not beat like a metronome. The gap between beats shifts by a few milliseconds all the time, and HRV measures how much those gaps vary. More variation usually means the calm, rest-and-recover side of your nervous system is in charge."
        case .restingHeartRate:
            return "How many times your heart beats in a minute while you are fully at rest."
        case .sleep:
            return "How long you were actually asleep last night."
        case .respiratoryRate:
            return "How many breaths you take per minute while you sleep."
        case .bloodOxygen:
            return "How topped up with oxygen your blood is, as a percent of the most it can carry."
        case .wristTemperature:
            return "How much warmer or cooler your wrist was overnight than your recent usual."
        case .steps:
            return "How many steps you have taken today."
        case .daylight:
            return "How many minutes you have spent in daylight today."
        }
    }

    /// What the number tells you.
    var whyItMatters: String {
        switch self {
        case .hrv:
            return "It is one of the best quick reads on how recovered you are. When you are rested and not fighting anything, HRV tends to sit at or above your usual. Hard training, short sleep, alcohol, stress or an oncoming cold tend to pull it down for a day or more."
        case .restingHeartRate:
            return "A fitter heart pumps more blood with each beat, so it needs fewer beats at rest. Day to day, a resting rate above your usual often means your body is carrying extra load: a short night, a hard session, alcohol, heat, too little water or the start of an illness."
        case .sleep:
            return "Sleep is when muscle repairs and your body resets the hormones that drive recovery and appetite. A short night makes training feel harder, dulls focus and mood, and tends to lower HRV and raise resting heart rate the next day."
        case .respiratoryRate:
            return "Your breathing rate during sleep is very stable from night to night, so a change stands out. A rise of a breath or two can come with illness, a heavy training load, alcohol or a poor night, sometimes before you feel anything."
        case .bloodOxygen:
            return "It shows how well your lungs move oxygen into your blood. In healthy people it barely moves, so it works as a check that things are normal more than as a number to train."
        case .wristTemperature:
            return "Your overnight temperature is fairly stable, so a shift points to something changing: an oncoming illness, a hard training day, alcohol, a late meal, or simply a warmer room or a heavier blanket."
        case .steps:
            return "Steps measure how much you move outside your workouts. Large studies link more daily steps with lower risk of heart disease and early death, with the benefit leveling off around 8,000 to 10,000 a day for adults under 60."
        case .daylight:
            return "Bright daylight, most of all in the morning, sets your body clock. That helps you feel alert in the day and sleepy at night, and it supports mood and energy. Indoor light is far dimmer than daylight, even on a cloudy day."
        }
    }

    var betterDirection: BetterDirection {
        switch self {
        case .hrv, .sleep, .steps, .daylight:       return .higher
        case .restingHeartRate:                      return .lower
        case .respiratoryRate, .bloodOxygen, .wristTemperature: return .steady
        }
    }

    /// What good looks like, against the user's own numbers.
    var goodDirection: String {
        switch self {
        case .hrv:
            return "Higher than your own average is usually better, and a steady or slowly rising trend over weeks is the real goal. Compare it only with your own numbers, never with someone else's. One low day means little; several low days in a row is a cue to ease off."
        case .restingHeartRate:
            return "Lower than your own average is usually better, and a slow drift down over months means your fitness is improving. A rise of a few beats that lasts several days is worth paying attention to."
        case .sleep:
            return "Most adults do best with 7 to 9 hours a night. Getting close to that night after night beats one long catch-up night."
        case .respiratoryRate:
            return "Steady is the goal. Most adults sit somewhere around 12 to 20 breaths a minute at rest, and your own usual number is what counts. A jump that lasts more than one night is the thing to notice."
        case .bloodOxygen:
            return "Steady in the mid to high 90s is normal for healthy adults near sea level, and small dips during sleep are common. You do not need to push it higher. A reading that stays low for days is a health question, not a training one."
        case .wristTemperature:
            return "Close to zero is normal, and changes within about half a degree are everyday noise. A rise of a degree or more, together with a lower HRV or a higher resting heart rate, is a sign your body is working on something."
        case .steps:
            return "Higher than your average is better, up to roughly 8,000 to 10,000 a day. Past that, extra steps still help, but each thousand adds less."
        case .daylight:
            return "More is better for most people. Around 20 to 30 minutes outside, some of it in the first hours after waking, is a useful daily floor."
        }
    }

    /// What pushes the number up or down.
    var whatMovesIt: String {
        switch self {
        case .hrv:
            return "Down: short or broken sleep, alcohol (even a couple of drinks), hard sessions without enough recovery, stress, too little water, illness and heavy late meals. Up: good sleep, regular easy aerobic work, a consistent routine and calmer days."
        case .restingHeartRate:
            return "Up: short sleep, alcohol, too little water, heat, late caffeine, stress, illness and stacking hard days. Down: regular aerobic training, good sleep, staying hydrated and taking easy days when you need them."
        case .sleep:
            return "Less or worse sleep: late caffeine, alcohol, bright screens late at night, a warm room, heavy late meals, shifting bedtimes and stress. More and better sleep: a fixed wake time, morning daylight, a cool dark room and a wind-down routine."
        case .respiratoryRate:
            return "Up: illness or fever, alcohol, heat, very hard training, stress and a blocked nose. Back to normal: rest and getting over whatever caused it. Training does not lower it much; think of it as a warning light, not a score."
        case .bloodOxygen:
            return "Lower readings: a loose or badly placed band, cold hands, moving during the reading, high altitude, a chest cold and breathing pauses during sleep (often with loud snoring). Getting fitter does not raise it in a meaningful way."
        case .wristTemperature:
            return "Up: illness, alcohol, heavy late meals, very hard training, a warm room and heavy bedding. Down: a cooler room or lighter bedding. Fitness does not change it; it is a signal, not a target."
        case .steps:
            return "Up: walks, errands on foot, playing with the kids, basketball and moving around during the workday. Down: long desk days, driving everywhere, rest days and illness. Swimming and most lifting add few steps, so a low count on a training day is normal."
        case .daylight:
            return "Up: morning walks, eating or taking calls outside, outdoor time with the kids and outdoor basketball. Down: indoor days, early dark in winter and a sleeve covering the watch."
        }
    }

    /// Three to five concrete, low-impact ways to move the number the right way.
    var howToImprove: [String] {
        switch self {
        case .hrv:
            return [
                "Protect sleep first: 7 to 9 hours, with the same bedtime and wake time every day, weekends included.",
                "Build an aerobic base with easy, low-impact cardio such as swimming or cycling, 2 to 3 times a week at a pace where you can still talk.",
                "Skip or limit alcohol, especially in the few hours before bed. It reliably lowers HRV the night you drink.",
                "After a hard lift or a long basketball session, keep the next day easy so HRV can rebound before the next big effort.",
                "When stress runs high, or before bed, try 5 minutes of slow breathing: about 6 breaths a minute, breathing out longer than in."
            ]
        case .restingHeartRate:
            return [
                "Aim for 150 minutes or more a week of easy to moderate cardio, such as swimming laps or cycling. It trains your heart to do more with each beat.",
                "Drink steadily through the day, and more on hot days and around basketball.",
                "Keep caffeine to the morning and alcohol to a minimum. Both raise your heart rate overnight.",
                "Sleep 7 to 9 hours. A short night often shows up as a higher resting rate the next day.",
                "If it stays well above your usual for several days and you feel worn out, make the next day a recovery day, not a training day."
            ]
        case .sleep:
            return [
                "Pick a wake time you can hold 7 days a week, and count back 8 hours for your target bedtime.",
                "Stop caffeine at least 6 to 8 hours before bed.",
                "Keep the bedroom cool, dark and quiet. Around 18 to 20 °C (65 to 68 °F) suits most people.",
                "Get outside light within an hour of waking to anchor your body clock.",
                "Dim screens and lights for the last 30 to 60 minutes, and keep alcohol out of the evening."
            ]
        case .respiratoryRate:
            return [
                "Treat a rise of 1 to 2 breaths a minute over your usual, together with a lower HRV or a higher resting heart rate, as a cue to take an easy day.",
                "Limit alcohol near bedtime, since it changes how you breathe during sleep.",
                "Keep the bedroom cool and the air clear. A stuffy nose or a hot room makes breathing work harder.",
                "Protect sleep and space out hard sessions. The habits that keep HRV up also keep this steady."
            ]
        case .bloodOxygen:
            return [
                "Wear the watch snug, about a finger's width above the wrist bone, especially at night.",
                "Compare readings with your own usual rather than chasing 100%.",
                "A stuffy nose or a chest cold can lower overnight readings, so rest more on those days.",
                "Sleeping on your side and skipping alcohol late in the evening can cut down snoring, which can cause overnight dips."
            ]
        case .wristTemperature:
            return [
                "Keep the bedroom temperature and bedding similar from night to night so real changes stand out.",
                "Read it together with HRV and resting heart rate. When all three move the wrong way, take an easy day.",
                "Limit alcohol and big meals in the last few hours before bed.",
                "Wear the watch to bed with the same snug fit every night."
            ]
        case .steps:
            return [
                "Take a 10-minute walk after meals. It adds about 1,000 steps each time and helps your blood sugar after eating.",
                "Walk the school drop-off or park farther away when you can.",
                "Walk around during phone calls.",
                "Go easy on your Achilles: if it is sore, split your walking into a few short walks instead of one long one.",
                "Set a step floor for desk days, such as 6,000, and raise it by 500 a week."
            ]
        case .daylight:
            return [
                "Get 10 to 15 minutes outside within an hour of waking, even when it is cloudy.",
                "Take one break or one phone call outside each afternoon.",
                "Pair it with steps: a short walk outdoors counts for both.",
                "Wear the watch outside your sleeve so its sensor can see the light.",
                "In strong sun, use shade and sunscreen for longer stretches. The benefit does not need a sunburn."
            ]
        }
    }

    /// How the number is measured and shown.
    var unitNote: String {
        switch self {
        case .hrv:
            return "Shown in milliseconds (ms). Apple Watch takes short readings through the day and night (it reports a measure called SDNN), so single readings are noisy. Trends over a week or more are what count."
        case .restingHeartRate:
            return "Beats per minute (bpm). Apple Watch estimates it from the times you are still, across the day and night."
        case .sleep:
            return "Hours and minutes asleep last night, as recorded by your watch. It counts time asleep, not time in bed, and it can miss short wake-ups."
        case .respiratoryRate:
            return "Breaths per minute (br/min), measured while you sleep."
        case .bloodOxygen:
            return "Percent of your blood's oxygen capacity in use (SpO2), from background wrist readings taken mostly while you are still. Wrist readings are less exact than a clinic's finger clip, and a loose band or cold hands can lower a reading."
        case .wristTemperature:
            return "Shown as the change in degrees Fahrenheit from your own 7-day average, measured while you sleep. It is skin temperature at the wrist, not your core temperature, so it cannot tell you whether you have a fever."
        case .steps:
            return "Steps counted so far today by your iPhone and watch."
        case .daylight:
            return "Minutes your watch's light sensor saw daylight today. A sleeve over the watch hides the light, so the count can come out low."
        }
    }

    /// Shown under every explainer.
    static let disclaimer = "General information for healthy adults, not medical advice. Your trend over weeks matters more than any single day."

    /// Where `today` sits against `average`, with a noise band sized to the
    /// reading: day-to-day swings inside the band read as "near".
    func trend(today: Double, average: Double) -> WatchTrend {
        let band: Double
        switch self {
        case .wristTemperature:
            band = 0.5 * 5 / 9   // half a degree Fahrenheit, in Celsius
        case .hrv, .steps, .daylight:
            band = abs(average) * 0.10
        case .bloodOxygen:
            band = abs(average) * 0.01
        case .restingHeartRate, .sleep, .respiratoryRate:
            band = abs(average) * 0.05
        }
        let difference = today - average
        if abs(difference) <= band { return .near }
        return difference > 0 ? .above : .below
    }

    /// One sentence on today versus the 7-day average, in the reading's own
    /// terms of good.
    func todayVersusUsual(_ trend: WatchTrend) -> String {
        let side: String
        switch trend {
        case .near:  return "Today is close to your 7-day average."
        case .above: side = "above"
        case .below: side = "below"
        }
        let isGood = (betterDirection == .higher && trend == .above) || (betterDirection == .lower && trend == .below)
        if isGood {
            return "Today is \(side) your 7-day average, which is the good direction for this reading."
        }
        if betterDirection == .steady {
            return "Today is \(side) your 7-day average. Steady is what you want here, so a change that lasts a few days matters more than one day."
        }
        return "Today is \(side) your 7-day average. One day like this is common; a change that lasts several days is the signal worth acting on."
    }
}
