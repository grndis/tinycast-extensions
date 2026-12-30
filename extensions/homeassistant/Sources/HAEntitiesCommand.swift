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
    /// Home Assistant's view of the user's entities: hidden flags and area names; nil when unreachable.
    private var registry: HomeAssistantClient.Registry?
    private var store: HAStore
    private var loadError: String?
    private var isLoading = false
    /// Re-reads Home Assistant after an action until its state machine catches up.
    private var syncTask: Task<Void, Never>?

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
            let all = try await client.states()
            registry = await client.registry()
            entities = HomeAssistantClient.visible(all, registry: registry)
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

    /// Raycast shows favorites above the rest only in the plain entity lists.
    private var showsFavorites: Bool {
        screen.flavor == .standard || screen.flavor == .custom || screen.flavor == .widget
    }

    private func list() -> ExtensionUI {
        let visible = visibleEntities
        var sections: [ExtensionUI.List.Section] = []
        if showsFavorites {
            let favorites = visible.filter { store.favorites.contains($0.entityID) }
            if !favorites.isEmpty {
                sections.append(
                    .init(title: "Favorites", subtitle: "\(favorites.count)", items: favorites.map(item(for:))))
            }
            let others = visible.filter { !store.favorites.contains($0.entityID) }
            if !others.isEmpty {
                sections.append(.init(title: screen.title, subtitle: "\(others.count)", items: others.map(item(for:))))
            }
        } else if !visible.isEmpty {
            sections.append(.init(title: screen.title, subtitle: "\(visible.count)", items: visible.map(item(for:))))
        }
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
                sections: sections, isLoading: isLoading,
                searchPlaceholder: "Filter \(screen.title.lowercased())", emptyState: empty))
    }

    /// SF Symbols standing in for the Raycast extension's icon set; on-state is yellow, off blue or plain.
    private func image(for entity: HAEntity) -> ExtensionUI.Image {
        let unavailable = entity.state == "unavailable" || entity.state == "unknown"
        let symbol: String
        let tint: ExtensionUI.Color?
        switch entity.domain {
        case "light":
            symbol = entity.isGroup ? "lightbulb.2.fill" : "lightbulb.fill"
            tint = unavailable ? .secondary : (entity.isOn ? .yellow : .blue)
        case "switch", "input_boolean":
            symbol = "switch.2"
            tint = unavailable ? .secondary : (entity.isOn ? .yellow : nil)
        case "fan":
            symbol = "fanblades"
            tint = unavailable ? .secondary : (entity.isOn ? .yellow : nil)
        case "cover":
            symbol = entity.state == "open" || entity.state == "opening"
                ? "blinds.horizontal.open" : "blinds.horizontal.closed"
            tint = unavailable ? .secondary : .blue
        case "camera":
            symbol = "camera"
            tint = nil
        case "climate", "water_heater":
            symbol = "thermometer.medium"
            tint = .blue
        case "media_player":
            symbol = "play.tv"
            tint = nil
        case "scene":
            symbol = "paintpalette"
            tint = nil
        case "script":
            symbol = "play"
            tint = entity.isOn ? .yellow : nil
        case "automation":
            symbol = "gearshape.2"
            tint = nil
        case "sensor":
            switch entity.deviceClass {
            case "battery": symbol = "battery.75"
            case "temperature": symbol = "thermometer"
            case "humidity": symbol = "humidity.fill"
            case "power", "energy": symbol = "bolt"
            default: symbol = "sensor"
            }
            tint = nil
        case "binary_sensor":
            switch entity.deviceClass {
            case "motion": symbol = entity.isOn ? "figure.walk" : "figure.stand"
            case "plug": symbol = "bolt"
            default: symbol = "dot.radiowaves.left.and.right"
            }
            tint = unavailable ? .secondary : (entity.isOn ? .yellow : nil)
        case "person":
            symbol = "person.crop.circle"
            tint = nil
        case "vacuum":
            symbol = "wind"
            tint = entity.state == "cleaning" ? .yellow : nil
        case "weather":
            symbol = "cloud.sun"
            tint = nil
        case "calendar":
            symbol = "calendar"
            tint = nil
        case "zone":
            symbol = "mappin.and.ellipse"
            tint = nil
        case "update":
            symbol = "shippingbox"
            tint = entity.isOn ? .yellow : nil
        case "button", "input_button":
            symbol = "button.programmable"
            tint = nil
        case "lock":
            symbol = entity.state == "locked" ? "lock.fill" : "lock.open"
            tint = nil
        case "timer":
            symbol = "timer"
            tint = entity.isOn ? .yellow : nil
        default:
            symbol = "house"
            tint = nil
        }
        return .symbol(symbol, tint: tint)
    }

    private func item(for entity: HAEntity) -> ExtensionUI.List.Item {
        var accessories: [ExtensionUI.List.Accessory] = []
        if showsFavorites && store.favorites.contains(entity.entityID) {
            accessories.append(.icon(.symbol("star.fill", tint: .yellow), tooltip: "Favorite"))
        }
        if entity.domain == "cover", case .number(let position)? = entity.attributes["current_position"] {
            accessories.append(.text("\(Int(position))%"))
        } else if entity.domain == "climate",
            case .number(let temperature)? = entity.attributes["current_temperature"]
        {
            accessories.append(.text("\(Int(temperature))°"))
        }
        accessories.append(.text(Self.stateValue(entity)))
        if screen.flavor == .settings, store.hidden.contains(entity.entityID) {
            accessories.append(.tag("Hidden", color: .orange))
        }
        if screen.flavor == .widget, store.widgetEntities.contains(entity.entityID) {
            accessories.append(.tag("Widget", color: .blue))
        }
        return ExtensionUI.List.Item(
            id: entity.entityID, title: store.displayName(entity), subtitle: subtitle(for: entity),
            image: image(for: entity), accessories: accessories, keywords: [entity.entityID],
            actions: actions(for: entity))
    }

    /// Raycast: entity ID (when wanted), area, and for groups their size; the state lives in the accessory.
    private func subtitle(for entity: HAEntity) -> String? {
        var parts: [String] = []
        if showsEntityID || screen.flavor == .settings || screen.flavor == .attributes {
            parts.append(entity.entityID)
        }
        if let area = registry?.areaName(entity.entityID) { parts.append(area) }
        if entity.isGroup { parts.append("Group of \(entity.groupMembers.count)") }
        if entity.domain == "media_player" {
            let media = ["media_title", "media_artist"]
                .compactMap { entity.attributes[$0]?.stringValue }
                .filter { !$0.isEmpty }
            if !media.isEmpty { parts.append(media.joined(separator: " — ")) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " | ")
    }

    /// Raycast's trailing accessory: the value that matters for the domain, else the raw state.
    static func stateValue(_ entity: HAEntity) -> String {
        if entity.domain == "light", entity.isOn,
            case .number(let brightness)? = entity.attributes["brightness"], brightness > 0
        {
            return "\(Int((brightness / 255 * 100).rounded()))%"
        }
        if entity.domain == "fan", case .number(let percentage)? = entity.attributes["percentage"] {
            return "\(Int(percentage))%"
        }
        if entity.domain == "sensor" { return entity.stateText }
        if entity.domain == "media_player", case .number(let volume)? = entity.attributes["volume_level"] {
            return "\(Int((volume * 100).rounded()))% · \(entity.state)"
        }
        if entity.domain == "binary_sensor" {
            switch entity.deviceClass {
            case "problem": return entity.isOn ? "Detected" : "OK"
            case "motion": return entity.isOn ? "Detected" : "Normal"
            case "plug": return entity.isOn ? "Plugged" : "Unplugged"
            case "update": return entity.isOn ? "Update Available" : "Up To Date"
            case "door", "window", "opening": return entity.isOn ? "Open" : "Closed"
            default: break
            }
        }
        if entity.domain == "update", entity.isOn,
            let latest = entity.attributes["latest_version"]?.stringValue
        {
            return entity.attributes["installed_version"]?.stringValue.map { "\($0) → \(latest)" } ?? latest
        }
        return entity.stateText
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
            actions.append(.init(id: "svc:climate:turn_on:\(id)", title: "Turn On", image: .symbol("power")))
            actions.append(
                .init(id: "svc:climate:turn_off:\(id)", title: "Turn Off", image: .symbol("poweroff")))
            for mode in ["heat", "cool", "auto", "off"] {
                actions.append(
                    .init(
                        id: "hvac:\(mode):\(id)", title: "Mode: \(mode.capitalized)",
                        image: .symbol("thermometer.medium")))
            }
        }
        switch screen.flavor {
        case .standard, .custom, .widget:
            actions += controls(for: entity)
            actions.append(
                .section(
                    "Customization", actions: [
                        .init(
                            id: "favorite:\(id)",
                            title: store.favorites.contains(id) ? "Remove from Favorites" : "Add to Favorites",
                            image: .symbol("star")),
                        .init(id: "rename:\(id)", title: "Rename Entity", image: .symbol("pencil")),
                        .init(id: "hide:\(id)", title: "Hide Entity", image: .symbol("eye.slash")),
                    ]))
            actions.append(
                .section(
                    "Attributes", actions: [
                        .init(
                            id: "attrs:\(id)", title: "Show Attributes", image: .symbol("list.bullet"),
                            shortcut: .init(key: "a", modifiers: [.command, .shift]))
                    ]))
            actions.append(
                .section(
                    "Values", actions: [
                        .init(
                            id: "copy:\(id)", title: "Copy Entity ID", image: .symbol("doc.on.doc"),
                            shortcut: .init(key: "e", modifiers: [.command, .shift])),
                        .init(
                            id: "copy-state:\(id)", title: "Copy State Value", image: .symbol("doc.on.doc"),
                            shortcut: .init(key: "v", modifiers: [.command, .shift])),
                    ]))
            actions.append(.init(id: "open:\(id)", title: "Open in Home Assistant", image: .symbol("safari")))
        case .settings, .attributes, .climate:
            if screen.flavor == .settings {
                actions.append(
                    .init(id: "attrs:\(id)", title: "Show Attributes", image: .symbol("list.bullet")))
            }
            actions.append(
                .init(id: "copy-state:\(id)", title: "Copy State Value", image: .symbol("doc.on.doc")))
            actions.append(.init(id: "open:\(id)", title: "Open in Home Assistant", image: .symbol("safari")))
            actions.append(.init(id: "copy:\(id)", title: "Copy Entity ID", image: .symbol("doc.on.doc")))
        }
        return actions
    }

    /// The domain's own services, as the Raycast "Controls" section: Toggle ↵, Turn On ⌘O, Turn Off ⌘F.
    private func controls(for entity: HAEntity) -> [ExtensionUI.Action] {
        let id = entity.entityID
        var actions: [ExtensionUI.Action] = []
        if let primary = entity.primaryService {
            actions.append(
                .init(
                    id: "svc:\(primary.domain):\(primary.service):\(id)", title: title(for: primary.service),
                    image: .symbol(primary.service == "toggle" ? "arrow.triangle.2.circlepath" : "power"),
                    shortcut: .init(key: "return", modifiers: [])))
        }
        if let powerDomain = entity.powerDomain {
            actions.append(
                .init(
                    id: "svc:\(powerDomain):turn_on:\(id)", title: "Turn On", image: .symbol("power"),
                    shortcut: .init(key: "o", modifiers: [.command])))
            actions.append(
                .init(
                    id: "svc:\(powerDomain):turn_off:\(id)", title: "Turn Off", image: .symbol("poweroff"),
                    shortcut: .init(key: "f", modifiers: [.command])))
        }
        switch entity.domain {
        case "cover":
            actions.append(
                .init(
                    id: "svc:cover:open_cover:\(id)", title: "Open Cover", image: .symbol("arrow.up"),
                    shortcut: .init(key: "o", modifiers: [.command])))
            actions.append(
                .init(
                    id: "svc:cover:close_cover:\(id)", title: "Close Cover", image: .symbol("arrow.down"),
                    shortcut: .init(key: "f", modifiers: [.command])))
            actions.append(
                .init(
                    id: "svc:cover:stop_cover:\(id)", title: "Stop Cover", image: .symbol("stop"),
                    shortcut: .init(key: "s", modifiers: [.command])))
        case "media_player":
            actions.append(
                .init(
                    id: "svc:media_player:media_next_track:\(id)", title: "Next Track",
                    image: .symbol("forward"), shortcut: .init(key: "n", modifiers: [.command])))
            actions.append(
                .init(
                    id: "svc:media_player:media_previous_track:\(id)", title: "Previous Track",
                    image: .symbol("backward"), shortcut: .init(key: "p", modifiers: [.command])))
            actions.append(
                .init(
                    id: "svc:media_player:turn_off:\(id)", title: "Turn Off", image: .symbol("poweroff"),
                    shortcut: .init(key: "f", modifiers: [.command])))
        case "vacuum":
            actions.append(
                .init(id: "svc:vacuum:return_to_base:\(id)", title: "Return to Dock", image: .symbol("house")))
            actions.append(.init(id: "svc:vacuum:stop:\(id)", title: "Stop Vacuum", image: .symbol("stop")))
        default:
            break
        }
        return actions
    }

    private func title(for service: String) -> String {
        switch service {
        case "toggle": "Toggle"
        case "turn_on": "Turn On"
        case "turn_off": "Turn Off"
        case "open_cover": "Open"
        case "close_cover": "Close"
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
            case "favorite":
                if store.favorites.contains(parts[1]) {
                    store.favorites.removeAll { $0 == parts[1] }
                } else {
                    store.favorites.append(parts[1])
                }
                HAStoreFile.save(store, in: start.dataFolder)
                host.render(list())
            case "copy-state":
                guard let entity = entities.first(where: { $0.entityID == parts[1] }) else { return }
                let value = Self.stateValue(entity)
                _ = try await host.request(.copy(text: value))
                await host.showHUD("Copied \(value)")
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
                    return
                }
                try await client.callService("\(parts[1]).\(parts[2])", entityID: entityID)
                // HA answers the call before its state machine has the new state, so show it at once and
                // re-read until the real one agrees.
                applyOptimistic(service: parts[2], to: entityID)
                host.render(list())
                scheduleSync(on: host)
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

    // MARK: State sync

    /// Flips the row's state the way the service will, so the accessory never lags behind the lamp.
    private func applyOptimistic(service: String, to entityID: String) {
        guard let index = entities.firstIndex(where: { $0.entityID == entityID }),
            let state = Self.optimisticState(service, for: entities[index])
        else { return }
        let entity = entities[index]
        entities[index] = HAEntity(
            entityID: entity.entityID, state: state, attributes: entity.attributes,
            lastChanged: entity.lastChanged)
    }

    static func optimisticState(_ service: String, for entity: HAEntity) -> String? {
        switch service {
        case "toggle":
            if entity.domain == "cover" { return entity.state == "open" ? "closed" : "open" }
            return entity.state == "on" ? "off" : "on"
        case "turn_on": return "on"
        case "turn_off": return "off"
        case "open_cover", "open": return "open"
        case "close_cover": return "closed"
        case "set_cover_position": return "open"
        case "lock": return "locked"
        case "unlock": return "unlocked"
        case "media_play": return "playing"
        case "media_pause": return "paused"
        case "media_play_pause": return entity.state == "playing" ? "paused" : "playing"
        case "start": return entity.domain == "vacuum" ? "cleaning" : "on"
        case "return_to_base": return "returning"
        default: return nil
        }
    }

    /// Home Assistant's REST answer can arrive before the entity's state changed (group members, Zigbee
    /// devices), so re-read a few times and repaint when something differs — the same revalidate Raycast
    /// does after a call, stretched over the delay HA often needs.
    private func scheduleSync(on host: Host) {
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            for delay in [600, 1200, 2500, 5000] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, let self else { return }
                await self.syncOnce(on: host)
            }
        }
    }

    private func syncOnce(on host: Host) async {
        guard let client, let fresh = try? await client.visibleStates(), fresh != entities else { return }
        entities = fresh
        host.render(list())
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
