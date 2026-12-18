import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import Testing
@testable import SwiftTLACompiler

extension ExecutableFieldIdentityTests {
    @Test("The declared scalar payload passes membership before enabledness, dispatch and checking")
    func payloadEnabledness() throws {
        typealias Counter = EnablednessCounter
        let first = try Counter.Machine.makeMachine()
        let registered: Counter.Action = .raise(to: 2)
        #expect(try first.enabledActions() == [registered])
        #expect(try first.formalCall(for: registered) == FormalActionCall(name: "Raise", arguments: [.int(2)]))
        for rejected in [Counter.Action.raise(to: 1), .raise(to: 3)] {
            #expect(try first.isEnabled(rejected) == false)
            #expect(try first.successors(for: rejected).isEmpty)
            var trial = first
            #expect(throws: GeneratedMachineError.noMatchingSuccessor) {
                try trial.send(rejected)
            }
            #expect(trial.snapshot == first.snapshot)
        }

        var arrival = first
        try arrival.send(registered)
        let accepted = arrival.snapshot
        #expect(arrival.state.value == 2)
        #expect(try first.isEnabled(registered))
        #expect(try first.successors(for: registered).map(\.snapshot) == [arrival.snapshot])
        #expect(try arrival.enabledActions() == [.next])
        try arrival.send(.next)
        #expect(arrival.state.value == 3)
        #expect(try arrival.enabledActions().isEmpty)

        var context = CheckingContext(registers: try first.initialCheckingRegisters())
        var actual: [Counter.Action: [Counter.Machine.Snapshot]] = [:]
        let found = try first.visitValidationOutcomes(checking: &context) { label, next in
            actual[label, default: []].append(next.snapshot)
            return true
        } onEvaluationFailure: { _, failure in throw failure }
        #expect(found)
        #expect(Set(actual.keys) == [registered])
        #expect(actual[registered] == [accepted])

        for selected in [true, false] {
            let scenario = Counter.Machine.ValidationScenario.run(
                selected ? "WithAvailable" : "WithoutAvailable", checking: selected ? [.Available] : [], deadlock: nil)
            let graph = try scenario.explore(maximumStates: 4)
            #expect(graph.states.map(\.state.value).sorted() == [0, 2, 3])
            #expect(graph.edgeCount == 2)
            #expect(graph.safetyViolations.isEmpty)
        }
    }

    @Test("Pinned TLC sees the same payload membership and transitions with and without the selected Available invariant",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredPayloadEnabledness() throws {
        let model = try compiledFixture(EnablednessCounter.self, in: "StructEnablednessFixtures.swift")
        let rendered = try model.render()
        let exported = rendered.tlaBundle
        let raise = try #require(model.program.behavior.actions.first { $0.declaration.name == "Raise" }).renderedName
        let finish = try action("Finish", in: rendered)

        func n(_ value: Int) -> String { exported.usesConfiguredInt64 ? ConfiguredInt64.literal(value) : String(value) }

        let name = "FieldIdentityActionArgumentProbe"
        let probe = #"""
            ---- MODULE \#(name) ----
            EXTENDS \#(exported.root.name), TLC
            ExpectedSnapshot ==
                /\ value \in {\#(n(0)), \#(n(2)), \#(n(3))}
                /\ (ENABLED \#(raise)(\#(n(2)))) = (value = \#(n(0)))
                /\ ~(ENABLED \#(raise)(\#(n(1))))
                /\ (ENABLED \#(finish.emittedInvocationName)) = (value = \#(n(2)))
            AllowedEdge ==
                \/ value = \#(n(0)) /\ value' = \#(n(2))
                \/ value = \#(n(2)) /\ value' = \#(n(3))
            ExpectedEdges == [][AllowedEdge]_value
            ExpectedTotal == TLCGet("stats").distinct = 3
            ====
            """#
        for selected in [true, false] {
            let keys: Set<String> = selected ? ["Available"] : []
            let checks = try rendered.checkSelection(checking: keys, checkDeadlock: false)
            #expect(Set(checks.tlcInvariantNames) == keys)
            let bundle = try rendered.tlaBundle(checking: keys, checkDeadlock: false)
            let id = selected ? "field-identity-payload-available" : "field-identity-payload-unselected"
            let cfg = """
                INIT Init
                NEXT Next
                CHECK_DEADLOCK FALSE
                INVARIANT ExpectedSnapshot
                PROPERTY ExpectedEdges
                POSTCONDITION ExpectedTotal
                """ + checks.tlcInvariantNames.map { "\nINVARIANT \($0)" }.joined()
            let result = try runProbe(bundle: bundle, root: bundle.root.tla, name: name, probe: probe, cfg: cfg, id: id)
            try #require(result.outcome == .completed, "\(result.output)")
            print("Semantic probe · \(id) · TLC=three states with only the admitted payload edge and Finish")
        }
    }
}

extension ExecutableFieldIdentityTests {
    @Test("The declared argument cannot be replaced by an equal-valued field and its matching metatype")
    func pairedPayloadMutation() throws {
        let authored = PayloadIdentityFixture.source
        let name = PayloadIdentityFixture.name
        let model = try CompiledModel(source: authored, declarationNamed: name)
        let selected = try #require(model.program.behavior.actions.first { $0.declaration.name == "Raise" })
        let source = try expandedModel(authored)
        let baseline = try compileExpansion(source)
        try #require(baseline.status == 0, "\(baseline.output)")
        let uses = try stepUses(named: "_step\(selected.id.ordinal)", in: source, modelName: name)
        let alternate = try token("witness", in: model)
        let captured = try #require(uses.initializers[alternate]?.as(FunctionCallExprSyntax.self))
        let marker = try #require(captured.arguments.last?.expression.trimmedDescription)
        try #require(marker.hasSuffix(".self"))
        let origin = "SwiftTLA._NativeEntry<\(marker.dropLast(".self".count))>.self"
        let argumentOrigin = "_FieldArgument\(selected.id.ordinal)_0.self"
        let destinations = uses.calls["_nativeWriteField", default: []].filter {
            $0.arguments.first { $0.label?.text == "from" }?.expression.trimmedDescription == argumentOrigin
        }
        try #require(destinations.count == 1)
        let arguments = Array(destinations[0].arguments)
        try #require(arguments.count >= 2 && arguments[1].label?.text == "from")
        let retagged = replacing(arguments[1].expression, with: origin, in: source)
        let changed = replacing(arguments[0].expression, with: alternate, in: retagged)
        let rejected = try compileExpansion(changed)
        #expect(rejected.status != 0, "\(rejected.output)")
        #expect(rejected.output.contains("error:") && rejected.output.contains("_nativeWriteField"), "\(rejected.output)")
    }

    @Test("The expansion validator checks the raw argument and membership guard in both native paths")
    func rawPayloadMutations() throws {
        let name = PayloadIdentityFixture.name
        let authored = try payloadDeclaration(PayloadIdentityFixture.source, name: name)
        let compilation = try ModelSourceCompiler.parseAndVerify(authored)
        let source = try expandedModel(PayloadIdentityFixture.source)
        let baseline = try payloadDeclaration(source, name: name)
        try FieldIdentityProjection.validate(in: baseline, for: compilation)

        let dispatch = try stepUses(named: "_commitSelected", in: source, modelName: name)
        let visitor = try stepUses(named: "_visitSuccessors", in: source, modelName: name)
        for uses in [dispatch, visitor] {
            let capture = try #require(uses.calls["_nativeCaptureActionArgument"]?.first)
            try #require(uses.calls["_nativeCaptureActionArgument"]?.count == 1)
            let raw = try #require(capture.arguments.first?.expression)
            try #require(raw.is(DeclReferenceExprSyntax.self))
            let range = try #require(uses.calls["_nativeIntegerRangeBounds"]?.first)
            let upper = try #require(range.arguments.last?.expression)
            try #require(upper.trimmedDescription == "2")
            for (expression, replacement) in [(raw, "2"), (upper, "3")] {
                let changed = replacing(expression, with: replacement, in: source)
                let substituted = try payloadDeclaration(changed, name: name)
                do {
                    try FieldIdentityProjection.validate(in: substituted, for: compilation)
                    Issue.record("The compiler accepted replacing \(expression) with \(replacement) in the payload path")
                } catch let diagnostic as SourceParseDiagnostic {
                    #expect(diagnostic.message.contains("argument") || diagnostic.message.contains("membership"),
                            "\(diagnostic.message)")
                }
            }
        }
    }

    @Test("The selected and enumerated enabledness paths cannot widen the authored argument domain")
    func enablednessPayloadMutations() throws {
        let name = "EnablednessCounter"
        let source = try String(contentsOf: testSourceFile("StructEnablednessFixtures.swift"), encoding: .utf8)
        let authored = try payloadDeclaration(source, name: name)
        let compilation = try ModelSourceCompiler.parseAndVerify(authored)
        let ordinal = try #require(compilation.program.behavior.actions.first { $0.declaration.name == "Raise" }).id.ordinal
        // The shared fixture contains multiple models. The expansion host accepts one declaration.
        let expanded = try expandedModel("import SwiftTLA\nimport SwiftTLAMacros\n" + authored.trimmedDescription)
        let original = try payloadDeclaration(expanded, name: name)
        try FieldIdentityProjection.validate(in: original, for: compilation)
        let uses = try stepUses(named: "_isEnabled\(ordinal)", in: expanded, modelName: name, parameterCount: 3)
        let observation = try #require(uses.calls["_nativeWithoutWriteHistory"]?.first)
        let changedScope = replacing(observation.calledExpression, with: "SwiftTLA._wrongObservationScope", in: expanded)
        let changedModel = try payloadDeclaration(changedScope, name: name)
        #expect(throws: SourceParseDiagnostic.self) {
            try FieldIdentityProjection.validate(in: changedModel, for: compilation)
        }
        for helper in ["_nativeIntegerRangeBounds", "_nativeIntegerRange"] {
            let calls = uses.calls[helper, default: []]
            try #require(calls.count == 1, "\(helper)")
            let limit = try #require(calls[0].arguments.last?.expression)
            try #require(limit.trimmedDescription == "2")
            let changed = replacing(limit, with: "3", in: expanded)
            let typeChecked = try compileExpansion(changed)
            try #require(typeChecked.status == 0, "\(typeChecked.output)")
            let mutant = try payloadDeclaration(changed, name: name)
            do {
                try FieldIdentityProjection.validate(in: mutant, for: compilation)
                Issue.record("Accepted a widened domain in the enabledness call to \(helper)")
            } catch let error as SourceParseDiagnostic {
                #expect(error.message.contains("typed enabledness must check membership and forward the selected action argument"),
                        "\(error)")
            }
        }
    }

    private func payloadDeclaration(_ source: String, name: String) throws -> StructDeclSyntax {
        try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == name })
    }
}

private enum PayloadIdentityFixture {
    static let name = "PayloadIdentity"
    static let source = #"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct PayloadIdentity {
            var value: Int = 0
            var witness: Int = 2
            var observed: Int = 0

            @TLAName("Raise") @Action mutating func raise(@In(1...2) to target: Int) throws {
                try require(value == 0 && target > 1)
                observed = witness
                value = target
            }
        }
        """#
}
