import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// `#when` may carry a reason for the application. The reason is text, not part of the model: the TLA+ is the same
/// with it or without it, and only a plain string literal is read.
struct WhenReasonGateTests {
    private static func source(_ when: String) -> String {
        """
        @TLAModel struct Counter {
            private(set) var count = 0
            @Action mutating func add() throws {
                \(when)
                count += 1
            }
        }
        """
    }

    @Test func aReasonLeavesTheTLAPlusUnchanged() throws {
        let plain = try GateTests.model(Self.source("try #when(count < 2)")).exported()
        let reasoned = try GateTests.model(Self.source(#"try #when(count < 2, "Counter is full")"#)).exported()
        #expect(reasoned.tla == plain.tla)
        #expect(reasoned.configuration == plain.configuration)
        #expect(!reasoned.tla.contains("Counter is full"))
    }

    @Test func aReasonMayHoldAnyText() throws {
        let model = try GateTests.model(Self.source(#"try #when(count < 2, "Sandwich isn’t ready")"#))
        #expect(try model.exported().tla.contains("count < 2"))
    }

    @Test(arguments: [
        #"try #when(count < 2, "Count is \(count)")"#,
        #"try #when(count < 2, reason: "Counter is full")"#,
        #"try #when(count < 2, "Counter", "is full")"#
    ])
    func onlyOnePlainStringLiteralIsAReason(_ when: String) throws {
        let result = Gate.check(source: Self.source(when), file: "Counter.swift")
        #expect(result.models.isEmpty)
        let diagnostic = try #require(result.diagnostics.first, "nothing was refused")
        #expect(diagnostic.message == #"Write `try #when(condition)` or `try #when(condition, "reason")`."#)
    }
}
