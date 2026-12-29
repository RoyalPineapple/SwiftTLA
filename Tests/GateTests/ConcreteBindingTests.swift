import Foundation
import SwiftTLAGateCore
import Testing

struct ConcreteBindingTests {
    private let exchange = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        public struct ExchangeOnce<M: Model> {
            @Owned public private(set) var receiver: M
            public let request: M.Input
            public private(set) var observedResults: [M.Reply] = []

            @Process private mutating func relay() async throws {
                try await deliver()
            }

            @Step private mutating func deliver() throws(Refusal) {
                let reply = try receiver.step(request)
                observedResults.append(reply)
            }
        }
        """

    private let chime = """
        import SwiftTLA
        import SwiftTLAMacros
        import RelayKit

        @TLAModel
        struct Chime {
            private(set) var calls = 0

            @Action mutating func ring(loud: Bool) throws(Refusal) -> Bool {
                try #when(calls == 0, "busy")
                calls += 1
                return loud
            }

            @Action mutating func mute() throws(Refusal) -> Bool {
                try #when(calls == 0, "busy")
                calls += 1
                return false
            }
        }
        typealias Exchange = ExchangeOnce<Chime>
        """

    @Test func payloadHolderRequiresBothMemberDeclarationsBeforeBinding() throws {
        func source(tally: String = "Tally", records: String = "Records<Value>") -> String {
            """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel struct Tally {
                private(set) var posted = false
                @Action mutating func record() { posted = true }
            }

            @TLAModel struct Records<Value: Sendable> {
                private(set) var items: [Value] = []
                @Action mutating func append(_ item: Value) { items.append(item) }
            }

            @TLAModel struct Archive<Value: Sendable> {
                @Owned private(set) var tally: \(tally)
                @Owned private(set) var records: \(records)
                @Action mutating func append(_ item: Value) {
                    tally.record()
                    records.append(item)
                }
            }
            """
        }
        let open = Gate.check(source: source(), file: "Owner.swift")
        try #require(open.diagnostics.isEmpty, "\(open.diagnostics)")
        #expect(Set(open.templateRecords.map(\.name)) == ["Archive", "Records"])
        #expect(open.bindings.isEmpty)
        #expect(!open.models.contains { $0.name.swift == "Archive" })
        for (input, message) in [(source(tally: "Unknown"), "Supply a checked model"),
                                 (source(records: "Records<Value, Value>"), "Supply the payload types")] {
            let refused = Gate.check(source: input, file: "Owner.swift")
            #expect(refused.diagnostics.contains { $0.message.hasPrefix(message) })
            #expect(!refused.templateRecords.contains { $0.name == "Archive" })
            #expect(refused.bindings.isEmpty)
        }
    }

    @Test func onlyTheClientResolvesThePrivateTurn() throws {
        let open = Gate.check(source: exchange, file: "ExchangeOnce.swift")
        try #require(open.diagnostics.isEmpty, "\(open.diagnostics)")
        #expect(open.templateRecords.map(\.name) == ["ExchangeOnce"])
        #expect(open.models.isEmpty)
        #expect(open.bindings.isEmpty)
        #expect(open.effects.isEmpty)

        let checked = Gate.check(sources: [("Client.swift", chime)], libraries: ["RelayKit": [("ExchangeOnce.swift", exchange)]])
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        let binding = try #require(checked.bindings.first)
        #expect(binding.receivers.map(\.name) == ["Chime"])
        #expect(binding.alias.name == "Exchange")
        let owner = try #require(binding.owner.model)
        #expect(owner.name.swift == binding.alias.name)
        let plan = try #require(binding.owner.processes.first?.plan)
        #expect(plan.turns.map { $0.method.swift } == ["deliver"])
        #expect(binding.dependencyImport == "@_spi(SwiftTLABinding) import RelayKit")
        let effects = try #require(checked.effects[binding.alias.key])
        let delivery = try #require(effects.turns.first { $0.key.roles.isEmpty && $0.key.number == 1 })
        #expect(delivery.value.outputs == 0)
        #expect(delivery.value.links.isEmpty)
        #expect(binding.owner.effects?.turns == effects.turns)
    }

    @Test func twoTemplatesShareOneStoredDispatchFamilyPerReceiver() throws {
        let renamed = exchange.replacingOccurrences(of: "ExchangeOnce<M: Model>", with: "Other<R: Model>")
            .replacingOccurrences(of: "receiver: M", with: "receiver: R")
            .replacingOccurrences(of: ": M.Input", with: ": R.Input")
            .replacingOccurrences(of: "[M.", with: "[R.")
        let checked = Gate.check(sources: [("Client.swift", chime + "\ntypealias Also = Other<Chime>")],
            libraries: ["RelayKit": [("ExchangeOnce.swift", exchange), ("Other.swift", renamed)]])
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        #expect(checked.bindings.count == 2)
        #expect(checked.storedFamilies.allSatisfy { $0.access.isEmpty })
        #expect(checked.storedFamilies.map(\.type) == ["Chime.StepInput", "Chime.StepReply"])
    }

    @Test func storedWitnessesFollowTheConcreteReceiversAccess() throws {
        for level in ["public", "package", "internal"] {
            let client = chime.replacingOccurrences(of: "struct Chime", with: "\(level) struct Chime")
            let checked = Gate.check(sources: [("Client.swift", client)], libraries: ["RelayKit": [("ExchangeOnce.swift", exchange)]])
            try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
            let access = level == "internal" ? "" : level + " "
            #expect(checked.storedFamilies.map(\.access) == [access, access])
        }
    }

    @Test func wrongInputRefusesOnlyTheConcreteBinding() {
        let bad = exchange.replacingOccurrences(of: "step(request)", with: "step(true)")
        let result = Gate.check(sources: [("Client.swift", chime)], libraries: ["RelayKit": [("ExchangeOnce.swift", bad)]])
        #expect(result.diagnostics.contains { $0.span.file == "ExchangeOnce.swift" && $0.message.contains("Input") },
                "\(result.diagnostics)")
        #expect(result.bindings.isEmpty)
        #expect(!result.models.contains { $0.name.swift == "Exchange" })
    }

    @Test func unboundHolderOutputMustNotAcquireTheSilentWitness() {
        let emitting = exchange.replacingOccurrences(of: "@Owned public", with: """
            @Outputs public enum Output: Hashable, Sendable { case forwarded }
                @Owned public
            """)
        let result = Gate.check(source: emitting, file: "ExchangeOnce.swift")
        #expect(result.diagnostics.contains {
            $0.span.file == "ExchangeOnce.swift"
                && $0.message == "A generic holder cannot declare its own @Outputs enum until its output type is bound."
        }, "\(result.diagnostics)")
        #expect(result.templateRecords.isEmpty)
        #expect(result.models.isEmpty)
    }
}
