import AppKit
import ExtensionKit
// Foundation has a Host too.
import class ExtensionKit.Host
import Foundation

actor ConnectionCommand: Command {
    private let start: ExtensionWire.Start

    init(start: ExtensionWire.Start) {
        self.start = start
    }

    func show(on host: Host) async {
        guard let client = HAConfig(start: start).map(HomeAssistantClient.init(config:)) else {
            return host.render(.failure("Home Assistant isn't configured", HAError.notConfigured, retry: "reload"))
        }
        do {
            let config = try await client.configuration()
            let name = config["location_name"]?.stringValue ?? "Home Assistant"
            let version = config["version"]?.stringValue ?? "?"
            host.render(
                .list(
                    .init(
                        sections: [
                            .init(items: [
                                .init(
                                    id: "connected", title: "Connected to \(name)",
                                    subtitle: "Home Assistant \(version)",
                                    image: .symbol("checkmark.circle.fill", tint: .green),
                                    actions: [
                                        .init(id: "reload", title: "Check Again", image: .symbol("arrow.clockwise"))
                                    ])
                            ])
                        ])))
        } catch {
            host.render(.failure("Couldn't reach Home Assistant", error, retry: "reload"))
        }
    }

    func handle(_ input: ExtensionWire.Input, on host: Host) async {
        if case .action = input { await show(on: host) }
    }
}

struct OpenDashboardCommand: Command {
    let start: ExtensionWire.Start

    func show(on host: Host) async {
        guard let client = HAConfig(start: start).map(HomeAssistantClient.init(config:)) else {
            host.finish(hud: HAError.notConfigured.localizedDescription)
            return
        }
        await MainActor.run { NSWorkspace.shared.open(client.primaryBaseURL) }
        host.finish()
    }
}

struct RunServiceCommand: Command {
    let start: ExtensionWire.Start

    func show(on host: Host) async {
        guard let client = HAConfig(start: start).map(HomeAssistantClient.init(config:)) else {
            host.finish(hud: HAError.notConfigured.localizedDescription)
            return
        }
        let arguments = start.arguments ?? [:]
        let service = (arguments["service"] ?? "").trimmingCharacters(in: .whitespaces)
        let entity = (arguments["entity"] ?? "").trimmingCharacters(in: .whitespaces)
        guard service.split(separator: ".").count == 2 else {
            host.finish(hud: "Give the service as domain.service, such as light.turn_on")
            return
        }
        do {
            try await client.callService(service, entityID: entity.isEmpty ? nil : entity)
            host.finish(hud: "Called \(service)")
        } catch {
            host.finish(hud: explain(error))
        }
    }
}

struct ToggleACMenuCommand: Command {
    func show(on host: Host) async {
        host.finish(hud: "Turn the AC Menu on from this extension's page in Tinycast Settings")
    }
}

actor ServicesCommand: Command {
    private let start: ExtensionWire.Start
    private var services: [String] = []
    private var errorMessage: String?
    private var loaded = false

    init(start: ExtensionWire.Start) {
        self.start = start
    }

    func show(on host: Host) async {
        guard let client = HAConfig(start: start).map(HomeAssistantClient.init(config:)) else {
            return host.render(.failure("Home Assistant isn't configured", HAError.notConfigured, retry: "reload"))
        }
        if !loaded {
            host.render(.list(.init(sections: [], isLoading: true)))
            do {
                services = try await client.services()
                loaded = true
                errorMessage = nil
            } catch {
                errorMessage = explain(error)
            }
        }
        if let errorMessage {
            return host.render(.failure("Couldn't list services", Problem(errorMessage), retry: "reload"))
        }
        let items = services.map { name in
            ExtensionUI.List.Item(
                id: name, title: name, subtitle: "Call without an entity",
                image: .symbol("wrench.and.screwdriver"),
                actions: [
                    .init(id: "call:\(name)", title: "Call \(name)", image: .symbol("play.fill"))
                ])
        }
        host.render(
            .list(
                .init(
                    sections: items.isEmpty ? [] : [.init(title: "Services", subtitle: "\(items.count)", items: items)],
                    searchPlaceholder: "Filter services")))
    }

    func handle(_ input: ExtensionWire.Input, on host: Host) async {
        guard case .action(let action) = input else { return }
        if action == "reload" {
            loaded = false
            return await show(on: host)
        }
        guard action.hasPrefix("call:"),
            let client = HAConfig(start: start).map(HomeAssistantClient.init(config:))
        else { return }
        let service = String(action.dropFirst(5))
        do {
            try await client.callService(service)
            await host.showHUD("Called \(service)")
        } catch {
            await host.showHUD(explain(error))
        }
    }
}

actor AssistCommand: Command {
    private let start: ExtensionWire.Start
    private var question = ""
    private var answer: String?
    private var isAsking = false

    init(start: ExtensionWire.Start) {
        self.start = start
    }

    func show(on host: Host) async {
        if let answer {
            host.render(
                .list(
                    .init(sections: [
                        .init(items: [
                            .init(
                                id: "answer", title: answer, subtitle: "Assistant",
                                image: .symbol("sparkles", tint: .blue),
                                actions: [
                                    .init(
                                        id: "ask-again", title: "Ask Another Question",
                                        image: .symbol("arrow.counterclockwise"),
                                        shortcut: .init(key: "return", modifiers: [])),
                                    .init(
                                        id: "copy", title: "Copy Answer", image: .symbol("doc.on.doc")),
                                ])
                        ])
                    ])))
        } else {
            host.render(
                .form(
                    .init(
                        fields: [
                            .init(
                                id: "text", title: "Ask Assist",
                                kind: .text(value: question, placeholder: "Turn on the kitchen light"))
                        ],
                        actions: [
                            .init(
                                id: "ask", title: "Ask", image: .symbol("paperplane"),
                                shortcut: .init(key: "return", modifiers: [.command]))
                        ],
                        focus: .init(fieldID: "text"))))
        }
    }

    func submit(_ action: String, _ values: [String: ExtensionUI.Form.Value], on host: Host) async throws {
        guard action == "ask", case .text(let text)? = values["text"],
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            throw ExtensionUI.Form.Rejection(fieldErrors: ["text": "Type a question."])
        }
        question = text
        guard let client = HAConfig(start: start).map(HomeAssistantClient.init(config:)) else {
            throw ExtensionUI.Form.Rejection(message: HAError.notConfigured.localizedDescription)
        }
        do {
            answer = try await client.conversation(text)
        } catch {
            throw ExtensionUI.Form.Rejection(message: explain(error))
        }
        await show(on: host)
    }

    func handle(_ input: ExtensionWire.Input, on host: Host) async {
        guard case .action(let action) = input else { return }
        if action == "ask-again" {
            answer = nil
            await show(on: host)
        } else if action == "copy", let answer {
            _ = try? await host.request(.copy(text: answer))
            await host.showHUD("Copied answer")
        }
    }
}

actor AddTodoCommand: Command {
    private let start: ExtensionWire.Start
    private var lists: [HAEntity] = []
    private var confirmation: String?

    init(start: ExtensionWire.Start) {
        self.start = start
    }

    func show(on host: Host) async {
        if let confirmation {
            return host.render(
                .list(
                    .init(sections: [
                        .init(items: [
                            .init(
                                id: "added", title: confirmation, image: .symbol("checkmark.circle.fill", tint: .green),
                                actions: [
                                    .init(
                                        id: "again", title: "Add Another Item",
                                        image: .symbol("plus"),
                                        shortcut: .init(key: "return", modifiers: []))
                                ])
                        ])
                    ])))
        }
        guard let client = HAConfig(start: start).map(HomeAssistantClient.init(config:)) else {
            return host.render(.failure("Home Assistant isn't configured", HAError.notConfigured, retry: "reload"))
        }
        do {
            lists = try await client.states().filter { $0.domain == "todo" }
        } catch {
            return host.render(.failure("Couldn't load to-do lists", error, retry: "reload"))
        }
        guard !lists.isEmpty else {
            return host.render(
                .list(
                    .init(
                        sections: [],
                        emptyState: .init(
                            kind: .noData, title: "No to-do lists",
                            message: "Add a to-do list in Home Assistant first."))))
        }
        host.render(
            .form(
                .init(
                    fields: [
                        .init(
                            id: "list", title: "List",
                            kind: .dropdown(
                                options: lists.map { .init(value: $0.entityID, title: $0.friendlyName) },
                                value: lists.first?.entityID)),
                        .init(
                            id: "item", title: "Item", kind: .text(value: "", placeholder: "Buy milk")),
                    ],
                    actions: [
                        .init(
                            id: "add", title: "Add Item", image: .symbol("plus"),
                            shortcut: .init(key: "return", modifiers: [.command]))
                    ],
                    focus: .init(fieldID: "item"))))
    }

    func submit(_ action: String, _ values: [String: ExtensionUI.Form.Value], on host: Host) async throws {
        guard action == "add", let client = HAConfig(start: start).map(HomeAssistantClient.init(config:)) else {
            return
        }
        let listID: String
        if case .text(let value)? = values["list"] { listID = value } else { listID = lists.first?.entityID ?? "" }
        guard case .text(let item)? = values["item"], !item.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            throw ExtensionUI.Form.Rejection(fieldErrors: ["item": "Type the item to add."])
        }
        do {
            try await client.callService("todo.add_item", entityID: listID, data: ["item": item])
            confirmation = "Added “\(item)”"
            await show(on: host)
        } catch {
            throw ExtensionUI.Form.Rejection(message: explain(error))
        }
    }

    func handle(_ input: ExtensionWire.Input, on host: Host) async {
        guard case .action(let action) = input else { return }
        if action == "again" {
            confirmation = nil
            await show(on: host)
        } else if action == "reload" {
            await show(on: host)
        }
    }
}
