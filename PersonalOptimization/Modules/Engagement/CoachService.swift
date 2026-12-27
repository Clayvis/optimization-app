import Foundation
import SwiftData
import os

enum CoachServiceError: LocalizedError {
    case missingAPIKey
    case workoutAlreadyStarted
    case generationFailed(Error)

    var errorDescription: String? {
        switch self {
        case .workoutAlreadyStarted: return "Finish your current suggested workout before replacing its plan."
        case .missingAPIKey: return "Optional: add your Anthropic API key in Settings to turn on Coach notes."
        case .generationFailed(let underlying): return "Coach insight failed: \(underlying.localizedDescription)"
        }
    }
}

@MainActor
final class CoachService {
    let modelContext: ModelContext
    let timezone: TimeZone
    let api: CoachAPIInvoking
    let now: () -> Date
    let logger = Logger.coach

    /// One day in seconds. Cache TTL.
    private let cacheTTL: TimeInterval = 24 * 60 * 60

    /// `api` nil is the live client, counted against the daily AI allowance.
    init(modelContext: ModelContext,
         timezone: TimeZone = TimeZone.current,
         api: CoachAPIInvoking? = nil,
         now: @escaping () -> Date = Date.init) {
        self.modelContext = modelContext
        self.timezone = timezone
        self.api = api ?? LiveCoachAPI(budget: TokenBudgetService.forUser(modelContext: modelContext))
        self.now = now
    }

    /// Returns a cached insight if one exists in the last 24h. Otherwise hits the
    /// Claude API and persists the result. Returns CoachInsight without throwing
    /// on cache hit; on API failure throws CoachServiceError.
    func todayInsight() async throws -> CoachInsight {
        if let cached = mostRecentInsight(), now().timeIntervalSince(cached.generatedAt) < cacheTTL {
            return cached
        }
        return try await generateAndPersist(refresh: false)
    }

    /// Forces a fresh API call, increments refreshCount on the existing cached row
    /// (or creates a new one if none yet today).
    func refresh() async throws -> CoachInsight {
        return try await generateAndPersist(refresh: true)
    }

    /// The latest cached insight if any, regardless of age. Used by views to render
    /// stale content with a "last updated X hours ago" hint while a refresh runs.
    func cachedInsight() -> CoachInsight? {
        mostRecentInsight()
    }

    // MARK: - Internals

    private func generateAndPersist(refresh: Bool) async throws -> CoachInsight {
        let profile = ensureProfile()
        let context = gatherContext(profile: profile)
        let style = profile.motivationStyle
        let customStylePrompt = profile.customStylePrompt
        let model = profile.anthropicModel
        let systemPrompt = Self.systemPrompt(style: style, customStylePrompt: customStylePrompt)

        let response: ClaudeAPIClient.Response
        do {
            response = try await api.complete(
                model: model,
                systemPrompt: systemPrompt,
                userPrompt: context.summaryForPrompt,
                maxTokens: 256
            )
        } catch ClaudeAPIError.missingAPIKey {
            throw CoachServiceError.missingAPIKey
        } catch {
            throw CoachServiceError.generationFailed(error)
        }

        let trimmed = response.text.trimmingCharacters(in: .whitespacesAndNewlines)

        let cal = jstCalendar()
        let today = cal.startOfDay(for: now())
        if refresh, let existing = mostRecentInsight(), cal.isDate(existing.generatedAt, inSameDayAs: today) {
            existing.generatedAt = now()
            existing.insightText = trimmed
            existing.contextSummary = context.summaryForPrompt
            existing.tokenUsage = response.totalTokens
            existing.refreshCount += 1
            modelContext.saveOrLog()
            logger.info("Coach insight refreshed; tokens=\(response.totalTokens, privacy: .public) refreshCount=\(existing.refreshCount, privacy: .public)")
            return existing
        }

        let insight = CoachInsight(
            generatedAt: now(),
            insightText: trimmed,
            contextSummary: context.summaryForPrompt,
            tokenUsage: response.totalTokens,
            refreshCount: 0
        )
        modelContext.insert(insight)
        modelContext.saveOrLog()
        logger.info("Coach insight generated; tokens=\(response.totalTokens, privacy: .public)")
        return insight
    }

    private func mostRecentInsight() -> CoachInsight? {
        var descriptor = FetchDescriptor<CoachInsight>(
            sortBy: [SortDescriptor(\.generatedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return modelContext.fetchFirstOrNil(descriptor)
    }

    func ensureProfile() -> UserProfile {
        if let existing = modelContext.fetchFirstOrNil(FetchDescriptor<UserProfile>()) {
            return existing
        }
        let p = UserProfile()
        modelContext.insert(p)
        modelContext.saveOrLog()
        return p
    }

    func jstCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        return cal
    }

    /// System prompt is locked per M3.6_SPEC. Style placeholder is filled from profile.
    static func systemPrompt(style: String, customStylePrompt: String?) -> String {
        let resolvedStyle: String = {
            if style == "custom", let custom = customStylePrompt, !custom.isEmpty {
                return "custom: \(custom)"
            }
            return style
        }()
        return """
        You are a holistic optimizer combining the perspectives of a strength coach,
        nutritionist, and life coach. Read the user's day-in-context and produce
        ONE concise insight (max 80 words).

        Style: \(resolvedStyle).

        Rules:
        - No filler. No motivational platitudes. No em dashes.
        - Anchor advice to specific data points from the context.
        - Identity framing: speak to who they are, not what they did.
        - One actionable nudge, max.
        - If their data shows they need rest, prescribe rest.
        """
    }
}
