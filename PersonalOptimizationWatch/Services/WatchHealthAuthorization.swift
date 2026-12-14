import Foundation
import HealthKit
import Observation
import os

#if os(watchOS)

/// Health access for the watch's own workouts. Requested once, the first time
/// the Train page opens (and before a workout if still undecided), for exactly
/// what a live workout records and reads:
/// - share: workouts, active energy, walking/running, cycling and swimming
///   distance, and the user's workout effort score;
/// - read: heart rate, active energy, those distances, resting heart rate,
///   and the user's and Apple's estimated workout effort scores.
/// Without workout sharing the Train page shows "Health access needed" with a
/// way to ask again instead of failing silently.
@Observable
@MainActor
final class WatchHealthAuthorization {
    static let shared = WatchHealthAuthorization()

    enum Status: Equatable, Sendable {
        /// Not checked yet.
        case unknown
        /// Health has not asked the user yet.
        case notDetermined
        case authorized
        /// The user turned workout sharing off.
        case denied
        /// No Health on this device.
        case unavailable
    }

    private(set) var status: Status = .unknown
    private(set) var isRequesting = false
    /// True once this launch asked (or found nothing left to ask), so the UI
    /// can point to Settings instead of offering a prompt that will not show.
    private(set) var hasAsked = false
    private(set) var lastError: String?

    @ObservationIgnored private let store = HKHealthStore()
    @ObservationIgnored private let logger = Logger.healthkit

    var needsAccess: Bool { status == .notDetermined || status == .denied }

    static var shareTypes: Set<HKSampleType> {
        [
            HKObjectType.workoutType(),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.distanceWalkingRunning),
            HKQuantityType(.distanceCycling),
            HKQuantityType(.distanceSwimming),
            HKQuantityType(.workoutEffortScore)
        ]
    }

    static var readTypes: Set<HKObjectType> {
        [
            HKQuantityType(.heartRate),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.distanceWalkingRunning),
            HKQuantityType(.distanceCycling),
            HKQuantityType(.distanceSwimming),
            HKQuantityType(.restingHeartRate),
            HKQuantityType(.workoutEffortScore),
            HKQuantityType(.estimatedWorkoutEffortScore)
        ]
    }

    /// Reads the workout sharing status (the one Health reports).
    func refresh() {
        guard HKHealthStore.isHealthDataAvailable() else {
            status = .unavailable
            return
        }
        switch store.authorizationStatus(for: HKObjectType.workoutType()) {
        case .sharingAuthorized: status = .authorized
        case .sharingDenied: status = .denied
        case .notDetermined: status = .notDetermined
        @unknown default: status = .notDetermined
        }
    }

    /// Shows Health's prompt when Health says there is something to ask
    /// (first launch, or types added since the last answer); otherwise only
    /// refreshes the status.
    func requestIfNeeded() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            status = .unavailable
            return
        }
        guard !isRequesting else { return }
        do {
            let requestStatus = try await store.statusForAuthorizationRequest(toShare: Self.shareTypes,
                                                                              read: Self.readTypes)
            if requestStatus == .shouldRequest {
                await request()
            } else {
                hasAsked = true
            }
        } catch {
            lastError = error.localizedDescription
            logger.error("Watch Health request status failed: \(error.localizedDescription, privacy: .public)")
        }
        refresh()
    }

    /// Asks Health for access now. Health shows its prompt only once per set
    /// of types; after that the answer can only change in Settings.
    func request() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            status = .unavailable
            return
        }
        isRequesting = true
        defer { isRequesting = false }
        do {
            try await store.requestAuthorization(toShare: Self.shareTypes, read: Self.readTypes)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            logger.error("Watch Health authorization failed: \(error.localizedDescription, privacy: .public)")
        }
        hasAsked = true
        refresh()
    }
}

#endif
