# Sounds and vibration handoff (2026-12-27)

Branch `claude/sounds-and-haptics`, cut from `claude/settings-regroup` (it
adds a section to the Look group that branch creates). Merge the regroup
first.

## Why

Owner's ask on 2026-12-27: add sounds and vibration feedback. The app had no
sound at all. It had 15 haptic call sites on the iPhone, with no way to turn
them off.

## What changed

- **`PersonalOptimization/Services/AppFeedback.swift`** (new):
  - `AppSound`: three sounds, `log`, `complete` and `milestone`.
  - `ToneSynth`: builds each sound as a WAV file in memory from sine notes
    with a quick attack and a decay. No audio file ships with the app.
  - `SoundPlayer`: plays them as ambient audio, so the ring switch silences
    them, they play alongside music and they never interrupt other audio.
    When two sounds are asked for within 0.6 s, only the higher-ranked one is
    heard (a set that both confirms a log and finishes a session plays the
    finish sound once). It stays silent under the test launch arguments.
  - `appHaptic(_:sound:trigger:)`: `sensoryFeedback` that follows the
    Vibration switch, with an optional sound that follows the Sounds switch.
- **Every `sensoryFeedback` on the iPhone now goes through `appHaptic`**, so
  the Vibration switch covers all 15. Sounds were added where a haptic
  already marked the moment:

| Moment | Sound |
|---|---|
| Any confirmed log (the banner from `LogFeedbackCenter`) | log |
| Lift, swim, basketball or custom session finished | complete |
| Today's workout card turns to trained | complete |
| A daily progress bar crosses a milestone | complete |
| The milestone sheet opens | milestone |

- **Settings > Look > Sounds and vibration**: two switches, both on by
  default (`feedback.soundsEnabled`, `feedback.hapticsEnabled` in the app's
  defaults). Turning Sounds on plays the log sound once.

The audio session category becomes ambient the first time a sound plays. The
One Piece clips are the only other audio in the app; they now also mix with
music where they used to pause it.

Two source files are new (`AppFeedback.swift`, `AppFeedbackTests.swift`).
Both are inside `sources` paths in `project.yml` and were added by hand to the
checked-in project next to `ActiveStatusService.swift` and
`PrivacyPolicyTests.swift`.

## Tests

`AppFeedbackTests`: both switches read on until turned off; each sound's WAV
header and sizes are right; each starts and ends at silence, is audible, not
clipped and under a second; the overlap rule.

## Not verified

- Nothing was built or run for iOS locally. `AppFeedback.swift` type-checks
  with Swift 6 and warnings as errors against the macOS SDK with the audio
  session line stubbed, and the three sounds were generated on the Mac and
  read back as valid 44.1 kHz 16-bit mono WAV (0.14 s, 0.35 s, 0.66 s).
- How they sound on the phone's speaker, and their level next to music, is
  the owner's call. The level is one constant (`volume` in
  `ToneSynth.samples`), and each sound is one list of notes in `AppSound`.
- The milestone sheet's haptic only fires when one unlock replaces another
  on an open sheet (as before this change); the sound plays when it opens.

## Not in this change

- The Watch: its 23 haptic calls are unchanged and not behind the switch,
  and it plays no sound of its own.
- Reminders: still the four opt-in kinds. More reminder kinds and asking for
  them in first-time setup are the next piece of work.
