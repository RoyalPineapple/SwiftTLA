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
        ("@Invariant var busyStays: Bool { isBusy || previous.nowServing == 0 }", "", "",
         "A check that reads `previous` reads stored properties only, for now: write the computed property or helper "
            + "out in the check."),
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
}
