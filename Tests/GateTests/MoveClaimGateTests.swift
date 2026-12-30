import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// An `@Invariant` that reads `previous` is a claim about every move: `[][P]_vars`, with `previous` the state before the
/// move. It is the same claim as an action constraint's condition with the two states named the other way round.
struct MoveClaimGateTests {
    private static func source(_ claim: String, extra: String = "") -> String {
        """
        @TLAModel struct Ticket {
            private(set) var nowServing = 0
            private(set) var open = true
            var isBusy: Bool { nowServing > 0 }
            \(extra)
            @Action mutating func callNext() throws {
                try #when(nowServing < 3)
                nowServing += 1
            }
            @Action mutating func close() { open = false }
            \(claim)
        }
        """
    }

    @Test func aCheckThatReadsPreviousIsAClaimAboutMoves() throws {
        let result = Gate.check(source: Self.source(
            "@Invariant var servesCustomersInOrder: Bool { nowServing >= previous.nowServing }"), file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let claim = try #require(model.claims.first)
        #expect(claim.role == .step)
        #expect(model.dump.contains("step servesCustomersInOrder = intGreaterOrEqual(next.nowServing, nowServing)"), "\(model.dump)")
        let module = try model.exported()
        #expect(module.tla.contains("servesCustomersInOrder == [][nowServing' >= nowServing]_vars"),
            "\(module.tla)")
        #expect(module.configuration.contains("PROPERTY servesCustomersInOrder"), "\(module.configuration)")
        #expect(!module.configuration.contains("INVARIANT servesCustomersInOrder"))
    }

    @Test func helperReceivesTheArrivalAndKeepsTheOriginalArgument() throws {
        let result = Gate.check(source: Self.source(
            "@Invariant var follows: Bool { followsFrom(previous.nowServing) }",
            extra: "func followsFrom(_ old: Int) -> Bool { isBusy && nowServing > old }"), file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let reads = try #require(model.claimDependencies.first).inputs
        #expect(reads.fields.count == 1 && reads.fields == reads.nextFields)
        let tla = try model.exported().tla
        let line = try #require(tla.split(separator: "\n").first { $0.hasPrefix("follows ==") })
        #expect(line.contains("nowServing' > 0") && line.contains("nowServing' > nowServing"))
    }

    @Test func qualifiedPreviousIgnoresALocalWithTheSameName() throws {
        let result = Gate.check(source: Self.source("""
            @Invariant var advances: Bool {
                let previous = nowServing
                return previous > self.previous.nowServing
            }
            """), file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        #expect(try #require(model.claims.first).role == .step)
        let inputs = try #require(model.claimDependencies.first).inputs
        #expect(inputs.fields.count == 1 && inputs.fields == inputs.nextFields)
        #expect(try model.exported().configuration.contains("PROPERTY advances"))
    }

    @Test func aCheckWithoutPreviousStaysAStateInvariant() throws {
        let result = Gate.check(source: Self.source("@Invariant var small: Bool { nowServing <= 3 }"), file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(try #require(result.models.first).claims.first?.role == .invariant)
    }

    @Test(arguments: [
        ("@Invariant var inOrder: Bool { nowServing >= previous.nowServing }", "",
         "@Action mutating func skip() { nowServing = previous.nowServing + 2 }",
         "`previous` is the model one move ago. Read it only in an @Invariant: a step that depends on its own history "
            + "keeps what it needs in state."),
        ("@Invariant var busyStays: Bool { !previous.isBusy || isBusy }", "", "",
         "Read a stored state property through `previous`."),
        ("@Invariant var inOrder: Bool { nowServing >= previous.nowServing }", "func previous() -> Int { 0 }", "",
         "`previous` is the model one move ago, which checks read. Give this member another name."),
        ("@Reachable var jumped: Bool { nowServing == previous.nowServing + 2 }", "", "",
         "`previous` is the model one move ago. Read it only in an @Invariant: a step that depends on its own history "
            + "keeps what it needs in state."),
    ])
    func previousIsReadOnlyInAnInvariant(claim: String, extra: String, action: String, message: String) throws {
        let result = Gate.check(source: Self.source(claim + "\n" + action, extra: extra), file: "Ticket.swift")
        #expect(result.diagnostics.map(\.message).contains(message), "\(result.diagnostics.map(\.message))")
    }

    @Test(arguments: [
        "@Invariant var small: Bool { [1, 2].allSatisfy { previous in previous < 4 } }",
        "@Invariant var small: Bool { [[1], [2]].allSatisfy { previous in previous.count < 4 } }",
        "@Invariant var small: Bool {\n let previous = [nowServing]\n return previous.count == 1\n }",
    ])
    func aValueNamedPreviousIsThatValue(claim: String) throws {
        let result = Gate.check(source: Self.source(claim), file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(try #require(result.models.first).claims.first?.role == .invariant)
    }

    @Test(arguments: [
        "if case .answer(let previous) = message { return previous.count == 1 }\nreturn true",
        "guard case .answer(let previous) = message, previous.count > 0 else { return true }\nreturn previous.count == 1",
        "switch message { case .answer(let previous): return previous.count == 1\ncase .idle: return true }",
    ])
    func payloadNamedPreviousStaysInItsOwnScope(body: String) throws {
        let extra = """
            enum Reply: Hashable, Sendable { case answer(items: [Int]), idle }
            private(set) var message = Reply.idle
            """
        let source = Self.source("@Invariant var small: Bool { \(body) }", extra: extra)
        let result = Gate.check(source: source, file: "Ticket.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        #expect(model.claims.first?.role == .invariant)
        #expect(try model.exported().configuration.contains("INVARIANT small"))
    }

    @Test func aFieldNamedPreviousStaysWhenNoCheckReadsIt() throws {
        let result = Gate.check(source: """
            @TLAModel struct Log {
                private(set) var previous: [Int] = []
                @Action mutating func record() throws {
                    try #when(previous.count < 2)
                    previous.append(1)
                }
                @Invariant var short: Bool { self.previous.count <= 2 }
            }
            """, file: "Log.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(try #require(result.models.first).claims.first?.role == .invariant)
    }

    @Test func aHolderReadsItsOwnedStateOnBothSidesOfOneMove() throws {
        let result = Gate.check(source: """
            @TLAModel struct Stock {
                private(set) var left = 1
                @Action mutating func take() throws(Refusal) {
                    try #when(left > 0)
                    left -= 1
                }
            }
            @TLAModel struct Room {
                @Owned private(set) var stock = Stock()
                @Action mutating func deliver() throws(Refusal) { try stock.take() }
                @Invariant var once: Bool { previous.stock.left == stock.left + 1 }
            }
            """, file: "Room.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "Room" })
        #expect(model.claims.first { $0.name.swift == "once" }?.role == .step)
        let module = try model.exported()
        #expect(module.configuration.contains("PROPERTY once"), "\(module.configuration)")
        #expect(!module.configuration.contains("INVARIANT once"))
    }

    @Test func aMembersCheckAboutMovesIsNotExportedYet() {
        let result = Gate.check(source: """
            @TLAModel struct Tally {
                private(set) var count = 0
                @Action mutating func add() throws {
                    try #when(count < 2)
                    count += 1
                }
                @Invariant var addsOne: Bool { count == previous.count + 1 }
            }
            @TLAModel struct Shop {
                @Owned private(set) var tally = Tally()
                private(set) var open = false
                @Action mutating func openUp() { open = true }
                @Action mutating func add() throws { try tally.add() }
            }
            """, file: "Shop.swift")
        #expect(result.diagnostics.map(\.message).contains(
            "`addsOne` of `tally` reads `previous`; a member's check about moves is not exported to TLA+ yet."),
            "\(result.diagnostics.map(\.message))")
    }
}
