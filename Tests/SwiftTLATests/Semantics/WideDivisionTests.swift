import Foundation
import SwiftTLA
import Testing
import UpstreamParity
@testable import SwiftTLACompiler

struct WideDivisionTests {
    private func turn() throws -> CheckedTurn {
        try CheckedTurn(source: """
            @TLAModel struct SignedWords {
                private(set) var dividend = 0
                private(set) var divisor = 0
                private(set) var result = Int.max
                @Action mutating func divide() { result = dividend / divisor }
                @Action mutating func remainder() { result = dividend % divisor }
                @Action mutating func guarded() {
                    if divisor == 0 { result = 5 } else { result = dividend / divisor }
                }
                @Action mutating func ordered() { result = (dividend + 1) / (1 / divisor) }
            }
            """, declaration: "SignedWords")
    }

    @Test("The two word operations share long division and keep distinct trap payloads")
    func signedOperations() throws {
        let turn = try turn()
        try #require(turn.bundle.usesConfiguredInt64)
        #expect(turn.bundle.tla.components(separatedBy: "RECURSIVE __SwiftIntDivideMagnitudes(_, _)").count == 2)
        #expect(!turn.bundle.tla.contains("SwiftDiv("))
        #expect(!turn.bundle.tla.contains("SwiftRem("))
        for (index, action, kind) in [(1, "divide", "division"), (2, "remainder", "remainder")] {
            #expect(try turn.definition(action).contains("__SwiftIntQuotientAndRemainder(dividend, divisor)[\(index)]"))
            let report = try turn.definition(turn.failure(action))
            #expect(report.contains("<<\"integerOverflow.\(kind)\", <<dividend, divisor>>>>"))
            #expect(report.contains(#"<<"divisionByZero", <<divisor>>>>"#))
        }
        let first = try turn.definition(turn.failure("ordered"))
        #expect(first.contains("integerOverflow.addition"))
        #expect(first.contains("divisionByZero"))
    }

    @Test("Pinned TLC observes exact signed word arithmetic and the first reached failure", .enabled(if: pinnedTLCIsInstalled))
    func signedWordOutcomes() throws {
        let turn = try turn()
        let n = ConfiguredInt64.literal
        let examples: [(Int, Int, Int, Int)] = [
            (7, 3, 2, 1), (-7, 3, -2, -1), (7, -3, -2, 1), (-7, -3, 2, -1),
            (0, -3, 0, 0), (1, .min, 0, 1), (.min, .min, 1, 0), (.max, .min, 0, .max),
            (.min, 1, .min, 0), (.max, -1, -Int.max, 0), (.min, 3, -3074457345618258602, -2),
            (.max, 65536, 140737488355327, 65535)
        ]
        let rows = examples.map { a, b, q, r in "<<\(n(a)), \(n(b)), \(n(q)), \(n(r))>>" }.joined(separator: ",\n        ")
        let probe = "SignedWordProbe"
        let body = #"""
            ---- MODULE \#(probe) ----
            EXTENDS SignedWords, TLC
            Examples == {
                    \#(rows)}
            Starts ==
                /\ result = \#(n(0))
                /\ \/ \E row \in Examples : dividend = row[1] /\ divisor = row[2]
                   \/ dividend = \#(n(Int.min)) /\ divisor = \#(n(-1))
                   \/ dividend = \#(n(Int.max)) /\ divisor = \#(n(0))
            Stop == FALSE /\ UNCHANGED <<dividend, divisor, result>>
            Matches ==
                \A row \in Examples : (dividend = row[1] /\ divisor = row[2]) =>
                    /\ \#(try turn.safety("divide")) /\ \#(try turn.safety("remainder"))
                    /\ ENABLED (divide /\ result' = row[3])
                    /\ ~ENABLED (divide /\ result' /= row[3])
                    /\ ENABLED (remainder /\ result' = row[4])
                    /\ ~ENABLED (remainder /\ result' /= row[4])
            Traps ==
                (dividend = \#(n(Int.min)) /\ divisor = \#(n(-1))) =>
                    /\ ~ENABLED divide /\ ~ENABLED remainder
                    /\ \#(try turn.failure("divide")) = <<"integerOverflow.division", <<dividend, divisor>>>>
                    /\ \#(try turn.failure("remainder")) = <<"integerOverflow.remainder", <<dividend, divisor>>>>
            Skipped ==
                (divisor = \#(n(0))) =>
                    /\ ~ENABLED divide /\ ~ENABLED remainder
                    /\ \#(try turn.failure("divide")) = <<"divisionByZero", <<divisor>>>>
                    /\ \#(try turn.failure("remainder")) = <<"divisionByZero", <<divisor>>>>
                    /\ \#(try turn.safety("guarded")) /\ ENABLED (guarded /\ result' = \#(n(5)))
                    /\ ~ENABLED ordered
                    /\ \#(try turn.failure("ordered")) = <<"integerOverflow.addition", <<dividend, \#(n(1))>>>>
            AllStarts == TLCGet("stats").distinct = \#(examples.count + 2)
            ====
            """#
        let cfg = """
            INIT Starts
            NEXT Stop
            INVARIANTS Matches Traps Skipped
            POSTCONDITION AllStarts
            CHECK_DEADLOCK FALSE
            """
        let result = try ExecutableFieldIdentityTests().runProbe(bundle: turn.bundle, root: turn.bundle.tla,
            name: probe, probe: body, cfg: cfg, id: "signed-word-division")
        try #require(result.outcome == .completed, "\(result.output)")
    }
}
