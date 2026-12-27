import XCTest
@testable import PersonalOptimization

/// The Sounds and Vibration switches, and the tones made in code.
final class AppFeedbackTests: XCTestCase {

    func test_settings_readOnUntilTurnedOff() throws {
        let name = "AppFeedbackTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(AppFeedbackSettings.soundsEnabled(in: defaults), "Sounds are on until turned off")
        XCTAssertTrue(AppFeedbackSettings.hapticsEnabled(in: defaults), "Vibration is on until turned off")
        defaults.set(false, forKey: AppFeedbackSettings.soundsKey)
        XCTAssertFalse(AppFeedbackSettings.soundsEnabled(in: defaults))
        XCTAssertTrue(AppFeedbackSettings.hapticsEnabled(in: defaults), "Each switch is its own")
        defaults.set(false, forKey: AppFeedbackSettings.hapticsKey)
        XCTAssertFalse(AppFeedbackSettings.hapticsEnabled(in: defaults))
    }

    func test_wav_hasAValidHeaderAndAllTheSamples() {
        for sound in AppSound.allCases {
            let samples = ToneSynth.samples(for: sound.notes)
            let data = ToneSynth.wavData(for: sound.notes)
            XCTAssertEqual(data.count, 44 + samples.count * 2, sound.rawValue)
            XCTAssertEqual(String(decoding: data[0..<4], as: UTF8.self), "RIFF", sound.rawValue)
            XCTAssertEqual(String(decoding: data[8..<16], as: UTF8.self), "WAVEfmt ", sound.rawValue)
            XCTAssertEqual(String(decoding: data[36..<40], as: UTF8.self), "data", sound.rawValue)
            XCTAssertEqual(Self.littleEndian(data[4..<8]), UInt32(36 + samples.count * 2), "RIFF size, \(sound.rawValue)")
            XCTAssertEqual(Self.littleEndian(data[24..<28]), UInt32(ToneSynth.sampleRate), "Sample rate, \(sound.rawValue)")
            XCTAssertEqual(Self.littleEndian(data[40..<44]), UInt32(samples.count * 2), "Data size, \(sound.rawValue)")
        }
    }

    func test_samples_startAndEndSilentAndAreNeverClipped() {
        for sound in AppSound.allCases {
            let samples = ToneSynth.samples(for: sound.notes)
            XCTAssertFalse(samples.isEmpty, sound.rawValue)
            XCTAssertEqual(samples.first, 0, "\(sound.rawValue) starts at zero, so it does not click")
            XCTAssertLessThan(abs(Int(samples.last ?? Int16.max)), 400, "\(sound.rawValue) ends near zero, so it does not click")
            let peak = samples.map { abs(Int($0)) }.max() ?? 0
            XCTAssertGreaterThan(peak, 2_000, "\(sound.rawValue) can be heard")
            XCTAssertLessThan(peak, Int(Int16.max), "\(sound.rawValue) is not clipped")
            XCTAssertLessThan(Double(samples.count) / Double(ToneSynth.sampleRate), 1.0, "\(sound.rawValue) is under a second")
        }
    }

    func test_noNotesMakeAnEmptySound() {
        XCTAssertTrue(ToneSynth.samples(for: []).isEmpty)
        XCTAssertEqual(ToneSynth.wavData(for: []).count, 44, "Only the header")
    }

    /// One action can confirm a log and finish a session in the same moment.
    func test_overlap_onlyABiggerSoundReplacesOneThatJustStarted() {
        XCTAssertTrue(SoundPlayer.shouldPlay(.log, after: nil, elapsed: 0))
        XCTAssertFalse(SoundPlayer.shouldPlay(.log, after: .log, elapsed: 0.1), "Two quick logs sound once")
        XCTAssertFalse(SoundPlayer.shouldPlay(.log, after: .complete, elapsed: 0.1))
        XCTAssertTrue(SoundPlayer.shouldPlay(.complete, after: .log, elapsed: 0.1))
        XCTAssertTrue(SoundPlayer.shouldPlay(.milestone, after: .complete, elapsed: 0.1))
        XCTAssertTrue(SoundPlayer.shouldPlay(.log, after: .milestone, elapsed: SoundPlayer.overlapWindow),
                      "After the window every sound plays")
    }

    private static func littleEndian(_ bytes: Data) -> UInt32 {
        bytes.enumerated().reduce(UInt32(0)) { $0 | (UInt32($1.element) << UInt32(8 * $1.offset)) }
    }
}
