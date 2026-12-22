import SwiftTLACompilerSupport
import Foundation
import Testing
import SwiftTLAExport
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct TypedActionParameterTests {
    @Test("Finite bound action calls form the complete generated TLA transition relation")
    func finiteBoundCallsRejectMissingOrChangedInvocation() throws {
        let turn = try CheckedTurn(machine: BoundOrderedAssignment.Machine.self, in: "TypedActionParameterFixtures.swift")
        #expect(try turn.definition("Next") == #"\E member \in {1, 2} : select(member)"#)

        let specification = try syntaxSource(BoundOrderedAssignment.self, in: "TypedActionParameterFixtures.swift")
        let step = try #require(specification.sourceAtomicSteps.first)
        // The machine calls the author's `select` method: the varied programs keep the authored struct's surface.
        let fixture = testSourceFile("TypedActionParameterFixtures.swift")
        let syntax = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(syntax.statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == "BoundOrderedAssignment" })
        let surface = try ModelSourceCompiler.parseForExpansion(declaration).model.surface
        let sourceBinding = try #require(step.bindings.first)
        for members in [[2, 10], [-2, -1], [Int.min, 0], [Int.max, 0],
                        [-2_000_000_000, 0], [1_000_000_000_000_000_000, 0]] {
            var varied = specification
            varied.sourceAtomicSteps = [AtomicStep(model: step.model,
                bindings: [ActionBinding(name: sourceBinding.name,
                    domain: .value(.set(Set(members.map(TLAValue.int)))),
                    generatedSwiftType: sourceBinding.generatedSwiftType)])]
            let variedProgram = try IRProgram(inputs: SourceTypeResolver().resolve(in: varied.compile()))
            let binding = try #require(variedProgram.behavior.actions.first?.bindings.first)
            try #require(binding.literalMembers == nil)
            do {
                let values = members.map { $0 == .min ? "Int.min" : String($0) }.joined(separator: ", ")
                let changed = declaration.trimmedDescription.replacingOccurrences(of: "[1, 2]", with: "[\(values)]")
                let variant = try checkedModel(source: changed, declaration: "BoundOrderedAssignment").exported()
                let wide = members.contains { $0.magnitude > Int32.max }
                #expect(ConfiguredInt64.isDeclared(in: variant.tla) == wide)
                let expected = members.map { wide ? ConfiguredInt64.literal($0) : String($0) }.joined(separator: ", ")
                #expect(variant.tla.contains("Next == \\E member \\in {\(expected)} : select(member)\n"))
                var emitter = SwiftEmitter(model: try MacroCompilation(program: variedProgram, surface: surface))
                _ = try emitter.machineMembers()
            } catch {
                Issue.record("Valid quantified Int members \(members) failed their output check: \(error)")
            }
        }
    }

    @Test("A bound ordered assignment keeps its source value through both emitted action routes")
    func boundOrderedAssignmentOutputRejectsRerouting() throws {
        let fixture = testSourceFile("TypedActionParameterFixtures.swift")
        let syntax = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(syntax.statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == "BoundOrderedAssignment" })
        let compiled = try ModelSourceCompiler.parseForExpansion(declaration).model
        var emitter = SwiftEmitter(model: compiled)
        _ = try emitter.machineMembers()
        let api = try #require(compiled.api.actions.first)

        let turn = try CheckedTurn(machine: BoundOrderedAssignment.Machine.self, in: "TypedActionParameterFixtures.swift")
        let binder = try #require(turn.checked.actions.first?.parameters.first?.name.swift)
        #expect(turn.bundle.tla.split(separator: "\n").filter { $0.hasPrefix("select(\(binder)) == ") }.count == 1)
        let definition = try turn.definition("select")
        let bindings = try #require(definition.firstMatch(of: #/LET (__write[0-9]*) == member IN LET (__write[0-9]*) ==/#))
        #expect(bindings.1 != bindings.2)
        #expect(definition.contains("LET \(bindings.2) == \(bindings.1) IN"))
        #expect(definition.contains("value' = \(bindings.1)"))
        #expect(definition.contains("copied' = \(bindings.2)"))
        let machine = try BoundOrderedAssignment.Machine.makeMachine()
        #expect(try machine.actionCandidates() == [.select(member: 1), .select(member: 2)])
        for member in [1, 2] {
            var selected = machine
            try selected.send(.select(member: member))
            #expect(selected.state.value == member && selected.state.copied == member)
            #expect(try machine.formalCall(for: .select(member: member)) ==
                FormalActionCall(name: "select", arguments: [.int(member)]))
        }
        #expect(api.bindings.count == 1)
    }

    @Test("A typed step argument retains its domain, formal call, and assigned result")
    func declaredParametersPreserveNativeAndFormalBindings() throws {
        let machine = try TypedParameterSelection.Machine.makeMachine()
        #expect(try machine.enabledActions() == [.choose(selection: 1), .choose(selection: 2)])
        let result = try #require(TLAStateProjection.Token(validating: "result"))
        for selection in [1, 2] {
            var next = machine
            try next.send(.choose(selection: selection))
            #expect(next.state.result == selection + 1)
            #expect(try machine.formalCall(for: .choose(selection: selection)) ==
                FormalActionCall(name: "choose", arguments: [.int(selection)]))
            #expect(try next.formalProjection(of: next.snapshot).value(for: result) == .int(selection + 1))
        }
    }

    @Test("Evaluation failures quantify every typed action argument and remain selected")
    func parameterizedEvaluationFailuresCoverEveryInvocation() throws {
        let file = "TypedActionParameterFixtures.swift"
        let turn = try CheckedTurn(machine: TypedParameterSelection.Machine.self, in: file)
        #expect(try turn.definition("Next") == #"\E selection \in {1, 2} : choose(selection)"#)
        #expect(try turn.definition("choose") == "result' = selection + 1")

        // Include one argument whose actual addition fails. The universal gate must still
        // reject that invocation even though choosing 1 or 2 gives a valid transition.
        var source = try String(contentsOf: testSourceFile(file), encoding: .utf8)
        let range = try #require(source.range(of: "Set<Int>([1, 2])"))
        source.replaceSubrange(range, with: "Set<Int>([1, 2, Int.max])")
        let wide = try CheckedTurn(source: source, declaration: "TypedParameterSelection")
        try #require(wide.bundle.usesConfiguredInt64)
        let n = ConfiguredInt64.literal
        let domain = "{\(n(1)), \(n(2)), \(n(Int.max))}"
        let safe = try wide.safety("choose")
        let guardBody = "__SwiftIntCanAdd(selection, \(n(1)))"
        #expect(try wide.definition(safe) == guardBody)
        #expect(try wide.definition("choose_defined") == "\\A selection \\in \(domain) : \(guardBody)")
        #expect(try wide.definition("Next") == "\\E selection \\in \(domain) : choose(selection)")
        let report = try wide.definition(wide.failure("choose"))
        #expect(report == "<<\"integerOverflow.addition\", <<selection, \(n(1))>>>>")
        #expect(wide.bundle.cfg.contains("INVARIANT choose_defined\n"))
        #expect(try wide.definition("TypeOK") == "__SwiftIntInRange(result)")
    }

    @Test("Symbolic parameter failures retain the action guard and domain")
    func symbolicEvaluationFailuresUseGuardedDomain() throws {
        let scenario = try #require(BoundStepEnabledness.scenarios().first)
        let file = "EnablednessFixtures.swift"
        let regular = try checkedScenario(scenario, in: file)
        #expect(regular.tlaBundle.tla.contains(#"\E amount \in choices : advance(amount)"#))
        #expect(regular.tlaBundle.tla.contains("count' = count + amount"))
        let overflow = CheckRequest<BoundStepEnabledness.Machine>("wideChoices", configuration: .init(choices: [1, Int.max]),
            checking: [], deadlock: nil)
        let rendered = try checkedScenario(overflow, in: file)
        let bundle = rendered.tlaBundle
        try #require(bundle.usesConfiguredInt64)
        let n = ConfiguredInt64.literal
        #expect(bundle.tla.contains("advance_defined == \\A amount \\in choices : __SwiftIntLess(count, \(n(2))) => __SwiftIntCanAdd(count, amount)"))
        #expect(bundle.tla.contains(#"<<"integerOverflow.addition", <<count, amount>>>>"#))
        #expect(bundle.cfg.contains("INVARIANT advance_defined\n"))
        #expect(bundle.cfg.contains("CONSTANT choices <- __SwiftIntSetting0"))
    }
}

extension TypedActionParameterTests {
    @Test("collection updates accept typed keys and replacement parameters")
    func collectionUpdatesPreserveParameters() throws {
        let machine = try CollectionParameterUpdates.Machine.makeMachine()
        #expect(try machine.enabledActions().count == 4)
        let table = try #require(TLAStateProjection.Token(validating: "table"))
        let partial = try #require(TLAStateProjection.Token(validating: "partial"))
        let sequence = try #require(TLAStateProjection.Token(validating: "sequence"))
        for key in CollectionParameterUpdates.Key.allCases {
            for value in [1, 2] {
                var next = machine
                try next.send(.replace(key: key, value: value))
                #expect(next.state.table[key] == value)
                #expect(next.state.partial == [key: value])
                #expect(next.state.sequence.element(at: 0) == value)
                #expect(next.state.sequence.element(at: 1) == 0)
                #expect(try machine.formalCall(for: .replace(key: key, value: value)) ==
                    FormalActionCall(name: "replace", arguments: [.string(key.rawValue), .int(value)]))
                let projected = try next.formalProjection(of: next.snapshot)
                #expect(projected.value(for: table) == .function([
                    .string("first"): .int(key == .first ? value : 0),
                    .string("second"): .int(key == .second ? value : 0)
                ]))
                #expect(projected.value(for: partial) == .function([.string(key.rawValue): .int(value)]))
                #expect(projected.value(for: sequence) == .function([.int(0): .int(value), .int(1): .int(0)]))
            }
        }
    }
}
