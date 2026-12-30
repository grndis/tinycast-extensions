import Foundation
import Testing

@testable import homeassistant

struct HomeAssistantModelTests {
    private static let stateJSON = """
        [
          {"entity_id":"light.kitchen","state":"on","attributes":{"friendly_name":"Kitchen Light","brightness":200},"last_changed":"2026-12-28T01:00:00Z"},
          {"entity_id":"sensor.battery_door","state":"85","attributes":{"friendly_name":"Door Battery","device_class":"battery","unit_of_measurement":"%"},"last_changed":null},
          {"entity_id":"cover.garage","state":"open","attributes":{},"last_changed":null}
        ]
        """

    @Test func decodesEntitiesAndAttributes() throws {
        let entities = try JSONDecoder().decode([HAEntity].self, from: Data(Self.stateJSON.utf8))
        #expect(entities.count == 3)
        #expect(entities[0].friendlyName == "Kitchen Light")
        #expect(entities[0].domain == "light")
        #expect(entities[0].isOn)
        #expect(entities[0].attributes["brightness"]?.display == "200")
        #expect(entities[1].stateText == "85 %")
        #expect(entities[1].deviceClass == "battery")
        #expect(entities[2].primaryService?.domain == "cover")
        #expect(entities[2].primaryService?.service == "toggle")
        // Raycast parity: a light toggles through its own domain, never homeassistant.toggle.
        #expect(entities[0].primaryService?.domain == "light")
        #expect(entities[0].primaryService?.service == "toggle")
        #expect(entities[0].powerDomain == "light")
        #expect(entities[2].powerDomain == nil)
    }

    @Test func filtersByDomainAndDeviceClass() {
        let light = HAEntity(
            entityID: "light.a", state: "off", attributes: [:], lastChanged: nil)
        let battery = HAEntity(
            entityID: "sensor.b", state: "10",
            attributes: ["device_class": .string("battery")], lastChanged: nil)
        #expect(light.matches(.domain("light")))
        #expect(!light.matches(.domain("switch")))
        #expect(battery.matches(.deviceClass(domain: "sensor", deviceClass: "battery")))
        #expect(!light.matches(.deviceClass(domain: "sensor", deviceClass: "battery")))
        #expect(HAScreen.commandNames.count == 30)
        #expect(HAScreen.forCommand("lights")?.filter.filterDescription == "light")
    }

    @Test func parsesCustomHeaders() {
        let json = HAConfig.parseHeaders("{\"X-Token\":\"abc\",\"X-Number\": 3}")
        #expect(json == ["X-Token": "abc"])
        let lines = HAConfig.parseHeaders("X-One: 1\nX-Two: two")
        #expect(lines == ["X-One": "1", "X-Two": "two"])
        #expect(HAConfig.parseHeaders("  ").isEmpty)
    }

    @Test func jsonValueDisplaysNumbersAndBooleans() {
        #expect(JSONValue.number(12).display == "12")
        #expect(JSONValue.number(1.5).display == "1.5")
        #expect(JSONValue.bool(true).display == "Yes")
        #expect(JSONValue.null.display == "—")
        #expect(JSONValue.array([.string("a"), .number(2)]).display == "a, 2")
    }

    @Test func storeKeepsNamesAndMembership() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ha-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var store = HAStore()
        store.names["light.a"] = "Desk"
        store.hidden = ["sensor.secret"]
        store.customEntities = ["light.a"]
        store.widgetEntities = ["light.a"]
        HAStoreFile.save(store, in: folder)
        let loaded = HAStoreFile.load(folder)
        #expect(loaded == store)
        #expect(loaded.displayName(HAEntity(entityID: "light.a", state: "on", attributes: [:], lastChanged: nil)) == "Desk")
    }
}

extension HAScreen.Filter {
    fileprivate var filterDescription: String {
        if case .domain(let domain) = self { return domain }
        return ""
    }
}

@Suite struct HomeAssistantVisibilityTests {
    private let states: [HAEntity] = [
        HAEntity(entityID: "light.visible", state: "on", attributes: [:], lastChanged: nil),
        HAEntity(entityID: "light.hidden", state: "on", attributes: [:], lastChanged: nil),
        HAEntity(entityID: "light.disabled", state: "unavailable", attributes: [:], lastChanged: nil),
        HAEntity(
            entityID: "light.room", state: "on",
            attributes: ["entity_id": .array([.string("light.visible"), .string("light.hidden")])], lastChanged: nil),
    ]

    private let registry = HomeAssistantClient.Registry(
        entries: [
            .init(entityID: "light.visible", hiddenBy: nil, disabledBy: nil, areaID: "kitchen"),
            .init(entityID: "light.hidden", hiddenBy: "user", disabledBy: nil, areaID: nil),
            .init(entityID: "light.disabled", hiddenBy: nil, disabledBy: "integration", areaID: nil),
            .init(entityID: "light.room", hiddenBy: nil, disabledBy: nil, areaID: nil),
        ],
        areas: ["kitchen": "Dapur"])

    @Test func keepsOnlyUserVisibleEntities() {
        let visible = HomeAssistantClient.visible(states, registry: registry)
        #expect(visible.map(\.entityID) == ["light.visible", "light.room"])
    }

    @Test func keepsEverythingWhenRegistryIsUnavailable() {
        #expect(HomeAssistantClient.visible(states, registry: nil).count == 4)
    }

    @Test func readsAreaNameAndGroupMembers() {
        #expect(registry.areaName("light.visible") == "Dapur")
        #expect(registry.areaName("light.room") == nil)
        #expect(states[3].isGroup)
        #expect(states[3].groupMembers == ["light.visible", "light.hidden"])
        #expect(!states[0].isGroup)
    }

    @Test func trailingValueFollowsTheDomain() {
        #expect(HAEntitiesCommand.stateValue(states[0]) == "on")
        let dim = HAEntity(
            entityID: "light.dim", state: "on", attributes: ["brightness": .number(128)], lastChanged: nil)
        #expect(HAEntitiesCommand.stateValue(dim) == "50%")
        let fan = HAEntity(
            entityID: "fan.desk", state: "on", attributes: ["percentage": .number(40)], lastChanged: nil)
        #expect(HAEntitiesCommand.stateValue(fan) == "40%")
        let temp = HAEntity(
            entityID: "sensor.temp", state: "23.5", attributes: ["unit_of_measurement": .string("°C")],
            lastChanged: nil)
        #expect(HAEntitiesCommand.stateValue(temp) == "23.5 °C")
        let door = HAEntity(
            entityID: "binary_sensor.door", state: "on", attributes: ["device_class": .string("door")],
            lastChanged: nil)
        #expect(HAEntitiesCommand.stateValue(door) == "Open")
    }

    @Test func storeGainsFavoritesWithoutLosingOlderData() throws {
        let old = Data(#"{"hidden":["light.x"],"names":{"light.y":"Dapur"}}"#.utf8)
        var store = try JSONDecoder().decode(HAStore.self, from: old)
        #expect(store.hidden == ["light.x"])
        #expect(store.names == ["light.y": "Dapur"])
        #expect(store.favorites.isEmpty)
        store.favorites.append("light.y")
        let roundTrip = try JSONDecoder().decode(HAStore.self, from: JSONEncoder().encode(store))
        #expect(roundTrip.favorites == ["light.y"])
    }

    @Test func optimisticStateFollowsTheService() {
        let lamp = HAEntity(entityID: "light.kitchen", state: "off", attributes: [:], lastChanged: nil)
        #expect(HAEntitiesCommand.optimisticState("toggle", for: lamp) == "on")
        let on = HAEntity(entityID: "light.kitchen", state: "on", attributes: [:], lastChanged: nil)
        #expect(HAEntitiesCommand.optimisticState("toggle", for: on) == "off")
        #expect(HAEntitiesCommand.optimisticState("turn_on", for: lamp) == "on")
        #expect(HAEntitiesCommand.optimisticState("turn_off", for: on) == "off")
        let blind = HAEntity(entityID: "cover.blind", state: "closed", attributes: [:], lastChanged: nil)
        #expect(HAEntitiesCommand.optimisticState("toggle", for: blind) == "open")
        #expect(HAEntitiesCommand.optimisticState("open_cover", for: blind) == "open")
        #expect(HAEntitiesCommand.optimisticState("set_position", for: blind) == nil)
    }

    @Test func websocketReplyDecodes() {
        let json: [String: JSONValue] = [
            "id": .number(1), "type": .string("result"), "success": .bool(true), "result": .array([]),
        ]
        let reply = HAAWebSocket.Response(json)
        #expect(reply.id == 1)
        #expect(reply.success == true)
        #expect(reply.result?.decode(as: [HomeAssistantClient.RegistryEntry].self)?.isEmpty == true)
    }
}
