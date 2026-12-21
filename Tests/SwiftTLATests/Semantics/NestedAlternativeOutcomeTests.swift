import Foundation
import SwiftTLA
import Testing
import TLAPlusParser
import TLAPlusSyntax
import UpstreamParity
@testable import SwiftTLACompiler

struct NestedAlternativeOutcomeTests {
    @Test("Terminal routing stays observable independently of the reached write history", arguments: [false, true])
    func terminalRoutingIsIndependentOfFailureHistory(nested: Bool) throws {
        let branches = """
            let route = try #oneOf(0...1)
            if route == 0 {
                let first = 1
                x = first / divisor
            } else {
                x = 1 / divisor
            }
            """
        let source = """
            @TLAModel
            struct Routes {
                private(set) var x = 0
                private(set) var y = 0
                private(set) var divisor = 0
                @Action mutating func pick() throws {
                    \(nested ? "let top = try #oneOf(0...1)\nif top == 0 {" : "")
                    \(branches)
                    \(nested ? "}" : "")
                }
            }
            """
        let turn = try CheckedTurn(source: source, declaration: "Routes")
        let name = try turn.choiceFailures("pick")
        let history = try turn.definition(name)
        for arm in [0, 1] {
            let path = nested ? "<<0, \(arm)>>" : "<<\(arm)>>"
            #expect(history.contains("branch |-> \(path), site |-> 0, target |-> 0, before |-> <<>>"))
        }
        // Both branches divide 1 by 0. Neither is the signed overflow case.
        #expect(history.components(separatedBy: #"<<"divisionByZero", <<divisor>>>>"#).count == 3)
        #expect(!history.contains("integerOverflow"))
        let assignment = "x' = SwiftDiv(first, divisor)"
        let wrong = "y' = SwiftDiv(first, divisor)"
        let pick = try turn.action("pick")
        func readsFirstOnce(_ source: String) throws -> Bool {
            let parsed = TLAPlusParser.Parser.parse(source: source)
            try #require(!parsed.hasError)
            let declarations = parsed.module.units.compactMap { $0.as(OperatorDeclSyntax.self) }
            let report = try #require(declarations.first { $0.definedName == name })
            #expect(report.body.trimmedDescription == history)
            let action = try #require(declarations.first { $0.definedName == pick }).body.trimmedDescription
            return !action.contains(wrong) && action.components(separatedBy: assignment).count == 2
        }
        let root = turn.bundle.tla
        try #require(try readsFirstOnce(root))
        for replacement in [wrong, "\(assignment) /\\ \(assignment)"] {
            let mutant = root.replacingOccurrences(of: assignment, with: replacement)
            try #require(mutant != root)
            #expect(try !readsFirstOnce(mutant))
        }
    }

    private func signedDivision() throws -> CheckedTurn {
        let source = """
            @TLAModel
            struct SignedDivision {
                private(set) var x: Int = #anyOf(Set([Int.min, 1]))
                @Action mutating func divide() {
                    x = x / -1
                }
            }
            """
        return try CheckedTurn(source: source, declaration: "SignedDivision")
    }

    @Test("The signed division bound keeps division and its original operands")
    func signedDivisionReport() throws {
        let turn = try signedDivision()
        try #require(turn.bundle.usesConfiguredInt64)
        let failure = try turn.definition(turn.failure("divide"))
        #expect(failure == "<<\"integerOverflow.division\", <<x, \(ConfiguredInt64.literal(-1))>>>>")
        #expect(!failure.contains("divisionByZero"))
        let guardBody = try turn.definition(turn.safety("divide"))
        #expect(guardBody == "__SwiftIntCanSubtract(\(ConfiguredInt64.literal(0)), x)")
    }

    @Test("Pinned TLC disables only the overflow start of signed division", .enabled(if: pinnedTLCIsInstalled))
    func configuredSignedDivision() throws {
        let turn = try signedDivision()
        let n = ConfiguredInt64.literal
        let probe = "SignedDivisionProbe"
        let body = #"""
            ---- MODULE \#(probe) ----
            EXTENDS \#(turn.bundle.root.name), TLC
            TestNext == FALSE /\ UNCHANGED x
            Expected ==
                IF x = \#(n(Int.min))
                THEN /\ ~\#(try turn.safety("divide"))
                     /\ ~ENABLED divide
                     /\ \#(try turn.failure("divide")) = <<"integerOverflow.division", <<\#(n(Int.min)), \#(n(-1))>>>>
                ELSE /\ x = \#(n(1)) /\ \#(try turn.safety("divide"))
                     /\ ENABLED (divide /\ x' = \#(n(-1)))
                     /\ ~ENABLED (divide /\ x' /= \#(n(-1)))
            AllStarts == TLCGet("stats").distinct = 2
            ====
            """#
        let cfg = "INIT Init\nNEXT TestNext\nINVARIANT Expected\nPOSTCONDITION AllStarts\nCHECK_DEADLOCK FALSE\n"
        let result = try ExecutableFieldIdentityTests().runProbe(bundle: turn.bundle, root: turn.bundle.tla,
            name: probe, probe: body, cfg: cfg, id: "signed-division-outcomes")
        try #require(result.outcome == .completed, "\(result.output)")
    }

    @Test("Pinned TLC observes the guarded nested failures and exact surviving branches", .enabled(if: pinnedTLCIsInstalled))
    func configuredNestedAlternatives() throws {
        let source = """
            @TLAModel
            struct NestedAlternativeOutcomes {
                private(set) var gate: Int = #anyOf(Set([0, 1, 2]))
                private(set) var x = 0
                private(set) var y = 0
                private(set) var unread = false
                private(set) var divisor = 0

                @Action mutating func pick() throws {
                    if gate < 2 {
                        let outer = try #oneOf(0...1)
                        if outer == 0 {
                            unread = true
                            x = 7
                            y = 1 / divisor
                            try #when(gate == 0)
                        } else {
                            let inner = try #oneOf(0...1)
                            if inner == 0 {
                                x = 9
                                try #when(gate == 0)
                                y = 1 / divisor
                            } else {
                                x = 4
                                y = 5
                            }
                        }
                    } else {
                        x = 6
                        y = 7
                    }
                }
            }
            """
        let turn = try CheckedTurn(source: source, declaration: "NestedAlternativeOutcomes")
        let pick = try turn.action("pick")
        let history = try turn.choiceFailures("pick")
        let probe = "NestedAlternativeOutcomeProbe"
        let body = #"""
            ---- MODULE \#(probe) ----
            EXTENDS \#(turn.bundle.root.name), Sequences, FiniteSets, TLC
            TestNext == FALSE /\ UNCHANGED <<gate, x, y, unread, divisor>>
            Sibling == x' = 4 /\ y' = 5 /\ ~unread'
            Other == x' = 6 /\ y' = 7 /\ ~unread'
            ExpectedSuccessor == IF gate = 2 THEN Other ELSE Sibling
            ExpectedRelation ==
                /\ ENABLED (\#(pick) /\ ExpectedSuccessor)
                /\ ~ENABLED (\#(pick) /\ ~ExpectedSuccessor)
            First(event) ==
                LET row == event.sites
                IN /\ row.action = 0 /\ row.branch = <<0, 0>> /\ row.choices = <<0>> /\ row.target = 2
                   /\ event.payload = <<"divisionByZero", <<0>>>>
                   /\ event.values = <<TRUE, 7>>
                   /\ row.before = <<[binding |-> 0, target |-> 3], [binding |-> 1, target |-> 1]>>
                   /\ row.site = 2
            Second(event) ==
                LET row == event.sites
                IN /\ row.action = 0 /\ row.branch = <<0, 1, 0>> /\ row.choices = <<1, 0>> /\ row.target = 2
                   /\ event.payload = <<"divisionByZero", <<0>>>>
                   /\ event.values = <<9>>
                   /\ row.before = <<[binding |-> 0, target |-> 1]>>
                   /\ row.site = 1
            ExpectedHistory == LET rows == \#(history) IN
                IF gate = 2 THEN rows = {}
                ELSE /\ Cardinality(rows) = (IF gate = 1 THEN 1 ELSE 2)
                     /\ \E row \in rows : First(row)
                     /\ gate = 0 => (\E row \in rows : Second(row))
            AllStarts == TLCGet("stats").distinct = 3
            ====
            """#
        let cfg = "INIT Init\nNEXT TestNext\nINVARIANTS ExpectedRelation ExpectedHistory\nPOSTCONDITION AllStarts\nCHECK_DEADLOCK FALSE\n"
        let result = try ExecutableFieldIdentityTests().runProbe(bundle: turn.bundle, root: turn.bundle.tla,
            name: probe, probe: body, cfg: cfg, id: "nested-alternative-outcomes")
        try #require(result.outcome == .completed, "\(result.output)")
    }
}
