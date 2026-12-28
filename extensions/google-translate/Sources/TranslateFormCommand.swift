import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host
import Foundation

actor TranslateFormCommand: Command {
    private let start: ExtensionWire.Start
    private var text = ""
    private var from: String
    private var to: String
    private var result: TranslationResult?
    private var sourceText = ""

    init(start: ExtensionWire.Start) {
        self.start = start
        if case .text(let value)? = start.preferences["lang-from"] {
            from = value.isEmpty ? "auto" : value
        } else {
            from = "auto"
        }
        if case .text(let value)? = start.preferences["lang1"] {
            to = value.isEmpty ? "en" : value
        } else {
            to = "en"
        }
    }

    private var proxy: String? {
        if case .text(let value)? = start.preferences["proxy"], !value.isEmpty { return value }
        return nil
    }

    func show(on host: Host) async {
        if let result {
            host.render(resultList(result))
        } else {
            host.render(.form(form))
        }
    }

    private var languageOptions: [ExtensionUI.Form.Option] {
        TranslateLanguages.supported.map { .init(value: $0.code, title: $0.name) }
    }

    private var form: ExtensionUI.Form {
        .init(
            fields: [
                .init(
                    id: "text", title: "Text",
                    kind: .textArea(value: text, placeholder: "Enter text to translate")),
                .init(id: "from", title: "From", kind: .dropdown(options: languageOptions, value: from)),
                .init(id: "to", title: "To", kind: .dropdown(options: languageOptions, value: to)),
            ],
            actions: [
                .init(
                    id: "translate", title: "Translate", image: .symbol("character.bubble"),
                    shortcut: .init(key: "return", modifiers: [.command]))
            ],
            focus: .init(fieldID: "text"))
    }

    func submit(_ action: String, _ values: [String: ExtensionUI.Form.Value], on host: Host) async throws {
        guard action == "translate" else { return }
        if case .text(let value) = values["text"] { text = value }
        if case .text(let value) = values["from"], !value.isEmpty { from = value }
        if case .text(let value) = values["to"], !value.isEmpty { to = value }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ExtensionUI.Form.Rejection(fieldErrors: ["text": "Enter text to translate."])
        }
        guard to != "auto" else {
            throw ExtensionUI.Form.Rejection(fieldErrors: ["to": "Pick a language to translate into."])
        }
        do {
            result = try await GoogleTranslate.translate(trimmed, from: from, to: to, proxy: proxy)
            sourceText = trimmed
            host.render(resultList(result!))
        } catch {
            throw ExtensionUI.Form.Rejection(message: explain(error))
        }
    }

    func handle(_ input: ExtensionWire.Input, on host: Host) async {
        guard case .action(let action) = input else { return }
        switch action {
        case "edit":
            result = nil
            host.render(.form(form))
        case "copy":
            guard let result else { return }
            _ = try? await host.request(.copy(text: result.text))
            await host.showHUD("Copied translation")
        case "paste":
            guard let result else { return }
            do {
                _ = try await host.request(.paste(text: result.text))
                await host.showHUD("Pasted translation")
            } catch {
                await host.showHUD(explain(error))
            }
        default:
            break
        }
    }

    private func resultList(_ result: TranslationResult) -> ExtensionUI {
        let source = result.detected.map(TranslateLanguages.name(of:)) ?? TranslateLanguages.name(of: from)
        let item = ExtensionUI.List.Item(
            id: "result", title: result.text,
            subtitle: "\(TranslateLanguages.name(of: to)) · from \(source)",
            image: .symbol("character.bubble", tint: .blue),
            actions: [
                .init(
                    id: "copy", title: "Copy Translation", image: .symbol("doc.on.doc"),
                    shortcut: .init(key: "c", modifiers: [.command])),
                .init(
                    id: "paste", title: "Paste Translation", image: .symbol("doc.on.clipboard"),
                    shortcut: .init(key: "v", modifiers: [.command, .shift])),
                .init(
                    id: "edit", title: "Edit Text", image: .symbol("pencil"),
                    shortcut: .init(key: "e", modifiers: [.command])),
            ])
        return ExtensionUI.list(.init(sections: [.init(items: [item])]))
    }
}
