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
    /// Whether the entity supports `turn_on`/`turn_off`/`toggle`-style services.
    var supportsPowerToggle: Bool {
        switch domain {
        case "light", "switch", "fan", "input_boolean", "automation", "humidifier", "siren",
            "input_button":
            true
        default:
            false
        }
    }

    var primaryService: (domain: String, service: String)? {
        switch domain {
        case "light", "switch", "fan", "input_boolean", "humidifier", "siren": ("homeassistant", "toggle")
        case "automation": (domain, "toggle")
        case "cover": (domain, isOn ? "close_cover" : "open_cover")
        case "script": ("script", "turn_on")
        case "scene": ("scene", "turn_on")
        case "button", "input_button": (domain, "press")
        case "media_player": ("media_player", "media_play_pause")
        case "lock": ("lock", isOn ? "unlock" : "lock")
        case "vacuum": ("vacuum", isOn ? "stop" : "start")
        case "climate": ("climate", "turn_on")
        default: nil
        }
    }
}
