import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host

let host = Host.standardIO()
await host.run { start in
    switch start.command {
    case "translate": TranslateListCommand(mode: .translate, start: start)
    case "quick-translate", "quick-translate-view": TranslateListCommand(mode: .quick, start: start)
    case "instant-translate-view": TranslateListCommand(mode: .instant, start: start)
    case "translate-form": TranslateFormCommand(start: start)
    case "instant-translate-copy": InstantTranslateCommand(start: start, pastes: false)
    case "instant-translate-paste": InstantTranslateCommand(start: start, pastes: true)
    default: nil
    }
}
