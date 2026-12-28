import AVFoundation
import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host
import Foundation

enum TranslateListMode {
    case translate
    case quick
    case instant
}

actor TranslateListCommand: Command {
    private let mode: TranslateListMode
    private let start: ExtensionWire.Start
    private var query = ""
    /// The target chosen in the Quick Translate dropdown; starts at Language 1.
    private var quickTarget: String
    private var results: [TranslationResult] = []
    private var sourceText = ""
    private var errorMessage: String?
    private var isLoading = true
    private var translateTask: Task<Void, Never>?
    private let speech = AVSpeechSynthesizer()
    private var didSeed = false

    init(mode: TranslateListMode, start: ExtensionWire.Start) {
        self.mode = mode
        self.start = start
        if case .text(let value)? = start.preferences["lang1"], !value.isEmpty {
            quickTarget = value
        } else {
            quickTarget = "en"
        }
    }

    private func preference(_ name: String) -> String {
        if case .text(let value)? = start.preferences[name] { return value }
        return ""
    }

    private var languageFrom: String {
        let value = preference("lang-from")
        return value.isEmpty ? "auto" : value
    }
    private var targets: [String] {
        let first = preference("lang1").isEmpty ? "en" : preference("lang1")
        let second = preference("lang2")
        var list = [first]
        for target in [first, second] where !target.isEmpty && !list.contains(target) { list.append(target) }
        return list
    }
    private var proxy: String? {
        let value = preference("proxy")
        return value.isEmpty ? nil : value
    }
    private var autoInput: Bool { start.preferences["auto-input"] != .bool(false) }
    private var prioritizesCrossLanguage: Bool {
        start.preferences["prioritize-cross-language"] == .bool(true)
    }

    func show(on host: Host) async {
        guard !didSeed else { return host.render(list()) }
        didSeed = true
        if mode != .translate, autoInput {
            if let selection = try? await host.request(.selectedText), case .text(let text) = selection,
                !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                query = text
                host.render(list(isLoading: true))
                await translateNow(query, on: host)
                return
            }
        }
        isLoading = false
        host.render(list())
    }

    func handle(_ input: ExtensionWire.Input, on host: Host) async {
        switch input {
        case .search(let text, let filterID):
            var changed = text != query
            query = text
            if mode == .quick, let filterID, !filterID.isEmpty, filterID != quickTarget {
                quickTarget = filterID
                changed = true
            }
            guard changed else { return }
            scheduleTranslation(host)
        case .action(let action):
            await perform(action, on: host)
        default:
            break
        }
    }

    private func scheduleTranslation(_ host: Host) {
        translateTask?.cancel()
        let text = query
        isLoading = true
        errorMessage = nil
        host.render(list(isLoading: true))
        translateTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await self?.translateNow(text, on: host)
        }
    }

    private func translateNow(_ text: String, on host: Host) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            sourceText = ""
            errorMessage = nil
            isLoading = false
            return host.render(list())
        }
        isLoading = true
        host.render(list(isLoading: true))
        let wanted = targets
        let from = languageFrom
        let proxy = proxy
        let translate: TranslateStrategy.Translate = { text, from, to in
            try await GoogleTranslate.translate(text, from: from, to: to, proxy: proxy)
        }
        do {
            let collected: [TranslationResult]
            switch mode {
            case .translate:
                collected = try await TranslateStrategy.doubleWay(
                    trimmed, from: from, targets: wanted, translate: translate)
            case .quick:
                collected = try await TranslateStrategy.multi(
                    trimmed, from: from, targets: [quickTarget],
                    prioritizeCrossLanguage: prioritizesCrossLanguage, translate: translate)
            case .instant:
                collected = try await TranslateStrategy.multi(
                    trimmed, from: from, targets: wanted,
                    prioritizeCrossLanguage: prioritizesCrossLanguage, translate: translate)
            }
            guard !Task.isCancelled, text == query else { return }
            results = collected
            sourceText = trimmed
            errorMessage = nil
            isLoading = false
            host.render(list())
        } catch {
            guard !Task.isCancelled, text == query else { return }
            results = []
            errorMessage = explain(error)
            isLoading = false
            host.render(list())
        }
    }

    /// Raycast's rows: the translation, then Google's romanisation when there is one; the language pair
    /// sits in the trailing accessory, as "English -> Indonesian".
    private func items() -> [ExtensionUI.List.Item] {
        var rows: [ExtensionUI.List.Item] = []
        for (index, result) in results.enumerated() {
            let fromCode = result.detected ?? languageFrom
            let languages =
                "\(TranslateLanguages.name(of: fromCode)) -> \(TranslateLanguages.name(of: result.target))"
            var actions = valueActions(prefix: "Translation", index: index)
            actions.append(
                .init(
                    id: "speak:\(index)", title: "Play Text-To-Speech", image: .symbol("play"),
                    shortcut: .init(key: "t", modifiers: [.command])))
            actions.append(
                .init(
                    id: "open:\(index)", title: "Open in Google Translate", image: .symbol("safari"),
                    shortcut: .init(key: "return", modifiers: [.option])))
            rows.append(
                ExtensionUI.List.Item(
                    id: "\(result.target)-\(index)", title: result.text,
                    image: .symbol("character.bubble", tint: .blue), accessories: [.text(languages)],
                    keywords: [TranslateLanguages.name(of: result.target), sourceText], actions: actions))
            if let pronunciation = result.pronunciation, !pronunciation.isEmpty {
                var spoken = valueActions(prefix: nil, index: index, pronunciation: true)
                spoken.append(
                    .init(id: "popen:\(index)", title: "Open in Google Translate", image: .symbol("safari")))
                rows.append(
                    ExtensionUI.List.Item(
                        id: "\(result.target)-\(index)-pronunciation", title: pronunciation,
                        image: .symbol("textformat", tint: .secondary), accessories: [.text(languages)],
                        keywords: [TranslateLanguages.name(of: result.target)], actions: spoken))
            }
        }
        return rows
    }

    /// Copy and Paste, the default one first — `default-action` picks paste over copy, as in Raycast.
    private func valueActions(prefix: String?, index: Int, pronunciation: Bool = false)
        -> [ExtensionUI.Action]
    {
        let tag = pronunciation ? "p" : ""
        let copy = ExtensionUI.Action(
            id: "\(tag)copy:\(index)", title: prefix.map { "Copy \($0)" } ?? "Copy",
            image: .symbol("doc.on.doc"), shortcut: .init(key: "c", modifiers: [.command]))
        let paste = ExtensionUI.Action(
            id: "\(tag)paste:\(index)", title: prefix.map { "Paste \($0)" } ?? "Paste",
            image: .symbol("doc.on.clipboard"),
            shortcut: .init(key: "v", modifiers: [.command, .shift]))
        return preference("default-action") == "paste" ? [paste, copy] : [copy, paste]
    }

    private func list(isLoading: Bool? = nil) -> ExtensionUI {
        let loading = isLoading ?? self.isLoading
        var empty: ExtensionUI.EmptyState?
        if let errorMessage {
            empty = .init(
                kind: .failure, title: "Couldn't translate", message: errorMessage,
                action: .init(id: "retry", title: "Try Again", image: .symbol("arrow.clockwise")))
        } else if results.isEmpty, !loading {
            switch mode {
            case .translate, .quick:
                empty = .init(kind: .noData, title: "Type to translate", message: "Enter text above.")
            case .instant:
                empty = .init(kind: .noData, title: "No text selected", message: "Select text, then run again.")
            }
        } else if results.isEmpty {
            empty = .init(kind: .noData, title: "Translating…")
        } else {
            empty = .init(kind: .noMatches, title: "No matching translations")
        }
        let rows = items()
        return ExtensionUI.list(
            .init(
                sections: rows.isEmpty ? [] : [.init(items: rows)],
                isLoading: loading, handlesSearch: true,
                searchPlaceholder: "Enter text to translate…",
                filter: mode == .quick ? Self.targetFilter : nil,
                emptyState: empty,
                controls: mode == .translate ? nil : .init(searchText: query)))
    }

    private static let targetFilter = ExtensionUI.Filter(
        title: "Target Language",
        options: TranslateLanguages.supported.filter { $0.code != TranslateLanguages.auto.code }
            .map { ExtensionUI.Filter.Option(id: $0.code, title: $0.name) })

    private func perform(_ action: String, on host: Host) async {
        if action == "retry" {
            return await translateNow(query, on: host)
        }
        let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let index = Int(parts[1]), results.indices.contains(index) else { return }
        let result = results[index]
        if parts[0] == "pcopy" || parts[0] == "ppaste" {
            guard let pronunciation = result.pronunciation else { return }
            if parts[0] == "pcopy" {
                _ = try? await host.request(.copy(text: pronunciation))
                await host.showHUD("Copied")
            } else {
                _ = try? await host.request(.paste(text: pronunciation))
            }
            return
        }
        switch parts[0] {
        case "popen":
            await openOnGoogleTranslate(result)
        case "copy":
            _ = try? await host.request(.copy(text: result.text))
            await host.showHUD("Copied translation")
        case "paste":
            do {
                _ = try await host.request(.paste(text: result.text))
                await host.showHUD("Pasted translation")
            } catch {
                await host.showHUD(explain(error))
            }
        case "speak":
            let utterance = AVSpeechUtterance(string: result.text)
            utterance.voice = AVSpeechSynthesisVoice(language: result.target)
            speech.stopSpeaking(at: .immediate)
            speech.speak(utterance)
        case "open":
            await openOnGoogleTranslate(result)
        default:
            break
        }
    }

    private func openOnGoogleTranslate(_ result: TranslationResult) async {
        var components = URLComponents(string: "https://translate.google.com/")!
        let source = result.detected ?? languageFrom
        components.queryItems = [
            URLQueryItem(name: "sl", value: source),
            URLQueryItem(name: "tl", value: result.target),
            URLQueryItem(name: "text", value: sourceText),
            URLQueryItem(name: "op", value: "translate"),
        ]
        if let url = components.url { await host.open(url) }
    }
}
