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
    ]

    private let registry = Data(
        """
        [
          {"entity_id": "light.visible", "hidden_by": null, "disabled_by": null},
          {"entity_id": "light.hidden", "hidden_by": "user", "disabled_by": null},
          {"entity_id": "light.disabled", "hidden_by": null, "disabled_by": "integration"}
        ]
        """.utf8)

    @Test func keepsOnlyUserVisibleEntities() {
        let visible = HomeAssistantClient.visible(states, registry: registry)
        #expect(visible.map(\.entityID) == ["light.visible"])
    }

    @Test func keepsEverythingWhenRegistryIsUnavailable() {
        #expect(HomeAssistantClient.visible(states, registry: nil).count == 3)
        #expect(HomeAssistantClient.visible(states, registry: Data("nope".utf8)).count == 3)
    }
}
