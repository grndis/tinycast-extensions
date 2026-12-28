import Foundation

/// Raycast's translation rules (`google-translate/src/simple-translate.ts`), ported:
/// which target is used when the text is already in the wanted language, how several targets are
/// ordered, and the two-way translation of the Translate view.
enum TranslateStrategy {
    typealias Translate = @Sendable (String, String, String) async throws -> TranslationResult

    static func sameLanguage(_ left: String, _ right: String) -> Bool {
        guard !left.isEmpty, !right.isEmpty else { return false }
        let a = left.lowercased(), b = right.lowercased()
        if a == b { return true }
        return a.split(separator: "-").first == b.split(separator: "-").first
    }

    /// `simpleTranslate`: use the first target; when the text is already in that language and there is a
    /// second target, use the second one instead — before and, with Auto-Detect, after detection.
    static func simple(
        _ text: String, from: String, targets: [String], translate: Translate
    ) async throws -> TranslationResult {
        var target = targets.first ?? ""
        if from != "auto", targets.count > 1, sameLanguage(from, target) { target = targets[1] }
        var result = try await translate(text, from, target)
        if from == "auto", targets.count > 1, let detected = result.detected,
            sameLanguage(detected, target)
        {
            target = targets[1]
            result = try await translate(text, from, target)
        }
        return result
    }

    /// `multiTranslate`: one translation per target in the configured order; `prioritizeCrossLanguage`
    /// moves results whose source and target are the same language to the end.
    static func multi(
        _ text: String, from: String, targets: [String], prioritizeCrossLanguage: Bool, translate: Translate
    ) async throws -> [TranslationResult] {
        var results: [TranslationResult] = []
        var lastError: (any Error)?
        for target in targets {
            do {
                results.append(try await simple(text, from: from, targets: [target], translate: translate))
            } catch {
                lastError = error
            }
        }
        if results.isEmpty, let lastError { throw lastError }
        guard prioritizeCrossLanguage else { return results }
        let isSame: (TranslationResult) -> Bool = { sameLanguage($0.detected ?? from, $0.target) }
        return results.filter { !isSame($0) } + results.filter(isSame)
    }

    /// `doubleWayTranslate`: the Translate view translates both ways. With Auto-Detect the way back
    /// translates the result into the detected language; with a fixed source both directions run on the
    /// typed text, as Raycast does.
    static func doubleWay(
        _ text: String, from: String, targets: [String], translate: Translate
    ) async throws -> [TranslationResult] {
        guard !text.isEmpty else { return [] }
        if from == "auto" {
            let first = try await simple(text, from: from, targets: targets, translate: translate)
            guard let detected = first.detected, !detected.isEmpty else { return [first] }
            let second = try await simple(
                first.text, from: first.target, targets: [detected], translate: translate)
            return [first, second]
        }
        let firstTarget = targets.first ?? ""
        let target = targets.count > 1 && sameLanguage(from, firstTarget) ? targets[1] : firstTarget
        async let forward = simple(text, from: from, targets: [target], translate: translate)
        async let backward = simple(text, from: target, targets: [from], translate: translate)
        return [try await forward, try await backward]
    }
}
