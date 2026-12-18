import Foundation
import SwiftData
import os

extension CoachService {
    // MARK: - Weekly program (Coach v2)

    /// Generates a WeeklyProgram for the upcoming week. Idempotent per
    /// `weekStartDate` (`programWeekStart`: next Monday on a Sunday, this
    /// week's Monday otherwise).
    func generateWeeklyProgrammingPass(profile: UserProfile? = nil,
                                       forceRefresh: Bool = false) async throws -> WeeklyProgram {
        let resolvedProfile = profile ?? ensureProfile()
        let weekStart = Self.programWeekStart(for: now(), calendar: jstCalendar())

        if !forceRefresh, let existing = existingWeeklyProgram(weekStart: weekStart) {
            return existing
        }

        let context = gatherFullContext(profile: resolvedProfile)
        let systemPrompt = CoachPrompts.system(
            for: .weeklyProgram,
            style: resolvedProfile.motivationStyle,
            customStylePrompt: resolvedProfile.customStylePrompt
        )
        let response: ClaudeAPIClient.Response
        do {
            response = try await api.complete(
                model: resolvedProfile.anthropicModel,
                systemPrompt: systemPrompt,
                userPrompt: context.summaryForPrompt,
                maxTokens: CoachPrompts.defaultMaxTokens(for: .weeklyProgram)
            )
        } catch ClaudeAPIError.missingAPIKey {
            throw CoachServiceError.missingAPIKey
        } catch {
            throw CoachServiceError.generationFailed(error)
        }

        let parsed = parseWeeklyProgram(jsonText: response.text)
        let program = upsertWeeklyProgram(weekStart: weekStart)
        program.generatedAt = now()
        program.programJSON = parsed.programJSON
        program.coachNarrative = parsed.narrative
        program.statusRaw = WeeklyProgramStatus.active.rawValue
        program.tokenUsage = response.totalTokens
        program.modelUsed = resolvedProfile.anthropicModel
        modelContext.saveOrLog()
        logger.info("Weekly program generated weekStart=\(weekStart, privacy: .public) tokens=\(response.totalTokens, privacy: .public)")
        return program
    }

    /// The weekly program for the week `programWeekStart` names, if any.
    func activeWeeklyProgram() -> WeeklyProgram? {
        existingWeeklyProgram(weekStart: Self.programWeekStart(for: now(), calendar: jstCalendar()))
    }

    /// The Monday a weekly program covers: on Sunday the coming week (the
    /// Sunday pass plans ahead), on other days this week's Monday.
    static func programWeekStart(for date: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: date)
        let weekday = ProtocolRules.isoWeekday(for: today, calendar: calendar)
        let delta = weekday == 7 ? 1 : 1 - weekday
        return calendar.date(byAdding: .day, value: delta, to: today) ?? today
    }

    private func existingWeeklyProgram(weekStart: Date) -> WeeklyProgram? {
        let descriptor = FetchDescriptor<WeeklyProgram>(
            predicate: #Predicate<WeeklyProgram> { $0.weekStartDate == weekStart }
        )
        return modelContext.fetchFirstOrNil(descriptor)
    }

    private func upsertWeeklyProgram(weekStart: Date) -> WeeklyProgram {
        if let existing = existingWeeklyProgram(weekStart: weekStart) { return existing }
        let new = WeeklyProgram(weekStartDate: weekStart, generatedAt: now())
        modelContext.insert(new)
        return new
    }

    private struct ParsedWeeklyProgram {
        var narrative: String
        var programJSON: String
    }

    private func parseWeeklyProgram(jsonText: String) -> ParsedWeeklyProgram {
        let cleaned = stripCodeFences(jsonText)
        guard let data = cleaned.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {  // MARK: try? justified - best-effort decode/fetch; nil result is acceptable.
            return ParsedWeeklyProgram(
                narrative: jsonText.trimmingCharacters(in: .whitespacesAndNewlines),
                programJSON: "{}"
            )
        }
        let narrative = (obj["narrative"] as? String) ?? ""
        var programJSON = "{}"
        if let days = obj["days"],
           let daysData = try? JSONSerialization.data(withJSONObject: days),  // MARK: try? justified - best-effort decode/fetch; nil result is acceptable.
           let daysString = String(data: daysData, encoding: .utf8) {
            programJSON = daysString
        }
        return ParsedWeeklyProgram(narrative: narrative, programJSON: programJSON)
    }

    private func stripCodeFences(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let fenceLeading = "```json"
        let fenceLeading2 = "```"
        if s.hasPrefix(fenceLeading) { s = String(s.dropFirst(fenceLeading.count)) }
        else if s.hasPrefix(fenceLeading2) { s = String(s.dropFirst(fenceLeading2.count)) }
        if s.hasSuffix("```") { s = String(s.dropLast(3)) }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
