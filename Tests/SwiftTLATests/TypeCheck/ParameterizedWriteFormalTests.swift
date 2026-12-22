import Foundation
import SwiftTLA
import Testing
import TLAPlusParser
import TLAPlusSyntax
import UpstreamParity
@testable import SwiftTLACompiler

extension ExecutableFieldIdentityTests {
    /// Compare physical lexical identities even when TLC observes identical values.
    @Test("The third scheduled TLA definition reads the second equal writer")
    func configuredParameterizedWriter() throws {
        let turn = try CheckedTurn(machine: ParameterizedWrites.Machine.self, in: "ParameterizedWriteIdentityFixtures.swift")
        let root = turn.bundle.root.tla
        let name = try turn.action("advance")

        let original = try orderedReads(of: name, in: root)
        try #require(original.first != original.second)
        try #require(original.operand.trimmedDescription == original.second)
        let stale = try orderedReads(of: name, in: readingFirstWrite(of: name, in: root))
        #expect(stale.operand.trimmedDescription == stale.first)
        #expect(stale.operand.trimmedDescription != stale.second)
    }

    /// The authored turn writes x = 0, x = 1, y = x, x = y + 1. The altered module differs only in the third read,
    /// so it ends with x = 1 and y = 0 instead of x = 2 and y = 1.
    @Test("Pinned TLC accepts the authored parameterized writes and rejects a module that reads the superseded one",
          .enabled(if: pinnedTLCIsInstalled), arguments: [false, true])
    func configuredStaleParameterizedRead(stale: Bool) throws {
        let turn = try CheckedTurn(machine: ParameterizedWrites.Machine.self, in: "ParameterizedWriteIdentityFixtures.swift")
        let bundle = turn.bundle
        let distinct = try turn.action("distinct")
        func number(_ value: Int) -> String {
            bundle.usesConfiguredInt64 ? ConfiguredInt64.literal(value) : String(value)
        }
        let original = bundle.root.tla
        let root = stale ? try readingFirstWrite(of: distinct, in: original) : original
        try #require((root != original) == stale)
        let probe = "ParameterizedReadProbe"
        let result = try runProbe(bundle: bundle, root: root, name: probe, probe: """
            ---- MODULE \(probe) ----
            EXTENDS \(bundle.root.name), TLC
            ProbeNext == x = \(number(0)) /\\ \(distinct)(\(number(1)))
            AuthoredWrites ==
                /\\ z = \(number(0))
                /\\ IF x = \(number(0)) THEN y = \(number(0)) ELSE x = \(number(2)) /\\ y = \(number(1))
            ExpectedTotal == TLCGet("stats").distinct = 2
            ====
            """, cfg: """
            INIT Init
            NEXT ProbeNext
            CHECK_DEADLOCK FALSE
            INVARIANT AuthoredWrites
            POSTCONDITION ExpectedTotal
            """, id: stale ? "parameterized-stale-read" : "parameterized-ordered-read")
        try #require(result.outcome == (stale ? .safetyViolation : .completed), "\(result.output)")
        #expect(result.output.contains("Invariant AuthoredWrites is violated") == stale, "\(result.output)")
    }

    /// The names of the first two ordered definitions of an action, and the body of the third.
    private func orderedReads(
        of action: String, in source: String
    ) throws -> (first: String, second: String, operand: ExprSyntax) {
        let parsed = TLAPlusParser.Parser.parse(source: source)
        try #require(!parsed.hasError)
        let declaration = try #require(parsed.module.units.compactMap { $0.as(OperatorDeclSyntax.self) }
            .first { $0.definedName == action })
        let guarded = try #require(declaration.body.as(IfExprSyntax.self))
        #expect(guarded.elseBody.trimmedDescription == "FALSE")
        var expression = guarded.thenBody
        var bindings: [OperatorDeclSyntax] = []
        while bindings.count < 3 {
            while let group = expression.as(ParenExprSyntax.self) { expression = group.expression }
            let scope = try #require(expression.as(LetExprSyntax.self), "Expected ordered LET in \(expression)")
            try #require(scope.definitions.count == 1)
            let definition = try #require(scope.definitions.first?.as(OperatorDeclSyntax.self))
            bindings.append(definition)
            expression = scope.body
        }
        return (try #require(bindings[0].definedName), try #require(bindings[1].definedName), bindings[2].body)
    }

    /// The same module, except that the third ordered definition of the action reads the first write, not the second.
    private func readingFirstWrite(of action: String, in source: String) throws -> String {
        let reads = try orderedReads(of: action, in: source)
        try #require(reads.first != reads.second && reads.operand.trimmedDescription == reads.second)
        var bytes = Array(source.utf8)
        let start = reads.operand.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = reads.operand.endPositionBeforeTrailingTrivia.utf8Offset
        bytes.replaceSubrange(start..<end, with: reads.first.utf8)
        return String(decoding: bytes, as: UTF8.self)
    }

    @Test("Pinned TLC observes ordered parameterized writes before overflow and a false guard",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredParameterizedHistory() throws {
        let turn = try CheckedTurn(machine: ParameterizedWrites.Machine.self, in: "ParameterizedWriteIdentityFixtures.swift")
        let bundle = turn.bundle
        try #require(bundle.usesConfiguredInt64)
        let advance = try turn.action("advance")
        let overflow = try turn.action("overflow")
        let disabled = try turn.action("disabled")
        func reports(_ action: String, argument: String) throws -> String {
            try [turn.sites(action), turn.failure(action), turn.before(action)]
                .map { "\($0)(\(argument))" }.joined(separator: ", ")
        }
        let zero = #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 0>>"#
        let one = #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 1>>"#
        let two = #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 2>>"#
        let max = #"<<"__SwiftTLA_UTF8_V1__INT64", 32767, 65535, 65535, 65535>>"#
        let probe = "ParameterizedWritesProbe"
        let source = #"""
            ---- MODULE \#(probe) ----
            EXTENDS \#(bundle.root.name), Sequences, FiniteSets, TLC
            ProbeNext == x = \#(zero) /\ \#(advance)(\#(one))
            CorrectPrefix(e, payload, values) ==
                LET b == e.before
                IN /\ e.target = 0
                   /\ e.branch = <<>>
                   /\ payload = <<"integerOverflow.addition", <<\#(one), \#(max)>>>>
                   /\ Len(b) = 3
                   /\ <<b[1].target, b[2].target, b[3].target>> = <<0, 0, 1>>
                   /\ values = <<\#(one), \#(one), \#(one)>>
                   /\ Cardinality({b[1].binding, b[2].binding, b[3].binding, e.site}) = 4
            Outcome ==
                /\ z = \#(zero)
                /\ IF x = \#(zero) THEN y = \#(zero) ELSE x = \#(two) /\ y = \#(one)
                /\ ~ENABLED \#(overflow)(\#(max))
                /\ ~ENABLED \#(disabled)(\#(max))
                /\ ~\#(try turn.safety("overflow"))(\#(max))
                /\ ~\#(try turn.safety("disabled"))(\#(max))
                /\ CorrectPrefix(\#(try reports("overflow", argument: max)))
                /\ CorrectPrefix(\#(try reports("disabled", argument: max)))
            ExpectedTotal == TLCGet("stats").distinct = 2
            ====
            """#
        let config = """
            INIT Init
            NEXT ProbeNext
            CHECK_DEADLOCK FALSE
            INVARIANT Outcome
            POSTCONDITION ExpectedTotal
            """
        let result = try runProbe(bundle: bundle, root: bundle.root.tla, name: probe, probe: source,
            cfg: config, id: "parameterized-writes")
        try #require(result.outcome == .completed, "\(result.output)")
    }
}
