import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A step says no with the author's own error: `guard condition else { throw .reason }` in a method marked
/// `throws(SomeError)`. It means what `try #when(condition)` means. The error is for the application, so the check and
/// the TLA+ read the condition alone, and the error may name values of the state.
struct GuardThrowGateTests {
    private static func source(_ refusal: String, throwing clause: String = "throws(OrderError)") -> String {
        """
        @TLAModel struct Deli {
            enum Item: Hashable, CaseIterable { case reuben, blt }
            enum OrderError: Error, Hashable { case closed, eightySixed(Item) }
            private(set) var open = true
            private(set) var onHand: [Item: Int] = [.reuben: 1, .blt: 0]
            @Action mutating func order(_ item: Item) \(clause) {
                \(refusal)
                onHand[item] = onHand[item, default: 0] - 1
            }
        }
        """
    }

    @Test func aGuardThatThrowsIsAWhen() throws {
        let guarded = try GateTests.model(Self.source("""
            guard open else { throw .closed }
                guard onHand[item, default: 0] > 0 else { throw .eightySixed(item) }
            """)).exported()
        let when = try GateTests.model(Self.source("""
            try #when(open)
                try #when(onHand[item, default: 0] > 0)
            """, throwing: "throws")).exported()
        #expect(guarded.tla == when.tla)
        #expect(guarded.configuration == when.configuration)
        #expect(!guarded.tla.contains("eightySixed"))
    }

    @Test func plainThrowsAndRefusalAreAllowed() throws {
        _ = try GateTests.model(Self.source("try #when(open)", throwing: "throws"))
        _ = try GateTests.model(Self.source("try #when(open)", throwing: "throws(Refusal)"))
    }

    @Test(arguments: [
        // An `else` that does more than throw.
        "guard open else { _ = 1; throw .closed }",
        // A condition that binds.
        "guard let left = onHand[item] else { throw .closed }",
        // Several conditions.
        "guard open, onHand[item, default: 0] > 0 else { throw .closed }",
        // `if` instead of `guard`.
        "if !open { throw .closed }",
        // A throw on its own.
        "throw .closed",
    ])
    func otherRefusalsAreRefused(_ refusal: String) throws {
        let result = Gate.check(source: Self.source(refusal), file: "Deli.swift")
        #expect(result.models.isEmpty)
        let diagnostic = try #require(result.diagnostics.first, "nothing was refused")
        #expect(diagnostic.message.contains("guard condition else { throw reason }") || diagnostic.message.contains("not in the subset"),
            "\(diagnostic.message)")
    }

    /// A refusal after a write is read as `#when` is there too: the machine drops its copy of the step.
    @Test func aRefusalAfterAWriteReadsAsWhenDoes() throws {
        func source(_ refusal: String, _ clause: String) -> String {
            """
            @TLAModel struct Counter {
                enum Full: Error { case full }
                private(set) var count = 0
                @Action mutating func add() \(clause) {
                    count += 1
                    \(refusal)
                }
            }
            """
        }
        let guarded = try GateTests.model(source("guard count < 3 else { throw .full }", "throws(Full)")).exported()
        let when = try GateTests.model(source("try #when(count < 3)", "throws")).exported()
        #expect(guarded.tla == when.tla)
    }

    @Test func rethrowsIsRefused() throws {
        let result = Gate.check(source: Self.source("try #when(open)", throwing: "rethrows"), file: "Deli.swift")
        #expect(result.models.isEmpty)
    }
}

extension GuardThrowGateTests {
    /// An error is an ordinary enum of the model: a process can keep one it caught.
    @Test func anErrorIsAnOrdinaryEnum() throws {
        let source = """
            @TLAModel struct Counter {
                enum Full: Error, CaseIterable { case full, closed }
                private(set) var last: Full? = nil
                @Action mutating func note(_ reason: Full) { last = reason }
            }
            """
        let result = Gate.check(source: source, file: "Counter.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
    }
}
