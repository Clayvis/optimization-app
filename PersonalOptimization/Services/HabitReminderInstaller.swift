import Foundation
import SwiftData
import UserNotifications
import os

extension Notification.Name {
    /// Posted when the user taps a reminder. `object` is a deep-link host
    /// ("fast", "water", "today", ...), routed by RootView like an
    /// `personaloptimization://` URL.
    static let openAppRoute = Notification.Name("com.rawlins.PersonalOptimization.openAppRoute")
}

/// Keeps the reminders the user turned on in Settings in step with the app:
/// on launch, on foreground, after a log and when a switch changes. Each
/// refresh rebuilds the next week from the user's own fasting schedule,
/// water log, wake time, workouts and practice, then replaces the pending
/// "reminder." requests. Nothing is scheduled while every switch is off or
/// notifications are not allowed.
@MainActor
enum HabitReminderInstaller {
    static let days = 7

    private static var running = false
    private static var again = false

    static func refresh(context: ModelContext, now: Date = Date()) async {
        guard !ProcessInfo.processInfo.arguments.contains("--ui-testing"),
              !ProcessInfo.processInfo.arguments.contains("--unit-testing") else { return }
        // Serialize: launch, foreground and a log can all ask at once. A
        // request that arrives mid-refresh runs once more at the end.
        if running { again = true; return }
        running = true
        defer { running = false }
        var at = now
        repeat {
            again = false
            await install(context: context, now: at)
            at = Date()
        } while again
    }

    private static func install(context: ModelContext, now: Date) async {
        let service = NotificationService.shared
        let settings = HabitReminderSettings.current()
        guard settings.anyEnabled else {
            await service.replaceHabitReminders([], timezone: .current)
            return
        }
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        do {
            _ = try await service.register()
        } catch {
            Logger.app.warning("Reminder register failed: \(error.localizedDescription, privacy: .public)")
            return
        }

        let timezone = UserCalendar.timezone(modelContext: context)
        // No profile yet means onboarding hasn't run; there's no schedule to follow.
        guard let profile = context.fetchFirstOrNil(FetchDescriptor<UserProfile>()) else { return }
        let config: ScheduleConfig
        do {
            config = try ScheduleConfigLoader.loadCached()
        } catch {
            Logger.app.error("Reminders skipped, schedule config unavailable: \(error.localizedDescription, privacy: .public)")
            return
        }
        let fasting = FastingService(modelContext: context, timezone: timezone)
        let hydration = HydrationService.forUser(modelContext: context)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        let current = fasting.currentWindow(at: now, profile: profile)
        var fastDays: [HabitReminderPlan.FastDay] = []
        var anchor = current?.start ?? now
        // No fast reminders at all when the user does not fast.
        for _ in 0..<(FastingPlan.read(from: profile).enabled ? days : 0) {
            let window = fasting.windowStartingOnDay(of: anchor, profile: profile)
            fastDays.append(HabitReminderPlan.FastDay(
                start: window.start, end: window.end,
                waterTargetOz: hydration.targetRange(for: window.end).lowerBound))
            anchor = cal.date(byAdding: .day, value: 1, to: anchor) ?? anchor.addingTimeInterval(86_400)
        }

        let history = context.fetchOrEmpty(FetchDescriptor<CompletionHistory>())
        let waterTargets = (0..<days).map { offset in
            hydration.targetRange(for: cal.date(byAdding: .day, value: offset, to: now)
                                  ?? now.addingTimeInterval(Double(offset) * 86_400)).lowerBound
        }
        let plan = HabitReminderPlan.make(HabitReminderPlan.Inputs(
            now: now,
            timezone: timezone,
            settings: settings,
            fastDays: fastDays,
            fastInProgress: fasting.hasManualFastInProgress(asOf: now),
            currentFastAlreadyEnded: current != nil && fasting.activeFastWindow(at: now, profile: profile) == nil,
            waterLoggedTodayOz: hydration.intakeForDay(of: now),
            trainedToday: AdaptiveNotificationTiming.shouldSuppressIfAlreadyLogged(
                domain: .workout, history: history, asOf: now, timezone: timezone),
            // One wake time across the app: the one set in Time anchors.
            wakeHHMM: profile.wakeHHMM,
            // Someone with their own water goal stops water reminders an
            // hour before the bedtime they chose; the bundled 21:00 stays for
            // profiles on the bundled table.
            waterCutoffHHMM: HydrationGoal.dailyOz(for: profile) != nil
                ? (HydrationGoal.cutoffHHMM(bedtimeHHMM: profile.bedtimeHHMM) ?? config.hydrationCutoffTime)
                : config.hydrationCutoffTime,
            days: days,
            waterTargetsOz: waterTargets,
            practicedToday: AdaptiveNotificationTiming.shouldSuppressIfAlreadyLogged(
                domain: .learning, history: history, asOf: now, timezone: timezone),
            // The evening learning anchor from Time anchors.
            practiceHHMM: profile.learningWindowStartHHMM
        ))
        await service.replaceHabitReminders(plan.reminders, timezone: timezone)
    }
}
