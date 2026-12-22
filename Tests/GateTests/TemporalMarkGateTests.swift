import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A temporal word on a Bool property means the same formula written with `@Temporal`: `@Eventually var p: Bool { c }`
/// is `@Temporal var p: TemporalProperty { .eventually(c) }`. The reader resolves both to one temporal claim, and the
/// export writes the same module.
struct TemporalMarkGateTests {
    private static func source(_ claim: String) -> String {
        """
        @TLAModel struct Counter {
            private(set) var count = 0
            var isLow: Bool { count < 2 }
            @Fair @Action mutating func advance() throws {
                try #when(count < 3)
                count += 1
            }
            \(claim)
        }
        """
    }

    @Test(arguments: [
        ("@Eventually var finishes: Bool { count == 3 }",
         "@Temporal var finishes: TemporalProperty { .eventually(count == 3) }", "finishes == <>(count = 3)"),
        ("@AlwaysEventually var finishes: Bool { count == 3 }",
         "@Temporal var finishes: TemporalProperty { .alwaysEventually(count == 3) }", "finishes == []<>(count = 3)"),
        ("@EventuallyAlways var finishes: Bool { count == 3 }",
         "@Temporal var finishes: TemporalProperty { .eventuallyAlways(count == 3) }", "finishes == <>[](count = 3)"),
        ("@LeadsTo(from: \\Self.isLow) var finishes: Bool { count == 3 }",
         "@Temporal var finishes: TemporalProperty { .leadsTo(isLow, count == 3) }", "finishes == isLow ~> count = 3"),
    ])
    func aMarkedBoolIsTheFormulaWithThatLeaf(marked: String, written: String, line: String) throws {
        let mark = Gate.check(source: Self.source(marked), file: "Counter.swift")
        let formula = Gate.check(source: Self.source(written), file: "Counter.swift")
        try #require(mark.diagnostics.isEmpty, "\(mark.diagnostics)")
        try #require(formula.diagnostics.isEmpty, "\(formula.diagnostics)")
        let model = try #require(mark.models.first)
        let twin = try #require(formula.models.first)
        #expect(model.claims.isEmpty)
        #expect(model.temporals.count == 1)
        // The same resolved model, apart from where each spelling sits in its source.
        #expect(model.dump == twin.dump)
        let module = try model.exported()
        let expected = try twin.exported()
        #expect(module.tla == expected.tla)
        #expect(module.configuration == expected.configuration)
        #expect(module.tla.contains(line), "\(module.tla)")
        #expect(module.configuration.contains("PROPERTY finishes"))
    }

    @Test(arguments: [
        ("@Eventually var finishes: Int { count }",
         "@Eventually requires an instance `var name: Bool { ... }` with only a getter."),
        ("@AlwaysEventually func finishes(@In(0...3) n: Int) -> Bool { count == n }",
         "@AlwaysEventually requires an instance `var name: Bool { ... }` with only a getter."),
        ("@Eventually(\"Done\") var finishes: Bool { count == 3 }",
         "Name the claim by its property. Write `@TLAName(\"Done\")` to give it another name in TLA+."),
        ("@LeadsTo var finishes: Bool { count == 3 }",
         "@LeadsTo requires the Bool it starts from and an instance `var name: Bool { ... }` with only a getter: "
            + "`@LeadsTo(from: \\Self.waiting) var served: Bool { ... }`."),
        ("@LeadsTo(from: \\Self.count) var finishes: Bool { count == 3 }", "`count` is int, not a Bool."),
        ("@Eventually @Invariant var finishes: Bool { count == 3 }", "Give each checking property only one role."),
    ])
    func aMarkedClaimIsOneBoolProperty(claim: String, message: String) throws {
        let result = Gate.check(source: Self.source(claim), file: "Counter.swift")
        let diagnostic = try #require(result.diagnostics.first, "nothing was refused")
        #expect(diagnostic.message == message)
    }
}
