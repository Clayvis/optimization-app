import XCTest
import HealthKit
import SwiftData
@testable import PersonalOptimization

/// Exercises `HealthKitObserverService` against a `FakeHKObserverBackend`.
/// xctest can't grant HK authorization, so we never touch a real
/// HKHealthStore — the seam lets us prove the registration, idempotency,
/// and update-dispatch wiring without it.
@MainActor
final class HealthKitObserverServiceTests: XCTestCase {

    func test_startObserving_registersAllDefaultTypes() async throws {
        let fake = FakeHKObserverBackend()
        let service = HealthKitObserverService(backend: fake)
        let container = try InMemoryContainer.make()
        await service.startObserving(modelContainer: container)
        XCTAssertEqual(fake.observedTypes.count, HealthKitObserverService.allObservedTypes.count)
        XCTAssertTrue(service.isObserving)
        XCTAssertEqual(service.observedTypes.count, HealthKitObserverService.allObservedTypes.count)
    }

    func test_startObserving_enablesImmediateBackgroundDelivery() async throws {
        let fake = FakeHKObserverBackend()
        let service = HealthKitObserverService(backend: fake)
        let container = try InMemoryContainer.make()
        await service.startObserving(modelContainer: container)
        XCTAssertEqual(fake.backgroundDeliveryRequests.count, HealthKitObserverService.allObservedTypes.count)
        XCTAssertTrue(fake.backgroundDeliveryRequests.allSatisfy { $0.1 == .immediate })
    }

    func test_startObserving_isIdempotent() async throws {
        let fake = FakeHKObserverBackend()
        let service = HealthKitObserverService(backend: fake)
        let container = try InMemoryContainer.make()
        await service.startObserving(modelContainer: container)
        await service.startObserving(modelContainer: container)
        // Second call must not double-register.
        XCTAssertEqual(fake.observedTypes.count, HealthKitObserverService.allObservedTypes.count)
        XCTAssertEqual(fake.backgroundDeliveryRequests.count, HealthKitObserverService.allObservedTypes.count)
    }

    func test_startObserving_skipsWhenHealthKitUnavailable() async throws {
        let fake = FakeHKObserverBackend()
        fake.isHealthDataAvailable = false
        let service = HealthKitObserverService(backend: fake)
        let container = try InMemoryContainer.make()
        await service.startObserving(modelContainer: container)
        XCTAssertFalse(service.isObserving)
        XCTAssertTrue(fake.observedTypes.isEmpty)
        XCTAssertTrue(fake.backgroundDeliveryRequests.isEmpty)
    }

    func test_observerFire_routesThroughHandleUpdate() async throws {
        let fake = FakeHKObserverBackend()
        let service = HealthKitObserverService(backend: fake, skipsDataSync: true)
        let container = try InMemoryContainer.make()
        await service.startObserving(modelContainer: container)

        let exp = expectation(forNotification: .healthKitObserverDidFire, object: nil)
        fake.fireObserver(for: HKQuantityType(.restingHeartRate))
        await fulfillment(of: [exp], timeout: 3)
    }

    func test_fastObserverFire_routesThroughFastPath() async throws {
        let fake = FakeHKObserverBackend()
        let service = HealthKitObserverService(backend: fake, skipsDataSync: true)
        let container = try InMemoryContainer.make()
        await service.startObserving(modelContainer: container)

        let exp = expectation(forNotification: .healthKitObserverDidFire, object: nil)
        fake.fireObserver(for: HKQuantityType(.activeEnergyBurned))
        await fulfillment(of: [exp], timeout: 3)
    }

    func test_stopObserving_disablesBackgroundDeliveryAndStopsAll() async throws {
        let fake = FakeHKObserverBackend()
        let service = HealthKitObserverService(backend: fake)
        let container = try InMemoryContainer.make()
        await service.startObserving(modelContainer: container)
        await service.stopObserving()
        XCTAssertFalse(service.isObserving)
        XCTAssertEqual(fake.disableAllCalls, 1)
        XCTAssertEqual(fake.stopAllCalls, 1)
        XCTAssertTrue(service.observedTypes.isEmpty)
    }

    func test_startObserving_continuesAfterBackgroundDeliveryError() async throws {
        let fake = FakeHKObserverBackend()
        // First enable-call throws; the service should log and proceed with
        // the remaining types rather than aborting the whole registration.
        fake.backgroundDeliveryError = NSError(domain: "test", code: 1)
        let service = HealthKitObserverService(backend: fake)
        let container = try InMemoryContainer.make()
        await service.startObserving(modelContainer: container)
        XCTAssertTrue(service.isObserving)
        XCTAssertEqual(fake.observedTypes.count, HealthKitObserverService.allObservedTypes.count)
    }
    func test_successiveActivityDeliveriesAreNotDropped() async throws {
        let fake = FakeHKObserverBackend()
        let service = HealthKitObserverService(backend: fake, skipsDataSync: true)
        let container = try InMemoryContainer.make()
        await service.startObserving(modelContainer: container)
        let notification = expectation(forNotification: .healthKitObserverDidFire, object: nil)
        notification.expectedFulfillmentCount = 2
        await fake.fireObserverAndWait(for: HKQuantityType(.activeEnergyBurned))
        await fake.fireObserverAndWait(for: HKQuantityType(.activeEnergyBurned))
        await fulfillment(of: [notification], timeout: 3)
    }

    /// Both delivery paths refresh the Lock Screen through the shared kind of
    /// coordinator (status only, never starting the activity), and the handler
    /// that HealthKit's completion waits on returns only after that pass ran.
    func test_observerFires_refreshStatusThroughCoordinatorBeforeReturning() async throws {
        let fake = FakeHKObserverBackend()
        let passes = StatusPassLog()
        let coordinator = StatusRefreshCoordinator { _, startIfNeeded, reminders in
            passes.starts.append(startIfNeeded)
            passes.reminders.append(reminders)
        }
        let service = HealthKitObserverService(backend: fake, skipsDataSync: true, statusRefresh: coordinator)
        let container = try InMemoryContainer.make()
        await service.startObserving(modelContainer: container)

        await fake.fireObserverAndWait(for: HKQuantityType(.restingHeartRate))
        XCTAssertEqual(passes.starts, [false], "The heavy path refreshed status before its handler returned")
        await fake.fireObserverAndWait(for: HKQuantityType(.activeEnergyBurned))
        XCTAssertEqual(passes.starts, [false, false], "The fast path refreshed status before its handler returned")
        XCTAssertEqual(passes.reminders, [false, false], "Health deliveries leave habit reminders alone")
    }

}

/// Records the passes an injected StatusRefreshCoordinator ran.
@MainActor
private final class StatusPassLog {
    var starts: [Bool] = []
    var reminders: [Bool] = []
}
