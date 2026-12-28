import Foundation

/// Any JSON value, so attributes of any shape decode and print.
enum JSONValue: Codable, Sendable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    var stringValue: String? {
        switch self {
        case .string(let value): value
        case .number(let value):
            value == value.rounded() ? String(Int(value)) : String(value)
        case .bool(let value): value ? "true" : "false"
        case .null: ""
        case .array, .object: display
        }
    }

    var display: String {
        switch self {
        case .string(let value): value
        case .number(let value):
            value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
        case .bool(let value): value ? "Yes" : "No"
        case .null: "—"
        case .array(let values): values.map(\.display).joined(separator: ", ")
        case .object(let values):
            values.keys.sorted().map { "\($0): \(values[$0]?.display ?? "")" }.joined(separator: ", ")
        }
    }
}

struct HAEntity: Codable, Sendable, Equatable, Identifiable {
    let entityID: String
    let state: String
    let attributes: [String: JSONValue]
    let lastChanged: String?

    enum CodingKeys: String, CodingKey {
        case entityID = "entity_id"
        case state, attributes
        case lastChanged = "last_changed"
    }

    var id: String { entityID }
    var domain: String {
        String(entityID.prefix { $0 != "." })
    }
    var objectID: String {
        entityID.split(separator: ".", maxSplits: 1).dropFirst().first.map(String.init) ?? entityID
    }
    var friendlyName: String {
        attributes["friendly_name"]?.stringValue ?? entityID
    }
    var isOn: Bool {
        state == "on" || state == "open" || state == "home"
    }
    var deviceClass: String? {
        attributes["device_class"]?.stringValue
    }
    /// Light groups and old-style groups list their members in `entity_id`.
    var groupMembers: [String] {
        if case .array(let members)? = attributes["entity_id"] { return members.compactMap(\.stringValue) }
        return []
    }
    var isGroup: Bool {
        !groupMembers.isEmpty || attributes["icon"] == .string("mdi:lightbulb-group")
    }
    var unit: String {
        attributes["unit_of_measurement"]?.stringValue ?? ""
    }

    /// The value shown beside the name: units when numeric, otherwise the state.
    var stateText: String {
        let unit = unit
        return unit.isEmpty ? state : "\(state) \(unit)"
    }

    var isHidden: Bool { attributes["hidden"]?.stringValue == "true" }
}

extension HAEntity {
    /// Whether the entity has `turn_on`/`turn_off` in its own domain, as the Raycast extension shows them.
    var supportsPowerToggle: Bool {
        powerDomain != nil
    }

    /// Raycast calls the entity's own domain service (`light.toggle`, `switch.toggle`, …), never
    /// `homeassistant.toggle`: that one expands group entities into their members, so toggling a
    /// room group switched every light in it.
    var powerDomain: String? {
        switch domain {
        case "light", "switch", "fan", "input_boolean", "automation", "humidifier", "siren": domain
        default: nil
        }
    }

    var primaryService: (domain: String, service: String)? {
        if let powerDomain { return (powerDomain, "toggle") }
        switch domain {
        case "cover": return (domain, "toggle")
        case "script": return ("script", "turn_on")
        case "scene": return ("scene", "turn_on")
        case "button", "input_button": return (domain, "press")
        case "media_player": return ("media_player", "media_play_pause")
        case "lock": return ("lock", isOn ? "unlock" : "lock")
        case "vacuum": return ("vacuum", isOn ? "stop" : "start")
        case "climate": return ("climate", "turn_on")
        default: return nil
        }
    }
}
