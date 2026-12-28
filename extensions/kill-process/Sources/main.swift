import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host

let host = Host.standardIO()
await host.run { start in
    switch start.command {
    case "index": KillProcessCommand(preferences: start.preferences)
    default: nil
    }
}
