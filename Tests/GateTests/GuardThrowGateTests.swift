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

    /// A refusal after a write is refused as `#when` is there: every refusal comes before the first write.
    @Test func aRefusalAfterAWriteIsRefusedAsWhenIs() throws {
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
        for (refusal, clause) in [("guard count < 3 else { throw .full }", "throws(Full)"), ("try #when(count < 3)", "throws")] {
            let result = Gate.check(source: source(refusal, clause), file: "Counter.swift")
            #expect(result.models.isEmpty)
            let diagnostic = try #require(result.diagnostics.first, "nothing was refused")
            #expect(diagnostic.message.contains("before the first assignment"), "\(diagnostic.message)")
        }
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

/// What the review of the first version found (soundness/review-594/REPORT.md in the project files).
extension GuardThrowGateTests {
    private static func refused(_ source: String) -> String? {
        let result = Gate.check(source: source, file: "Model.swift")
        return result.models.isEmpty ? result.diagnostics.first?.message : nil
    }

    /// The generated machine treats only the method's own named error as a refusal; any other error would escape the
    /// check and stop the actor where the TLA+ waits. So a guard that throws needs `throws(SomeError)`.
    @Test(arguments: ["throws", "", "throws(Never)", "throws(any Error)"])
    func aGuardThatThrowsNamesItsError(_ clause: String) {
        #expect(Self.refused(Self.source("guard open else { throw .closed }", throwing: clause)) == Gate.namedError)
    }

    /// The shape the review found compiling: a plain-throws helper called from a process.
    @Test func aPlainThrowsHelperIsRefused() {
        let source = """
            @TLAModel struct GuardRegion {
                enum E: Error { case x }
                private(set) var open = false
                private(set) var done = false
                private mutating func finish() throws { guard open else { throw E.x }; done = true }
                @Process private mutating func reserve() async throws { try finish() }
                @Action mutating func openUp() { open = true }
            }
            """
        #expect(Self.refused(source) == Gate.namedError)
    }

    /// The thrown value is never part of the model, so it must not trap or change anything.
    @Test(arguments: [
        "guard open else { throw .eightySixed([Item.reuben][1]) }",
        "guard open else { throw { onHand[item] = 0; return .closed }() }",
        "guard open else { throw make(.closed) }",
        "guard open else { throw .eightySixed(item.next) }",
        "guard open else { throw OrderError.eightySixed(Item.allCases.first!) }",
    ])
    func theThrownValueIsACase(_ refusal: String) {
        #expect(Self.refused(Self.source(refusal)) == Gate.plainReason)
    }

    @Test(arguments: [
        "guard open else { throw .closed }",
        "guard open else { throw OrderError.closed }",
        "guard open else { throw .eightySixed(item) }",
        "guard open else { throw OrderError.eightySixed(.reuben) }",
    ])
    func aCaseWithNamesIsAccepted(_ refusal: String) {
        let message = Self.refused(Self.source(refusal))
        #expect(message == nil || message != Gate.plainReason, "\(message ?? "")")
    }

    /// In a step body and in a process region, a guard that throws reads as `#when` does there.
    @Test func aStepAndAProcessSayNoAsWhenDoes() throws {
        func step(_ refusal: String, _ clause: String) -> String {
            """
            @TLAModel struct GuardStep {
                enum E: Error { case notReady }
                private(set) var count = 0
                private(set) var open = false
                @Step private mutating func go() \(clause) {
                    \(refusal)
                    count += 1
                }
                @Process private mutating func run() async throws { try await go() }
                @Action mutating func openUp() { open = true }
            }
            """
        }
        let guarded = try GateTests.model(step("guard open else { throw .notReady }", "throws(E)")).exported()
        let when = try GateTests.model(step("try #when(open)", "throws")).exported()
        #expect(guarded.tla == when.tla)
        #expect(guarded.configuration == when.configuration)

        func region(_ refusal: String, _ clause: String) -> String {
            """
            @TLAModel struct GuardRegion {
                enum E: Error { case x }
                private(set) var open = false
                private(set) var done = false
                @Process private mutating func reserve() async \(clause) {
                    \(refusal)
                    done = true
                }
                @Action mutating func openUp() { open = true }
            }
            """
        }
        let guardedRegion = try GateTests.model(region("guard open else { throw .x }", "throws(E)")).exported()
        let whenRegion = try GateTests.model(region("try #when(open)", "throws")).exported()
        #expect(guardedRegion.tla == whenRegion.tla)
    }
}
