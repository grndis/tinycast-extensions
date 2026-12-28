import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host
import Foundation

actor HAMenuCommand: Command {
    enum Kind {
        case ac, notifications, weather, mediaPlayers, lights, covers, batteries, entities
        case singleEntity
        case calendar
    }

    private let start: ExtensionWire.Start
    private let kind: Kind
    private let client: HomeAssistantClient?

    init(start: ExtensionWire.Start, kind: Kind) {
        self.start = start
        self.kind = kind
        client = HAConfig(start: start).map(HomeAssistantClient.init(config:))
    }

    func show(on host: Host) async {
        guard let client else {
            return host.render(.menuBar(.init(title: "HA", sections: [.init(items: [.label("Configure Home Assistant")])])))
        }
        do {
            let entities = try await client.visibleStates()
            host.render(.menuBar(menu(with: entities)))
        } catch {
            host.render(
                .menuBar(
                    .init(
                        title: "HA", image: .symbol("exclamationmark.triangle"),
                        tooltip: explain(error),
                        sections: [.init(items: [.label("Home Assistant didn't answer", subtitle: explain(error))])])))
        }
    }

    func handle(_ input: ExtensionWire.Input, on host: Host) async {
        guard case .action(let action) = input, let client else { return }
        do {
            try await perform(action, on: client)
        } catch {
            await host.showHUD(explain(error))
        }
        await show(on: host)
    }

    private func perform(_ action: String, on client: HomeAssistantClient) async throws {
        let parts = action.split(separator: ":", maxSplits: 3).map(String.init)
        switch parts.first {
        case "svc":
            guard parts.count == 4 else { return }
            try await client.callService(
                "\(parts[1]).\(parts[2])", entityID: parts[3].isEmpty ? nil : parts[3])
        case "hvac":
            guard parts.count == 3 else { return }
            try await client.callService(
                "climate.set_hvac_mode", entityID: parts[2], data: ["hvac_mode": parts[1]])
        default:
            break
        }
    }

    // MARK: Menus

    private func commandPreference(_ name: String) -> String {
        if case .text(let value)? = start.commandPreferences?[name] { return value }
        return ""
    }

    private func menu(with entities: [HAEntity]) -> ExtensionUI.MenuBar {
        switch kind {
        case .lights:
            let lights = entities.filter { $0.domain == "light" }
            let on = lights.filter(\.isOn).count
            return .init(
                title: "\(on)", image: .symbol("lightbulb"),
                tooltip: "\(on) of \(lights.count) lights are on",
                sections: [
                    .init(
                        items: lights.isEmpty
                            ? [.label("No lights")]
                            : lights.map { entity in
                                .action(
                                    id: "svc:light:toggle:\(entity.entityID)",
                                    title: entity.friendlyName, subtitle: entity.state,
                                    isChecked: entity.isOn)
                            })
                ])
        case .covers:
            let covers = entities.filter { $0.domain == "cover" }
            let open = covers.filter { $0.state == "open" }.count
            return .init(
                title: "\(open)", image: .symbol("blinds.horizontal.closed"),
                tooltip: "\(open) of \(covers.count) covers are open",
                sections: [
                    .init(
                        items: covers.isEmpty
                            ? [.label("No covers")]
                            : covers.map { entity in
                                .submenu(
                                    entity.friendlyName,
                                    sections: [
                                        .init(items: [
                                            .action(id: "svc:cover:open_cover:\(entity.entityID)", title: "Open"),
                                            .action(id: "svc:cover:close_cover:\(entity.entityID)", title: "Close"),
                                            .action(id: "svc:cover:stop_cover:\(entity.entityID)", title: "Stop"),
                                        ])
                                    ])
                            })
                ])
        case .batteries:
            let batteries = entities.filter { $0.domain == "sensor" && $0.deviceClass == "battery" }
            return .init(
                image: .symbol("battery.50"), tooltip: "Battery levels",
                sections: [
                    .init(
                        items: batteries.isEmpty
                            ? [.label("No battery sensors")]
                            : batteries.map { entity in
                                .label(entity.friendlyName, subtitle: entity.stateText)
                            })
                ])
        case .weather:
            let weather = entities.first { $0.domain == "weather" }
            let title = weather.map { "\($0.attributes["temperature"]?.stringValue ?? "—")°" }
            var items: [ExtensionUI.MenuBar.Item] = []
            if let weather {
                items.append(.label(weather.friendlyName, subtitle: weather.state))
                for key in ["humidity", "wind_speed", "pressure", "temperature"] {
                    if let value = weather.attributes[key] {
                        items.append(.label(key.capitalized, subtitle: value.display))
                    }
                }
            } else {
                items.append(.label("No weather entity"))
            }
            return .init(
                title: title, image: .symbol("cloud.sun"), tooltip: weather?.state,
                sections: [.init(items: items)])
        case .mediaPlayers:
            let players = entities.filter { $0.domain == "media_player" }
            let playing = players.filter { $0.state == "playing" }.count
            return .init(
                title: "\(playing)", image: .symbol("play.tv"), tooltip: "\(playing) playing",
                sections: [
                    .init(
                        items: players.isEmpty
                            ? [.label("No media players")]
                            : players.map { entity in
                                .submenu(
                                    entity.friendlyName,
                                    sections: [
                                        .init(items: [
                                            .action(
                                                id: "svc:media_player:media_play_pause:\(entity.entityID)",
                                                title: entity.state == "playing" ? "Pause" : "Play"),
                                            .action(
                                                id: "svc:media_player:media_next_track:\(entity.entityID)",
                                                title: "Next Track"),
                                            .action(
                                                id: "svc:media_player:media_previous_track:\(entity.entityID)",
                                                title: "Previous Track"),
                                            .action(
                                                id: "svc:media_player:turn_off:\(entity.entityID)",
                                                title: "Turn Off"),
                                        ])
                                    ])
                            })
                ])
        case .ac:
            let climates = entities.filter { $0.domain == "climate" }
            let on = climates.filter(\.isOn).count
            return .init(
                title: "\(on)", image: .symbol("air.conditioner.horizontal"),
                tooltip: "\(on) of \(climates.count) climate devices are on",
                sections: [
                    .init(
                        items: climates.isEmpty
                            ? [.label("No climate devices")]
                            : climates.map { entity in
                                .submenu(
                                    entity.friendlyName,
                                    sections: [
                                        .init(items: [
                                            .action(
                                                id: "svc:climate:turn_on:\(entity.entityID)", title: "Turn On",
                                                isChecked: entity.isOn),
                                            .action(
                                                id: "svc:climate:turn_off:\(entity.entityID)", title: "Turn Off"),
                                        ]),
                                        .init(
                                            title: "Mode",
                                            items: ["heat", "cool", "auto", "off"].map { mode in
                                                .action(
                                                    id: "hvac:\(mode):\(entity.entityID)",
                                                    title: mode.capitalized,
                                                    isChecked: entity.state == mode)
                                            }),
                                    ])
                            })
                ])
        case .notifications:
            let notifications = entities.filter {
                $0.domain == "persistent_notification" || $0.domain == "update" || $0.deviceClass == "battery"
            }
            return .init(
                title: "\(notifications.count)", image: .symbol("bell"),
                tooltip: "Persistent notifications, updates and low batteries",
                sections: [
                    .init(
                        items: notifications.isEmpty
                            ? [.label("Nothing to report")]
                            : notifications.prefix(20).map { entity in
                                .label(entity.friendlyName, subtitle: entity.stateText)
                            })
                ])
        case .calendar:
            let calendars = entities.filter { $0.domain == "calendar" }
            return .init(
                image: .symbol("calendar"),
                sections: [
                    .init(
                        items: calendars.isEmpty
                            ? [.label("No calendars")]
                            : calendars.map { entity in
                                .label(entity.friendlyName, subtitle: entity.state)
                            })
                ])
        case .entities:
            let included = commandPreference("included-entities").split(separator: ",").map {
                $0.trimmingCharacters(in: .whitespaces)
            }.filter { !$0.isEmpty }
            let excluded = Set(
                commandPreference("excluded-entities").split(separator: ",").map {
                    $0.trimmingCharacters(in: .whitespaces)
                })
            let selected = entities.filter { included.contains($0.entityID) && !excluded.contains($0.entityID) }
            let on = selected.filter(\.isOn).count
            return .init(
                title: "\(on)", image: .symbol("house"),
                sections: [
                    .init(
                        items: selected.isEmpty
                            ? [.label("Set Included Entities in the command preferences")]
                            : selected.map { entity in
                                .action(
                                    id: "svc:\(entity.primaryService?.domain ?? "homeassistant"):\(entity.primaryService?.service ?? "toggle"):\(entity.entityID)",
                                    title: entity.friendlyName, subtitle: entity.stateText,
                                    isChecked: entity.isOn)
                            })
                ])
        case .singleEntity:
            let id = commandPreference("entity").trimmingCharacters(in: .whitespaces)
            guard let entity = entities.first(where: { $0.entityID == id }) else {
                return .init(
                    title: "?", image: .symbol("questionmark"),
                    tooltip: "Set the entity ID in the command preferences",
                    sections: [.init(items: [.label(id.isEmpty ? "No entity configured" : id)])])
            }
            return .init(
                title: entity.stateText, image: .symbol(entity.isOn ? "circle.fill" : "circle"),
                tooltip: "\(entity.friendlyName): \(entity.stateText)",
                sections: [
                    .init(items: [
                        .label(entity.friendlyName, subtitle: entity.stateText),
                        .action(
                            id: "svc:\(entity.primaryService?.domain ?? "homeassistant"):toggle:\(entity.entityID)",
                            title: "Toggle", isChecked: entity.isOn),
                        .action(
                            id: "svc:\(entity.powerDomain ?? "homeassistant"):turn_on:\(entity.entityID)",
                            title: "Turn On"),
                        .action(
                            id: "svc:\(entity.powerDomain ?? "homeassistant"):turn_off:\(entity.entityID)",
                            title: "Turn Off"),
                    ])
                ])
        }
    }
}
