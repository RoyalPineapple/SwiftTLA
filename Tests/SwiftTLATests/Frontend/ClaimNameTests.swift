import Testing
import enum SwiftTLAGateCore.GateRule
import SwiftTLA
@testable import SwiftTLACompiler

/// An action or claim is named by its method or property. `@TLAName("Name")` gives it another name in TLA+.
struct ClaimNameTests {
    private static func model(_ members: String) -> String {
        """
        @TLAModel struct Named {
            private(set) var value = 0
            \(members)
        }
        """
    }

    @Test("A claim and an action take their property or method name, or the name @TLAName gives")
    func namesFromDeclarations() throws {
        let source = Self.model("""
            @Action mutating func step() { value = 1 - value }
            @TLAName("Reset") @Action mutating func reset() { value = 0 }
            @Invariant var bounded: Bool { value <= 1 }
            @TLAName("TypeOK") @TLAName(label: "Type check") @Invariant var typeOK: Bool { value >= 0 }
            @TLAName("SeenOne") @Reachable var seen: Bool { value == 1 }
            @Temporal var recurring: TemporalProperty { .alwaysEventually(value == 0) }
            """)
        let tla = try CheckedTurn(source: source, declaration: "Named").bundle.tla
        for name in ["step ==", "Reset ==", "bounded ==", "TypeOK =="] {
            #expect(tla.contains(name), "\(name) in \(tla)")
        }
        #expect(!tla.contains("reset =="))
        #expect(!tla.contains("typeOK =="))
    }

    @Test("A name written in the mark is the old spelling", arguments: [
        (#"@Invariant("Bounded") var bounded: Bool { value <= 1 }"#, "claim by its property", #"@TLAName("Bounded")"#),
        (#"@Reachable("Seen") var seen: Bool { value == 1 }"#, "claim by its property", #"@TLAName("Seen")"#),
        (#"@Temporal("Live") var live: TemporalProperty { .eventually(value == 1) }"#, "claim by its property",
         #"@TLAName("Live")"#),
        (#"@StateView("View") var view: Int { value }"#, "claim by its property", #"@TLAName("View")"#),
        (#"@Symmetry("Values") var values: Set<Int> { [0, 1] }"#, "claim by its property", #"@TLAName("Values")"#),
        (#"@Action("Halt") mutating func halt() { value = 0 }"#, "action by its method", #"@TLAName("Halt")"#)
    ])
    func rejectsWrittenName(member: String, owner: String, replacement: String) {
        let source = Self.model("@Action mutating func step() { value = 1 - value }\n    " + member)
        do {
            _ = try CompiledModel(source: source, declarationNamed: "Named")
            Issue.record("Accepted a name written in the mark: \(member)")
        } catch {
            let message = String(describing: error)
            #expect(message.contains("Name the \(owner). Write `\(replacement)` to give it another name in TLA+."), "\(message)")
        }
    }

    // The model's members start on line 3: the second declaration of the name is on line 5.
    @Test("Two claims, or two actions, with one formal name are refused at the second", arguments: [
        """
        @Action mutating func step() { value = 1 - value }
        @TLAName("Safe") @Invariant var low: Bool { value <= 1 }
        @TLAName("Safe") @Invariant var high: Bool { value >= 0 }
        """,
        """
        @Action mutating func step() { value = 1 - value }
        @Invariant var low: Bool { value <= 1 }
        @TLAName("low") @Reachable var high: Bool { value == 1 }
        """,
        """
        @Action mutating func step() { value = 1 - value }
        @TLAName("Step") @Action mutating func up() { value = 1 }
        @TLAName("Step") @Action mutating func down() { value = 0 }
        """,
    ])
    func rejectsSharedFormalNames(members: String) {
        #expect(targetRefusals(in: Self.model(members)) == [GateRefusal(.sharedFormalName, line: 5)])
    }
}
