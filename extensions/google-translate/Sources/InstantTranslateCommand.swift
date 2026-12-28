import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host
import Foundation

struct InstantTranslateCommand: Command {
    private let start: ExtensionWire.Start
    private let pastes: Bool

    init(start: ExtensionWire.Start, pastes: Bool) {
        self.start = start
        self.pastes = pastes
    }

    private func preference(_ name: String) -> String {
        if case .text(let value)? = start.preferences[name] { return value }
        return ""
    }

    func show(on host: Host) async {
        do {
            guard let selection = try await host.request(.selectedText),
                case .text(let text) = selection,
                !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                host.finish(hud: "No text selected")
                return
            }
            let from = preference("lang-from").isEmpty ? "auto" : preference("lang-from")
            let target = preference("lang1").isEmpty ? "en" : preference("lang1")
            let proxy = preference("proxy").isEmpty ? nil : preference("proxy")
            let result = try await GoogleTranslate.translate(text, from: from, to: target, proxy: proxy)
            let action = preference("default-action").isEmpty ? "copy" : preference("default-action")
            if pastes {
                _ = try await host.request(.paste(text: result.text))
                host.finish(hud: "Pasted translation")
            } else {
                _ = try await host.request(.copy(text: result.text))
                host.finish(hud: action == "paste" ? "Copied translation" : "Copied translation")
            }
        } catch {
            host.finish(hud: explain(error))
        }
    }
}
