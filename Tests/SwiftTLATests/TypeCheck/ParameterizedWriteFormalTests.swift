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
        let model = try compiledFixture(ParameterizedWrites.self, in: "ParameterizedWriteIdentityFixtures.swift")
        let rendered = try model.render()
        let root = rendered.tlaBundle.root.tla
        let name = try #require(rendered.actions.first { $0.sourceName == "advance" }).emittedBaseName

        func read(in source: String) throws -> (first: String, second: String, operand: ExprSyntax) {
            let parsed = TLAPlusParser.Parser.parse(source: source)
            try #require(!parsed.hasError)
            let action = try #require(parsed.module.units.compactMap { $0.as(OperatorDeclSyntax.self) }
                .first { $0.definedName == name })
            var expression = action.body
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

        let original = try read(in: root)
        try #require(original.first != original.second)
        try #require(original.operand.trimmedDescription == original.second)
        var bytes = Array(root.utf8)
        let start = original.operand.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = original.operand.endPositionBeforeTrailingTrivia.utf8Offset
        bytes.replaceSubrange(start..<end, with: original.first.utf8)
        let stale = try read(in: String(decoding: bytes, as: UTF8.self))
        #expect(stale.operand.trimmedDescription == stale.first)
        #expect(stale.operand.trimmedDescription != stale.second)
    }

    @Test("Pinned TLC observes ordered parameterized writes before overflow and a false guard",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredParameterizedHistory() throws {
        let model = try compiledFixture(ParameterizedWrites.self, in: "ParameterizedWriteIdentityFixtures.swift")
        let rendered = try model.render()
        let bundle = rendered.tlaBundle
        try #require(bundle.usesConfiguredInt64)
        func base(_ source: String) throws -> String {
            try #require(rendered.actions.first { $0.sourceName == source }).emittedBaseName
        }
        let advance = try base("advance")
        let overflow = try base("overflow")
        let disabled = try base("disabled")
        let zero = #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 0>>"#
        let one = #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 1>>"#
        let two = #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 2>>"#
        let max = #"<<"__SwiftTLA_UTF8_V1__INT64", 32767, 65535, 65535, 65535>>"#
        let probe = "ParameterizedWritesProbe"
        let source = #"""
            ---- MODULE \#(probe) ----
            EXTENDS \#(bundle.root.name), Sequences, FiniteSets, TLC
            ProbeNext == x = \#(zero) /\ \#(advance)(\#(one))
            CorrectPrefix(h) ==
                IF Len(h) # 1 THEN FALSE ELSE
                LET e == h[1]
                    b == e.before
                IN /\ e.target = 0
                   /\ e.payload = <<"integerOverflow", "addition", <<\#(one), \#(max)>>>>
                   /\ Len(b) = 3
                   /\ <<b[1].target, b[2].target, b[3].target>> = <<0, 0, 1>>
                   /\ <<b[1].value, b[2].value, b[3].value>> = <<\#(one), \#(one), \#(one)>>
                   /\ Cardinality({b[1].binding, b[2].binding, b[3].binding, e.site}) = 4
            Outcome ==
                /\ z = \#(zero)
                /\ IF x = \#(zero) THEN y = \#(zero) ELSE x = \#(two) /\ y = \#(one)
                /\ ~ENABLED \#(overflow)(\#(max))
                /\ ~ENABLED \#(disabled)(\#(max))
                /\ CorrectPrefix(__SwiftTLAActionFailureHistory2(\#(max)))
                /\ CorrectPrefix(__SwiftTLAActionFailureHistory3(\#(max)))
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
