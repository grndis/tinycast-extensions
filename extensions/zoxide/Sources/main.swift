import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host

let host = Host.standardIO()
await host.run { start in
    switch start.command {
    case "search-directories": SearchDirectoriesCommand(start: start)
    case "add-from-finder": AddFromFinderCommand(start: start)
    default: nil
    }
}
