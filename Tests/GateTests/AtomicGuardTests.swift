import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// Every refusal in a step comes before the step's first write: Swift makes the changes above a refusal before it says
/// no, and nothing undoes them. A refusal is `try #when`, a `#oneOf` that can have nothing to pick from, or a call
/// that brings either in. A write is a field assignment, a mutating call on a field, an output or a member's action.
struct AtomicGuardTests {
    /// The refusals of a model with one action whose body is `body`, as "line: message start".
    static func refusals(_ body: String) -> [String] {
        let source = """
            @TLAModel struct M {
                @Outputs enum Output: Hashable, Sendable { case said(value: Int) }
                private(set) var a = 0
                private(set) var queue: [Int] = []
                private(set) var waiting: Set<Int> = [1, 2]
                @Action mutating func f() throws {
                    \(body)
                }
            }
            """
        return Gate.check(source: source, file: "Model.swift").diagnostics.filter { $0.severity == .error }
            .map { "\($0.line): \($0.message.prefix(20))" }
    }

    @Test("`isEnabled` after a write asks about a half-changed state", arguments: [
        "a = 1; if isEnabled(.action(.f)) { queue.append(1) }",
        "a = 1; queue.append(isEnabled(.action(.f)) ? 1 : 0)",
        "outputs.said(value: 1); let open = isEnabled(.action(.f)); a = open ? 1 : 0"
    ])
    func enabledAfterAWriteIsRefused(body: String) {
        #expect(Self.refusals(body) == ["7: `isEnabled` here co"])
    }

    @Test("`isEnabled` above the first write is the step's own question")
    func enabledBeforeAWriteIsAccepted() {
        #expect(Self.refusals("let open = isEnabled(.action(.f)); a = 1; if open { queue.append(1) }").isEmpty)
    }

    /// The refusals of a holder whose method for a linked member's outputs has the body `body`.
    static func linkedHandlerRefusals(_ body: String) -> [String] {
        let source = """
            @TLAModel struct Chime {
                @Outputs enum Output { case rang(value: Int) }
                @Action mutating func ring() { outputs.rang(value: 1) }
            }
            @TLAModel struct Door {
                @Linked var chime = Chime()
                private(set) var seen = 0
                @Action mutating func press() throws { try $chime.send(.ring) }
                @Outputs(of: \\Self.$chime)
                private mutating func heard(_ output: Chime.Output) throws {
                    switch output {
                    case .rang: \(body)
                    }
                }
            }
            """
        return Gate.check(source: source, file: "Door.swift").diagnostics.filter { $0.severity == .error }
            .map { "\($0.line): \($0.message.prefix(20))" }
    }

    @Test("A linked member's output waits in its outbox while the method says no, so the method tests first")
    func aLinkedOutputMethodKeepsTheRule() {
        #expect(Self.linkedHandlerRefusals("seen += 1; try #when(seen < 2)") == ["12: `try #when` comes be"])
        #expect(Self.linkedHandlerRefusals("try #when(seen < 2); seen += 1").isEmpty)
    }

    @Test(arguments: [
        "a += 1; try #when(a < 3)",
        "if a > 0 { a = 0 }; try #when(a < 3)",
        "a = 1; if a > 0 { try #when(a < 3) }",
        "outputs.said(value: 1); try #when(a < 3)",
        "queue.append(1); try #when(a < 3)"
    ])
    func aGuardAfterAWriteIsRefused(body: String) {
        #expect(Self.refusals(body) == ["7: `try #when` comes be"])
    }

    @Test(arguments: [
        // The pick happens before the assignment it feeds, so it is the first write.
        "a = try #oneOf(waiting)",
        "queue.append(try #oneOf(waiting))",
        "outputs.said(value: try #oneOf(waiting))",
        // A choice that always has a value cannot say no, so it may come after a write.
        "a = 1; let b = try #oneOf([1, 2]); a = b",
        "a = 1; let b = try #oneOf(1...2); a = b",
        "a = 1; let b = try #oneOf(Set.all(subsetsOf: waiting)); a = b.count",
        "a = 1; if try #oneOf([true, false]) { a = 2 }",
        // Picks into `let`s first, then the writes.
        "let b = try #oneOf(waiting); let c = try #oneOf(waiting); a = b; queue.append(c)",
        // A guard that reads a pick, before any write.
        "let b = try #oneOf(waiting); try #when(b > 1); a = b"
    ])
    func aRefusalBeforeTheFirstWriteIsAccepted(body: String) {
        #expect(Self.refusals(body).isEmpty)
    }

    @Test(arguments: [
        "a = try #oneOf(waiting); queue.append(try #oneOf(waiting))",
        "a = 1; let b = try #oneOf(waiting); a = b",
        "a = 1; let b = try #oneOf(1..<a); a = b",
        "a = 1; if try #oneOf(Set(waiting.map { $0 > 1 })) { a = 2 }",
        "outputs.said(value: 1); let b = try #oneOf(waiting); a = b"
    ])
    func aChoiceThatCanBeEmptyAfterAWriteIsRefused(body: String) {
        #expect(Self.refusals(body) == ["7: This `#oneOf` can ha"])
    }

    /// A `#oneOf` on a path that may not run is not picked ahead of its statement: it stays outside the subset.
    @Test(arguments: [
        "a = a > 0 ? try #oneOf(waiting) : 0",
        "a = if a > 0 { try #oneOf(waiting) } else { 0 }",
        "queue.append(a > 0 && (try #oneOf([true, false])) ? 1 : 0)"
    ])
    func aChoiceOnAConditionalPathIsNotLifted(body: String) {
        #expect(!Self.refusals(body).isEmpty)
    }

    @Test func aGuardRepeatedFromTheTopOfTheStepIsAccepted() {
        #expect(Self.refusals("try #when(a < 3); queue.append(1); try #when(a < 3)").isEmpty)
        // The same test of a field the step has written since is a new test.
        #expect(Self.refusals("try #when(a < 3); a += 1; try #when(a < 3)") == ["7: `try #when` comes be"])
    }

    @Test func aProcessTurnKeepsTheRule() {
        let source = """
            @TLAModel struct P {
                private(set) var x = 0
                private(set) var open = false
                @Process private static func run() async throws { try await tick() }
                @Step private mutating func tick() throws {
                    x += 1
                    try #when(open)
                }
            }
            """
        let refusals = Gate.check(source: source, file: "P.swift").diagnostics.map { "\($0.line): \($0.message.prefix(20))" }
        #expect(refusals == ["7: `try #when` comes be"])
    }
}
