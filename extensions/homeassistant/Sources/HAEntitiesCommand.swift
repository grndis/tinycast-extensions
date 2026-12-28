import AppKit
import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host
import Foundation

struct HAScreen: Sendable {
    enum Filter: Sendable {
        case all
        case domain(String)
        case domains(Set<String>)
        case deviceClass(domain: String, deviceClass: String)
        case custom
    }

    enum Flavor: Sendable {
        case standard
        case settings
        case custom
        case widget
        case attributes
        case climate
    }

    let filter: Filter
    let flavor: Flavor
    let title: String

    static func forCommand(_ name: String) -> HAScreen? {
        switch name {
        case "index": return .init(filter: .all, flavor: .standard, title: "All Entities")
        case "entity-settings": return .init(filter: .all, flavor: .settings, title: "Entity Settings")
        case "customentities": return .init(filter: .custom, flavor: .custom, title: "Custom Entities")
        case "covers": return .init(filter: .domain("cover"), flavor: .standard, title: "Covers")
        case "fans": return .init(filter: .domain("fan"), flavor: .standard, title: "Fans")
        case "lights": return .init(filter: .domain("light"), flavor: .standard, title: "Lights")
        case "persons": return .init(filter: .domain("person"), flavor: .standard, title: "Persons")
        case "sensors": return .init(filter: .domain("sensor"), flavor: .standard, title: "Sensors")
        case "binarysensors": return .init(filter: .domain("binary_sensor"), flavor: .standard, title: "Binary Sensors")
        case "mediaplayers": return .init(filter: .domain("media_player"), flavor: .standard, title: "Media Players")
        case "automations": return .init(filter: .domain("automation"), flavor: .standard, title: "Automations")
        case "climate": return .init(filter: .domain("climate"), flavor: .standard, title: "Climate")
        case "attributes": return .init(filter: .all, flavor: .attributes, title: "All Entities with Attributes")
        case "batteries": return .init(filter: .deviceClass(domain: "sensor", deviceClass: "battery"), flavor: .standard, title: "Batteries")
        case "motions": return .init(filter: .deviceClass(domain: "binary_sensor", deviceClass: "motion"), flavor: .standard, title: "Motions")
        case "vacuums": return .init(filter: .domain("vacuum"), flavor: .standard, title: "Vacuum Cleaners")
        case "cameras": return .init(filter: .domain("camera"), flavor: .standard, title: "Cameras")
        case "scripts": return .init(filter: .domain("script"), flavor: .standard, title: "Scripts")
        case "buttons": return .init(filter: .domain("button"), flavor: .standard, title: "Buttons")
        case "scenes": return .init(filter: .domain("scene"), flavor: .standard, title: "Scenes")
        case "switches": return .init(filter: .domain("switch"), flavor: .standard, title: "Switches")
        case "helpers": return .init(filter: .domains(["input_boolean", "input_number", "input_select", "input_text", "input_datetime", "input_button"]), flavor: .standard, title: "Helpers")
        case "updates": return .init(filter: .domain("update"), flavor: .standard, title: "Updates")
        case "doors": return .init(filter: .deviceClass(domain: "binary_sensor", deviceClass: "door"), flavor: .standard, title: "Doors")
        case "weather": return .init(filter: .domain("weather"), flavor: .standard, title: "Weather")
        case "windows": return .init(filter: .deviceClass(domain: "binary_sensor", deviceClass: "window"), flavor: .standard, title: "Windows")
        case "zones": return .init(filter: .domain("zone"), flavor: .standard, title: "Zones")
        case "calendar": return .init(filter: .domain("calendar"), flavor: .standard, title: "Calendars")
        case "widget-entities": return .init(filter: .all, flavor: .widget, title: "Choose Widget Entities")
        case "climate-control": return .init(filter: .domain("climate"), flavor: .climate, title: "Control Climate Device")
        default: return nil
        }
    }

    static let commandNames: Set<String> = [
        "index", "entity-settings", "customentities", "covers", "fans", "lights", "persons", "sensors",
        "binarysensors", "mediaplayers", "automations", "climate", "attributes", "batteries", "motions",
        "vacuums", "cameras", "scripts", "buttons", "scenes", "switches", "helpers", "updates", "doors",
        "weather", "windows", "zones", "calendar", "widget-entities", "climate-control",
    ]
}

extension HAEntity {
    func matches(_ filter: HAScreen.Filter) -> Bool {
        switch filter {
        case .all: true
        case .domain(let domain): self.domain == domain
        case .domains(let domains): domains.contains(domain)
        case .deviceClass(let domain, let deviceClass):
            self.domain == domain && self.deviceClass == deviceClass
        case .custom: false
        }
    }
}

actor HAEntitiesCommand: Command {
    private let start: ExtensionWire.Start
    private let screen: HAScreen
    private let client: HomeAssistantClient?
    private var entities: [HAEntity] = []
    private var store: HAStore
    private var loadError: String?
    private var isLoading = false

    init(start: ExtensionWire.Start, screen: HAScreen) {
        self.start = start
        self.screen = screen
        client = HAConfig(start: start).map(HomeAssistantClient.init(config:))
        store = HAStoreFile.load(start.dataFolder)
    }

    // MARK: Rendering

    func show(on host: Host) async {
        guard let client else {
            return host.render(missingConfiguration())
        }
        if let route = host.screen {
            await showRoute(route, on: host)
            return
        }
        isLoading = true
        host.render(list())
        do {
            entities = try await client.states()
            store = HAStoreFile.load(start.dataFolder)
            loadError = nil
        } catch {
            loadError = explain(error)
        }
        isLoading = false
        host.render(list())
    }

    private func showRoute(_ route: String, on host: Host) async {
        let parts = route.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return host.render(list()) }
        let id = parts[1]
        switch parts[0] {
        case "attributes":
            guard let entity = entities.first(where: { $0.entityID == id }) else {
                return host.render(.failure("That entity is gone", Problem("Refresh the list and try again."), retry: "reload"))
            }
            host.render(detail(for: entity))
        case "rename":
            let current = entities.first(where: { $0.entityID == id }).map(store.displayName) ?? id
            host.render(
                .form(
                    .init(
                        fields: [
                            .init(
                                id: "name", title: "Display Name",
                                kind: .text(value: current, placeholder: "Name shown in lists"))
                        ],
                        actions: [
                            .init(
                                id: "rename:\(id)", title: "Save",
                                shortcut: .init(key: "return", modifiers: [.command]))
                        ],
                        focus: .init(fieldID: "name"))))
        case "add-custom":
            host.render(
                .form(
                    .init(
                        fields: [
                            .init(
                                id: "entity", title: "Entity ID",
                                kind: .text(value: "", placeholder: "light.kitchen"))
                        ],
                        actions: [
                            .init(
                                id: "add-custom", title: "Add",
                                shortcut: .init(key: "return", modifiers: [.command]))
                        ],
                        focus: .init(fieldID: "entity"))))
        default:
            host.render(list())
        }
    }

    private func missingConfiguration() -> ExtensionUI {
        .list(
            .init(
                sections: [],
                emptyState: .init(
                    kind: .failure, title: "Home Assistant isn't configured",
                    message: HAError.notConfigured.localizedDescription)))
    }

    private var visibleEntities: [HAEntity] {
        entities
            .filter { entity in
                switch screen.filter {
                case .custom: store.customEntities.contains(entity.entityID)
                default: entity.matches(screen.filter)
                }
            }
            .filter { entity in
                screen.flavor == .settings || !store.hidden.contains(entity.entityID)
            }
            .sorted { store.displayName($0).localizedCaseInsensitiveCompare(store.displayName($1)) == .orderedAscending }
    }

    private func list() -> ExtensionUI {
        let visible = visibleEntities
        let items = visible.map(item(for:))
        let empty: ExtensionUI.EmptyState? =
            if isLoading {
                .init(kind: .noData, title: "Loading \(screen.title)…")
            } else if let loadError {
                .init(
                    kind: .failure, title: "Home Assistant didn't answer", message: loadError,
                    action: .init(id: "reload", title: "Try Again", image: .symbol("arrow.clockwise")))
            } else if visible.isEmpty {
                switch screen.flavor {
                case .custom:
                    .init(
                        kind: .noData, title: "No custom entities",
                        message: "Add an entity ID to keep it here.",
                        action: .init(id: "add-custom", title: "Add Entity", image: .symbol("plus")))
                case .standard, .settings, .widget, .attributes, .climate:
                    .init(kind: .noMatches, title: "Nothing to show here")
                }
            } else {
                .init(kind: .noMatches, title: "No matching entities")
            }
        return ExtensionUI.list(
            .init(
                sections: items.isEmpty ? [] : [.init(title: screen.title, subtitle: "\(items.count)", items: items)],
                isLoading: isLoading, searchPlaceholder: "Filter \(screen.title.lowercased())",
                emptyState: empty))
    }

    private func image(for entity: HAEntity) -> ExtensionUI.Image {
        let symbol: String
        switch entity.domain {
        case "light": symbol = entity.isOn ? "lightbulb.fill" : "lightbulb"
        case "switch", "input_boolean": symbol = entity.isOn ? "togglepower" : "switch"
        case "fan": symbol = "fanblades"
        case "cover": symbol = entity.state == "open" ? "blinds.horizontal.open" : "blinds.horizontal.closed"
        case "camera": symbol = "camera"
        case "climate": symbol = "thermometer.medium"
        case "media_player": symbol = "play.tv"
        case "scene": symbol = "sparkles"
        case "script": symbol = "scroll"
        case "automation": symbol = "gearshape.2"
        case "sensor": symbol = entity.deviceClass == "battery" ? "battery.75" : "sensor"
        case "binary_sensor": symbol = "dot.radiowaves.left.and.right"
        case "person": symbol = "person"
        case "vacuum": symbol = "vacuum"
        case "weather": symbol = "cloud.sun"
        case "calendar": symbol = "calendar"
        case "zone": symbol = "mappin.and.ellipse"
        case "update": symbol = "arrow.triangle.2.circlepath"
        case "button": symbol = "button.programmable"
        case "lock": symbol = entity.state == "locked" ? "lock.fill" : "lock.open"
        default: symbol = "house"
        }
        return .symbol(symbol, tint: entity.isOn ? .orange : .secondary)
    }

    private func item(for entity: HAEntity) -> ExtensionUI.List.Item {
        let name = store.displayName(entity)
        let subtitle: String
        if showsEntityID || screen.flavor == .settings || screen.flavor == .attributes {
            subtitle = "\(entity.entityID) · \(entity.stateText)"
        } else {
            subtitle = entity.stateText
        }
        var accessories: [ExtensionUI.List.Accessory] = [
            .tag(entity.stateText, color: entity.isOn ? .green : .secondary)
        ]
        if screen.flavor == .settings, store.hidden.contains(entity.entityID) {
            accessories.append(.tag("Hidden", color: .orange))
        }
        if screen.flavor == .widget, store.widgetEntities.contains(entity.entityID) {
            accessories.append(.tag("Widget", color: .blue))
        }
        return ExtensionUI.List.Item(
            id: entity.entityID, title: name, subtitle: subtitle, image: image(for: entity),
            accessories: accessories, keywords: [entity.entityID],
            actions: actions(for: entity))
    }

    private var showsEntityID: Bool {
        start.preferences["show-entity-id"] == .bool(true)
    }

    private func actions(for entity: HAEntity) -> [ExtensionUI.Action] {
        let id = entity.entityID
        var actions: [ExtensionUI.Action] = []
        switch screen.flavor {
        case .settings:
            actions.append(
                .init(
                    id: store.hidden.contains(id) ? "unhide:\(id)" : "hide:\(id)",
                    title: store.hidden.contains(id) ? "Unhide" : "Hide", image: .symbol("eye.slash")))
            actions.append(
                .init(id: "rename:\(id)", title: "Rename", image: .symbol("pencil")))
        case .widget:
            let inWidget = store.widgetEntities.contains(id)
            actions.append(
                .init(
                    id: inWidget ? "widget-remove:\(id)" : "widget-add:\(id)",
                    title: inWidget ? "Remove from Widget" : "Add to Widget",
                    image: .symbol(inWidget ? "minus.circle" : "plus.circle")))
        case .custom:
            actions.append(
                .init(
                    id: "remove-custom:\(id)", title: "Remove from Custom Entities",
                    image: .symbol("minus.circle")))
        default:
            break
        }
        if screen.flavor == .attributes {
            actions.append(
                .init(
                    id: "attrs:\(id)", title: "Show Attributes", image: .symbol("list.bullet"),
                    shortcut: .init(key: "return", modifiers: [])))
        }
        if screen.flavor == .climate {
            actions.append(
                .init(id: "svc:climate:turn_on:\(id)", title: "Turn On", image: .symbol("power")))
            actions.append(
                .init(id: "svc:climate:turn_off:\(id)", title: "Turn Off", image: .symbol("poweroff")))
            for mode in ["heat", "cool", "auto", "off"] {
                actions.append(
                    .init(
                        id: "hvac:\(mode):\(id)", title: "Mode: \(mode.capitalized)",
                        image: .symbol("thermometer.medium")))
            }
        }
        if screen.flavor == .standard || screen.flavor == .custom || screen.flavor == .widget {
            if let primary = entity.primaryService {
                actions.insert(
                    .init(
                        id: "svc:\(primary.domain):\(primary.service):\(id)",
                        title: title(for: primary.service), image: .symbol("power"),
                        shortcut: .init(key: "return", modifiers: [])),
                    at: 0)
            }
            if entity.supportsPowerToggle {
                actions.append(
                    .init(id: "svc:homeassistant:turn_on:\(id)", title: "Turn On", image: .symbol("sun.max")))
                actions.append(
                    .init(id: "svc:homeassistant:turn_off:\(id)", title: "Turn Off", image: .symbol("moon")))
            }
            switch entity.domain {
            case "cover":
                actions.append(.init(id: "svc:cover:open_cover:\(id)", title: "Open Cover", image: .symbol("arrow.up")))
                actions.append(.init(id: "svc:cover:close_cover:\(id)", title: "Close Cover", image: .symbol("arrow.down")))
                actions.append(.init(id: "svc:cover:stop_cover:\(id)", title: "Stop Cover", image: .symbol("stop")))
            case "media_player":
                actions.append(.init(id: "svc:media_player:media_next_track:\(id)", title: "Next Track", image: .symbol("forward")))
                actions.append(.init(id: "svc:media_player:media_previous_track:\(id)", title: "Previous Track", image: .symbol("backward")))
                actions.append(.init(id: "svc:media_player:turn_off:\(id)", title: "Turn Off", image: .symbol("poweroff")))
            case "vacuum":
                actions.append(.init(id: "svc:vacuum:return_to_base:\(id)", title: "Return to Dock", image: .symbol("house")))
                actions.append(.init(id: "svc:vacuum:stop:\(id)", title: "Stop Vacuum", image: .symbol("stop")))
            default:
                break
            }
        }
        if screen.flavor != .attributes {
            actions.append(
                .init(id: "attrs:\(id)", title: "Show Attributes", image: .symbol("list.bullet")))
        }
        actions.append(.init(id: "open:\(id)", title: "Open in Home Assistant", image: .symbol("safari")))
        actions.append(.init(id: "copy:\(id)", title: "Copy Entity ID", image: .symbol("doc.on.doc")))
        return actions
    }

    private func title(for service: String) -> String {
        switch service {
        case "toggle": "Toggle"
        case "turn_on": "Turn On"
        case "turn_off": "Turn Off"
        case "open_cover": "Open Cover"
        case "close_cover": "Close Cover"
        case "press": "Press"
        case "media_play_pause": "Play / Pause"
        case "lock", "unlock": "Lock"
        case "start": "Start"
        case "stop": "Stop"
        default: service.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private func detail(for entity: HAEntity) -> ExtensionUI {
        var metadata: [ExtensionUI.Detail.Metadata] = [
            .text(label: "State", value: entity.stateText),
            .text(label: "Entity ID", value: entity.entityID),
            .separator,
        ]
        for key in entity.attributes.keys.sorted() where key != "friendly_name" {
            metadata.append(.text(label: key, value: entity.attributes[key]?.display ?? "—"))
        }
        return ExtensionUI.detail(
            .init(
                markdown: "# \(store.displayName(entity))\n\n`\(entity.entityID)`\n\n**State:** \(entity.stateText)",
                actions: [
                    .init(id: "copy:\(entity.entityID)", title: "Copy Entity ID", image: .symbol("doc.on.doc")),
                    .init(id: "open:\(entity.entityID)", title: "Open in Home Assistant", image: .symbol("safari")),
                ],
                metadata: metadata))
    }

    // MARK: Input

    func handle(_ input: ExtensionWire.Input, on host: Host) async {
        guard case .action(let action) = input else { return }
        HAProbe.log("list handle action=\(action) flavor=\(screen.flavor)")
        if action == "reload" {
            return await show(on: host)
        }
        if action == "add-custom" {
            _ = try? await host.push("add-custom")
            return
        }
        let parts = action.split(separator: ":", maxSplits: 3).map(String.init)
        guard parts.count >= 2 else { return }
        do {
            switch parts[0] {
            case "hide":
                if !store.hidden.contains(parts[1]) { store.hidden.append(parts[1]) }
                HAStoreFile.save(store, in: start.dataFolder)
                host.render(list())
            case "unhide":
                store.hidden.removeAll { $0 == parts[1] }
                HAStoreFile.save(store, in: start.dataFolder)
                host.render(list())
            case "rename":
                _ = try? await host.push("rename:\(parts[1])")
            case "remove-custom":
                store.customEntities.removeAll { $0 == parts[1] }
                HAStoreFile.save(store, in: start.dataFolder)
                host.render(list())
            case "widget-add":
                if !store.widgetEntities.contains(parts[1]) { store.widgetEntities.append(parts[1]) }
                HAStoreFile.save(store, in: start.dataFolder)
                host.render(list())
            case "widget-remove":
                store.widgetEntities.removeAll { $0 == parts[1] }
                HAStoreFile.save(store, in: start.dataFolder)
                host.render(list())
            case "attrs":
                _ = try? await host.push("attributes:\(parts[1])")
            case "copy":
                _ = try await host.request(.copy(text: parts[1]))
                await host.showHUD("Copied \(parts[1])")
            case "open":
                await openInHomeAssistant(parts[1])
            case "hvac":
                guard parts.count == 3, let client else { return }
                try await client.callService(
                    "climate.set_hvac_mode", entityID: parts[2], data: ["hvac_mode": parts[1]])
                _ = try? await host.request(.closePalette)
                await host.showHUD("Set mode to \(parts[1])")
            case "svc":
                guard parts.count == 4, let client else { return }
                let entityID = parts[3]
                if screen.flavor == .climate || entityID.isEmpty {
                    try await client.callService("\(parts[1]).\(parts[2])", entityID: entityID.isEmpty ? nil : entityID)
                    await host.showHUD("Called \(parts[1]).\(parts[2])")
                    return
                }
                try await client.callService("\(parts[1]).\(parts[2])", entityID: entityID)
                entities = try await client.states()
                host.render(list())
                await host.showHUD("Called \(parts[1]).\(parts[2])")
            default:
                break
            }
        } catch {
            await host.showHUD(explain(error))
        }
    }

    func submit(_ action: String, _ values: [String: ExtensionUI.Form.Value], on host: Host) async throws {
        let parts = action.split(separator: ":", maxSplits: 1).map(String.init)
        if parts[0] == "rename", parts.count == 2 {
            guard case .text(let name)? = values["name"] else { return }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let entityID = parts[1]
            if trimmed.isEmpty {
                store.names.removeValue(forKey: entityID)
            } else {
                store.names[entityID] = trimmed
            }
            HAStoreFile.save(store, in: start.dataFolder)
            try? await host.pop()
            return
        }
        if action == "add-custom" {
            guard case .text(let raw)? = values["entity"] else { return }
            let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty else {
                throw ExtensionUI.Form.Rejection(fieldErrors: ["entity": "Enter an entity ID."])
            }
            guard entities.contains(where: { $0.entityID == id }) else {
                throw ExtensionUI.Form.Rejection(fieldErrors: ["entity": "No such entity in Home Assistant."])
            }
            if !store.customEntities.contains(id) { store.customEntities.append(id) }
            HAStoreFile.save(store, in: start.dataFolder)
            try? await host.pop()
        }
    }

    private func openInHomeAssistant(_ entityID: String) async {
        let base = client?.primaryBaseURL ?? URL(string: "http://homeassistant.local:8123")!
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        components.path = "/history"
        components.queryItems = [URLQueryItem(name: "entity_id", value: entityID)]
        if let url = components.url {
            await MainActor.run { NSWorkspace.shared.open(url) }
        }
    }
}
