import Foundation
import Observation
import os

/// The optional One Piece skin ("Grand Line"), for the owner's install only.
///
/// Off and hidden by default. The Settings switch appears only after the
/// skin is unlocked on this install (Settings > Data and about > About, hold the Version row
/// for two seconds), so nobody else who installs the app sees it. Turning the
/// skin off restores the standard app exactly: the skin only changes colors,
/// wording, the mascot art and adds its own screen. It never touches stored
/// data.
///
/// The Watch has no switch of its own: it follows the iPhone through the sync
/// snapshot (`PhoneSnapshot.grandLineSkin`).
@MainActor
@Observable
final class GrandLineSkin {
    static let shared = GrandLineSkin(environment: .current)

    nonisolated static let unlockedKey = "grandLine.unlocked"
    nonisolated static let enabledKey = "grandLine.enabled"
    /// UI tests launch with this argument to turn the skin on for that launch.
    nonisolated static let uiTestArgument = "--ui-testing-grand-line"

    /// Whether the skin shows right now. Readable from any thread, because
    /// `Theme` colors resolve while views render. Only `shared` updates it.
    nonisolated static var isActive: Bool { activeLock.withLock { $0 } }
    private nonisolated static let activeLock = OSAllocatedUnfairLock(initialState: false)

    /// The switch may be shown on this install.
    private(set) var isUnlocked: Bool
    /// The owner turned the skin on.
    private(set) var isEnabled: Bool
    var isActive: Bool { isUnlocked && isEnabled }

    /// Where the two flags live. Nil keeps them in memory only (unit and UI
    /// tests, so a test never leaves the skin on for the next launch).
    private let defaults: UserDefaults?
    private let publishesGlobally: Bool

    /// How the shared instance should start, read from the process.
    struct LaunchEnvironment: Sendable {
        var isUnitTesting: Bool
        var isUITesting: Bool
        var uiTestWantsSkin: Bool

        static var current: LaunchEnvironment {
            let info = ProcessInfo.processInfo
            return LaunchEnvironment(
                isUnitTesting: info.arguments.contains("--unit-testing")
                    || info.environment["XCTestConfigurationFilePath"] != nil
                    || info.environment["XCTestBundlePath"] != nil,
                isUITesting: info.arguments.contains("--ui-testing"),
                uiTestWantsSkin: info.arguments.contains(GrandLineSkin.uiTestArgument)
            )
        }
    }

    private convenience init(environment: LaunchEnvironment) {
        if environment.isUITesting {
            let on = environment.uiTestWantsSkin
            self.init(defaults: nil, unlocked: on, enabled: on, publishesGlobally: true)
        } else if environment.isUnitTesting {
            self.init(defaults: nil, unlocked: false, enabled: false, publishesGlobally: true)
        } else {
            self.init(defaults: .standard, publishesGlobally: true)
        }
    }

    /// Test seam: an instance that never changes `GrandLineSkin.isActive`.
    convenience init(defaults: UserDefaults?) {
        self.init(defaults: defaults, publishesGlobally: false)
    }

    private init(defaults: UserDefaults?, unlocked: Bool? = nil, enabled: Bool? = nil, publishesGlobally: Bool) {
        self.defaults = defaults
        self.publishesGlobally = publishesGlobally
        self.isUnlocked = unlocked ?? defaults?.bool(forKey: Self.unlockedKey) ?? false
        self.isEnabled = enabled ?? defaults?.bool(forKey: Self.enabledKey) ?? false
        publish()
    }

    /// The owner's hidden gesture. Unlocking shows the switch; locking again
    /// also turns the skin off, so a locked install always looks standard.
    func setUnlocked(_ unlocked: Bool) {
        isUnlocked = unlocked
        if !unlocked { isEnabled = false }
        save()
    }

    func setEnabled(_ enabled: Bool) {
        guard isUnlocked || !enabled else { return }
        isEnabled = enabled
        save()
    }

    /// Watch side: mirror what the iPhone shows. Nil (an older iPhone build
    /// that sends no value) leaves the Watch as it is.
    func applyFromPhone(_ active: Bool?) {
        guard let active, active != isActive else { return }
        isUnlocked = active
        isEnabled = active
        save()
    }

    private func save() {
        defaults?.set(isUnlocked, forKey: Self.unlockedKey)
        defaults?.set(isEnabled, forKey: Self.enabledKey)
        publish()
    }

    private func publish() {
        guard publishesGlobally else { return }
        let active = isActive
        Self.activeLock.withLock { $0 = active }
    }
}
