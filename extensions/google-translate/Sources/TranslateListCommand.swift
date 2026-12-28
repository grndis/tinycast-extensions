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
        case .search(let text, _):
            guard text != query else { return }
            query = text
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
        var collected: [TranslationResult] = []
        var failure: String?
        for target in wanted {
            do {
                var result = try await GoogleTranslate.translate(
                    trimmed, from: from, to: target, proxy: proxy)
                result = TranslationResult(
                    text: result.text, detected: result.detected, target: target)
                collected.append(result)
            } catch {
                failure = explain(error)
            }
        }
        guard !Task.isCancelled, text == query else { return }
        results = collected
        sourceText = trimmed
        errorMessage = collected.isEmpty ? failure : nil
        isLoading = false
        host.render(list())
    }

    private var items: [ExtensionUI.List.Item] {
        results.enumerated().map { index, result in
            let source = result.detected.map(TranslateLanguages.name(of:))
            let subtitle =
                source.map { "\(TranslateLanguages.name(of: result.target)) · from \($0)" }
                ?? TranslateLanguages.name(of: result.target)
            return ExtensionUI.List.Item(
                id: "\(result.target)-\(index)", title: result.text, subtitle: subtitle,
                image: .symbol("character.bubble", tint: .blue),
                accessories: [.tag(result.target, color: .blue)],
                keywords: [TranslateLanguages.name(of: result.target), sourceText],
                actions: [
                    ExtensionUI.Action(
                        id: "copy:\(index)", title: "Copy Translation",
                        image: .symbol("doc.on.doc"), shortcut: .init(key: "c", modifiers: [.command])),
                    ExtensionUI.Action(
                        id: "paste:\(index)", title: "Paste Translation",
                        image: .symbol("doc.on.clipboard"),
                        shortcut: .init(key: "v", modifiers: [.command, .shift])),
                    ExtensionUI.Action(
                        id: "speak:\(index)", title: "Speak Translation",
                        image: .symbol("speaker.wave.2"),
                        shortcut: .init(key: "s", modifiers: [.command, .shift])),
                    ExtensionUI.Action(
                        id: "open:\(index)", title: "Open in Google Translate",
                        image: .symbol("safari")),
                ])
        }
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
        return ExtensionUI.list(
            .init(
                sections: items.isEmpty ? [] : [.init(items: items)],
                isLoading: loading, handlesSearch: true,
                searchPlaceholder: "Enter text to translate…",
                emptyState: empty,
                controls: mode == .translate ? nil : .init(searchText: query)))
    }

    private func perform(_ action: String, on host: Host) async {
        if action == "retry" {
            return await translateNow(query, on: host)
        }
        let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let index = Int(parts[1]), results.indices.contains(index) else { return }
        let result = results[index]
        switch parts[0] {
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
            var components = URLComponents(string: "https://translate.google.com/")!
            let source = result.detected ?? languageFrom
            components.queryItems = [
                URLQueryItem(name: "sl", value: source),
                URLQueryItem(name: "tl", value: result.target),
                URLQueryItem(name: "text", value: sourceText),
                URLQueryItem(name: "op", value: "translate"),
            ]
            if let url = components.url { await host.open(url) }
        default:
            break
        }
    }
}
