import AVFoundation
import SwiftUI
import os

/// The two switches under Settings > Look > Sounds and haptics. Each reads
/// as on until the person turns it off.
enum AppFeedbackSettings {
    static let soundsKey = "feedback.soundsEnabled"
    static let hapticsKey = "feedback.hapticsEnabled"

    static func soundsEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: soundsKey) as? Bool ?? true
    }

    static func hapticsEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: hapticsKey) as? Bool ?? true
    }
}

/// The app's sounds: short tones made in code, so no audio file ships with
/// the app.
enum AppSound: String, CaseIterable, Sendable {
    /// A confirmed log: water, a meal, practice minutes.
    case log
    /// A session, or a day's goal, finished.
    case complete
    /// A milestone unlocked.
    case milestone

    /// The notes that make the sound, in seconds from its start.
    var notes: [ToneSynth.Note] {
        switch self {
        case .log:
            return [ToneSynth.Note(frequency: 880.00, start: 0, duration: 0.14)]
        case .complete:
            return [ToneSynth.Note(frequency: 659.25, start: 0, duration: 0.14),
                    ToneSynth.Note(frequency: 987.77, start: 0.11, duration: 0.24)]
        case .milestone:
            return [ToneSynth.Note(frequency: 523.25, start: 0, duration: 0.14),
                    ToneSynth.Note(frequency: 659.25, start: 0.10, duration: 0.14),
                    ToneSynth.Note(frequency: 783.99, start: 0.20, duration: 0.14),
                    ToneSynth.Note(frequency: 1046.50, start: 0.30, duration: 0.36)]
        }
    }

    /// When two sounds are asked for at once, the higher rank is the one heard.
    var rank: Int {
        switch self {
        case .log: return 0
        case .complete: return 1
        case .milestone: return 2
        }
    }
}

/// Builds a short tone as a WAV file in memory: sine notes with a quick
/// attack and a decay, 16-bit mono. Pure, so it is tested without audio.
enum ToneSynth {
    struct Note: Equatable, Sendable {
        /// Hertz.
        let frequency: Double
        /// Seconds from the start of the sound.
        let start: Double
        /// Seconds.
        let duration: Double
    }

    static let sampleRate = 44_100

    /// The mixed notes as 16-bit samples. `volume` is the peak of one note,
    /// from 0 to 1; overlapping notes are clipped to full scale.
    static func samples(for notes: [Note], volume: Double = 0.3) -> [Int16] {
        let rate = Double(sampleRate)
        let length = notes.map { $0.start + $0.duration }.max() ?? 0
        let count = Int((length * rate).rounded(.up))
        guard count > 0 else { return [] }
        var mix = [Double](repeating: 0, count: count)
        for note in notes {
            let first = Int(note.start * rate)
            let noteCount = Int(note.duration * rate)
            guard first >= 0, noteCount > 0 else { continue }
            for index in 0..<noteCount where first + index < count {
                let time = Double(index) / rate
                let attack = min(1, time / 0.005)
                let decay = exp(-5 * time / note.duration)
                // The last 10 ms fade to zero, so the note ends without a click.
                let release = min(1, Double(noteCount - index) / (0.01 * rate))
                mix[first + index] += sin(2 * Double.pi * note.frequency * time) * attack * decay * release
            }
        }
        return mix.map { Int16((max(-1, min(1, $0 * volume)) * Double(Int16.max)).rounded()) }
    }

    /// A complete WAV file: the 44-byte header, then the samples.
    static func wavData(for notes: [Note]) -> Data {
        let samples = samples(for: notes)
        let dataSize = UInt32(samples.count * 2)
        var data = Data(capacity: 44 + samples.count * 2)
        func append<Value: FixedWidthInteger>(_ value: Value) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36) + dataSize)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        append(UInt32(16))                  // size of the format block
        append(UInt16(1))                   // PCM
        append(UInt16(1))                   // mono
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))      // bytes per second
        append(UInt16(2))                   // bytes per sample frame
        append(UInt16(16))                  // bits per sample
        data.append(contentsOf: Array("data".utf8))
        append(dataSize)
        for sample in samples { append(sample) }
        return data
    }
}

/// Plays the app's sounds as ambient audio: the ring switch silences them,
/// they play alongside music, and they never interrupt other audio.
@MainActor
final class SoundPlayer {
    static let shared = SoundPlayer()

    /// A sound asked for this soon after another counts as the same moment.
    nonisolated static let overlapWindow: TimeInterval = 0.6

    private var players: [AppSound: AVAudioPlayer] = [:]
    private var sessionReady = false
    private var lastSound: AppSound?
    private var lastPlayed = Date.distantPast

    /// No sound in tests: nobody listens, and a CI simulator has no audio route.
    private static let isTesting = ProcessInfo.processInfo.arguments.contains("--ui-testing")
        || ProcessInfo.processInfo.arguments.contains("--unit-testing")

    private init() {}

    func play(_ sound: AppSound, now: Date = Date()) {
        guard !Self.isTesting, AppFeedbackSettings.soundsEnabled() else { return }
        guard Self.shouldPlay(sound, after: lastSound, elapsed: now.timeIntervalSince(lastPlayed)) else { return }
        if let lastSound, lastSound != sound { players[lastSound]?.stop() }
        prepareSession()
        do {
            let player = try players[sound] ?? AVAudioPlayer(data: ToneSynth.wavData(for: sound.notes),
                                                              fileTypeHint: AVFileType.wav.rawValue)
            players[sound] = player
            player.currentTime = 0
            player.play()
            lastSound = sound
            lastPlayed = now
        } catch {
            Logger.app.error("Sound \(sound.rawValue, privacy: .public) did not play: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// One action can confirm a log and finish a session in the same moment.
    /// Inside the overlap window only a higher-ranked sound replaces the one
    /// that just started; after it, every sound plays.
    nonisolated static func shouldPlay(_ sound: AppSound, after last: AppSound?, elapsed: TimeInterval) -> Bool {
        guard let last, elapsed >= 0, elapsed < overlapWindow else { return true }
        return sound.rank > last.rank
    }

    private func prepareSession() {
        guard !sessionReady else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            sessionReady = true
        } catch {
            Logger.app.error("Audio session was not set for sounds: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// `sensoryFeedback` that follows the Haptics switch, with an optional sound
/// that follows the Sounds switch. Both fire on the same change of `trigger`.
private struct AppHapticModifier<Trigger: Equatable>: ViewModifier {
    @AppStorage(AppFeedbackSettings.hapticsKey) private var hapticsEnabled = true
    private let feedback: SensoryFeedback
    private let sound: AppSound?
    private let trigger: Trigger
    private let condition: (@Sendable (Trigger, Trigger) -> Bool)?

    init(feedback: SensoryFeedback, sound: AppSound?, trigger: Trigger,
         condition: (@Sendable (Trigger, Trigger) -> Bool)?) {
        self.feedback = feedback
        self.sound = sound
        self.trigger = trigger
        self.condition = condition
    }

    func body(content: Content) -> some View {
        let enabled = hapticsEnabled
        let condition = condition
        let sound = sound
        return content
            .sensoryFeedback(feedback, trigger: trigger) { old, new in
                enabled && (condition?(old, new) ?? true)
            }
            .onChange(of: trigger) { old, new in
                guard let sound, condition?(old, new) ?? true else { return }
                SoundPlayer.shared.play(sound)
            }
    }
}

extension View {
    /// A haptic on each change of `trigger`, unless Haptics is off in
    /// Settings > Look, and `sound` unless Sounds is off there.
    func appHaptic<Trigger: Equatable>(_ feedback: SensoryFeedback, sound: AppSound? = nil,
                                       trigger: Trigger) -> some View {
        modifier(AppHapticModifier(feedback: feedback, sound: sound, trigger: trigger, condition: nil))
    }

    /// As above, only for the changes `condition` accepts.
    func appHaptic<Trigger: Equatable>(_ feedback: SensoryFeedback, sound: AppSound? = nil, trigger: Trigger,
                                       condition: @escaping @Sendable (Trigger, Trigger) -> Bool) -> some View {
        modifier(AppHapticModifier(feedback: feedback, sound: sound, trigger: trigger, condition: condition))
    }
}
