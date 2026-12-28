import Foundation
import SwiftTLAGateCore
import Testing

struct BoundOwnerProjectionTests {
    private func checked(_ edit: (String) -> String) throws -> Gate.Result {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/RenamedHolder/Sources")
        func source(_ name: String) throws -> (file: String, source: String) {
            let url = sources.appendingPathComponent(name)
            return (url.path, try String(contentsOf: url, encoding: .utf8))
        }
        let library = try source("RelayKit/FIFO.swift")
        let actor = try source("DoorClient/Inventory.swift")
        let owner = """
            import SwiftTLA
            import SwiftTLAMacros
            import RelayKit

            @TLAModel struct Counter {
                @Owned private(set) var room = Stockroom(receiver: Inventory(initial: 5), inbox: .init(capacity: 1),
                    outbox: .init(capacity: 2), offers: [.take(amount: 1)], tickets: [nil, 0, 1])

                private(set) var address: Int? = nil

                @Action mutating func submit() throws(Refusal) {
                    try room.post(.take(amount: 1), ticket: nil)
                }

                @Invariant var valid: Bool {
                    room.inbox.capacity == 1 && room.receiver.initial == 5
                        && (room.inbox.pending.isEmpty || accepts(room.inbox.pending[0].input))
                        && (room.outbox.pending.count < 2 || answered(room.outbox.pending[1]))
                }

                private func accepts(_ value: Inventory.Input) -> Bool {
                    switch value { case .take(let units): units == 1 }
                }

                private func answered(_ item: Stockroom.Publication) -> Bool {
                    switch item {
                    case .event: false
                    case .reply(let ticket, .take(let amount)): ticket == address && amount >= 0
                    }
                }
            }
            """
        return Gate.check(sources: [actor, (file: "Call.swift", source: edit(owner))], libraries: ["RelayKit": [library]])
    }

    @Test func ownerReadsThePayloadOfItsBoundReceiver() throws {
        let result = try checked { $0 }
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.models.contains { $0.name.swift == "Counter" })
    }

    @Test(arguments: [
        ("room.inbox.capacity", "room.inbox.missing", "missing"),
        ("Inventory.Input", "Inventory.Missing", "Inventory.Missing"),
        ("Stockroom.Publication", "Stockroom.Missing", "Stockroom.Missing"),
        (".take(amount: 1)", ".take(other: 1)", "Inventory.Input.take"),
        (".take(let amount)", ".missing(let amount)", "missing"),
        ("receiver: Inventory", "unbound: Inventory", "required link")
    ])
    func unresolvedComponentsAreRejected(original: String, altered: String, reason: String) throws {
        let result = try checked { $0.replacingOccurrences(of: original, with: altered) }
        #expect(result.diagnostics.contains { $0.span.file == "Call.swift" && $0.message.contains(reason) },
            "\(result.diagnostics)")
    }
}
