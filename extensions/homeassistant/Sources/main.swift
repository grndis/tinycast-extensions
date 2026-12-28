import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host

func menuKind(for command: String) -> HAMenuCommand.Kind? {
    switch command {
    case "acmenu": .ac
    case "notificationmenu": .notifications
    case "weathermenu": .weather
    case "mediaplayermenu": .mediaPlayers
    case "lightsmenu": .lights
    case "coversmenu": .covers
    case "batteriesmenu": .batteries
    case "entitiesmenu": .entities
    case "calendar": .calendar
    case "calendarmenu": .calendar
    case "entitymenu01", "entitymenu02", "entitymenu03": .singleEntity
    default: nil
    }
}

let host = Host.standardIO()
await host.run { start in
    if HAScreen.commandNames.contains(start.command), let screen = HAScreen.forCommand(start.command) {
        return HAEntitiesCommand(start: start, screen: screen)
    }
    if let kind = menuKind(for: start.command) {
        return HAMenuCommand(start: start, kind: kind)
    }
    switch start.command {
    case "connection": return ConnectionCommand(start: start)
    case "dashboard": return OpenDashboardCommand(start: start)
    case "run-service": return RunServiceCommand(start: start)
    case "toggle-ac-menu": return ToggleACMenuCommand()
    case "services": return ServicesCommand(start: start)
    case "assist": return AssistCommand(start: start)
    case "add-todo-item": return AddTodoCommand(start: start)
    default: return nil
    }
}
