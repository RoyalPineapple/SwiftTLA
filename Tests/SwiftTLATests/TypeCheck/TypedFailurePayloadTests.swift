import SwiftTLA
import Testing
import TLAPlusParser
import TLAPlusSyntax
import UpstreamParity
@testable import SwiftTLACompiler

extension ExecutableFieldIdentityTests {
    @Test("Pinned TLC rejects a reordered or missing operand in an emitted addition failure",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredOverflowPayloadMutants() throws {
        let model = try compiledFixture(ParameterizedWrites.self, in: "ParameterizedWriteIdentityFixtures.swift")
        let rendered = try model.render()
        let bundle = rendered.tlaBundle
        try #require(bundle.usesConfiguredInt64)
        let root = bundle.root.tla
        let overflow = try #require(rendered.actions.first { $0.sourceName == "overflow" }).emittedBaseName
        let action = try #require(model.program.behavior.actions.first { $0.declaration.name == "overflow" })
        let historyName = "__SwiftTLAActionFailureHistory\(action.id.ordinal)"
        let parsed = TLAPlusParser.Parser.parse(source: root)
        try #require(!parsed.hasError)
        let history = try #require(parsed.module.units.compactMap { $0.as(OperatorDeclSyntax.self) }
            .first { $0.definedName == historyName })
        let payloads = OverflowPayloadOperands(viewMode: .sourceAccurate)
        payloads.walk(history.body)
        try #require(payloads.pairs.count == 1)
        let pair = try #require(payloads.pairs.first)
        let terms = pair.elements.map { $0.expression.trimmedDescription }
        try #require(terms.count == 2 && terms[0] != terms[1])
        let start = pair.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = pair.endPositionBeforeTrailingTrivia.utf8Offset

        let name = "TypedFailurePayloadProbe"
        let one = #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 1>>"#
        let maximum = #"<<"__SwiftTLA_UTF8_V1__INT64", 32767, 65535, 65535, 65535>>"#
        let source = #"""
            ---- MODULE \#(name) ----
            EXTENDS \#(bundle.root.name), Sequences
            ProbeNext == FALSE /\ UNCHANGED <<x, y, z>>
            ExpectedOperandPayload ==
                LET h == \#(historyName)(\#(maximum)) IN
                IF Len(h) = 1 THEN
                    /\ ~ENABLED \#(overflow)(\#(maximum))
                    /\ h[1].payload = <<"integerOverflow", "addition", <<\#(one), \#(maximum)>>>>
                ELSE FALSE
            ====
            """#
        let config = """
            INIT Init
            NEXT ProbeNext
            CHECK_DEADLOCK FALSE
            INVARIANT ExpectedOperandPayload
            """
        let baseline = try runProbe(bundle: bundle, root: root, name: name, probe: source,
            cfg: config, id: "typed-failure-payload")
        try #require(baseline.outcome == .completed, "\(baseline.output)")

        for (mutation, replacement) in [
            ("wrong-order", "<<\(terms[1]), \(terms[0])>>"),
            ("omitted-operand", "<<\(terms[0])>>")
        ] {
            var bytes = Array(root.utf8)
            bytes.replaceSubrange(start..<end, with: replacement.utf8)
            let altered = String(decoding: bytes, as: UTF8.self)
            try #require(altered != root)
            try #require(!TLAPlusParser.Parser.parse(source: altered).hasError)
            let result = try runProbe(bundle: bundle, root: altered, name: name, probe: source,
                cfg: config, id: "typed-failure-payload-\(mutation)")
            try #require(result.outcome == .safetyViolation, "\(mutation)\n\(result.output)")
            #expect(result.output.contains("Invariant ExpectedOperandPayload is violated"), "\(mutation)\n\(result.output)")
        }
    }
}

private final class OverflowPayloadOperands: TLAPlusSyntax.SyntaxVisitor {
    var pairs: [TLAPlusSyntax.TupleExprSyntax] = []

    override func visit(_ node: TLAPlusSyntax.RecordFieldSyntax) -> TLAPlusSyntax.SyntaxVisitorContinueKind {
        guard node.name.text == "payload",
              let payload = node.value.as(TLAPlusSyntax.TupleExprSyntax.self),
              let first = payload.elements.first,
              payload.elements.count == 3,
              first.expression.trimmedDescription == #""integerOverflow""#,
              let operands = payload.elements.last?.expression.as(TLAPlusSyntax.TupleExprSyntax.self) else {
            return .visitChildren
        }
        pairs.append(operands)
        return .skipChildren
    }
}
