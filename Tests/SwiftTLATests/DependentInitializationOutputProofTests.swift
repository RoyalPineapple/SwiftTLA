import Foundation
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler
import SwiftTLACompilerSupport
import SwiftParser
import SwiftSyntax
import SwiftTLAMacros
import Testing

@Suite("Dependent initialization output proof input")
struct DependentInitializationOutputProofTests {
    @Test("Generated initial machines and checked TLA module retain dependent choices")
    func emittedInitialStates() throws {
        let machines = try DependentInitializationOutputProofModel.Machine.initialMachines()
        #expect(Set(machines.map { [$0.state.seed, $0.state.choice] }) == [[0, 0], [1, 0], [1, 1]])
        for seed in [-1, 0, 1, 2] {
            for choice in [-1, 0, 1, 2] {
                let selected = DependentInitializationOutputProofModel.State(seed: seed, choice: choice)
                if (seed == 0 && choice == 0) || (seed == 1 && (choice == 0 || choice == 1)) {
                    #expect(try DependentInitializationOutputProofModel.Machine.makeMachine(selected).state == selected)
                } else {
                    #expect(throws: GeneratedMachineError.invalidInitialState) {
                        try DependentInitializationOutputProofModel.Machine.makeMachine(selected)
                    }
                }
            }
        }

        _ = try compiledFixture(DependentInitializationOutputProofModel.self, in: "DependentInitializationOutputProofFixtures.swift").render().tlaBundle.root.tla


        let fallible = #spec("DependentInitializationOutputProofModel") {
            let seed = Var<Int>("seed")
            let choice = Var<Int>("choice")
            Variable(seed, in: IntRange(0, through: 1))
            Variable(choice, in: If(seed == 0,
                    then: SetExpr<Int>.literal(0),
                    else: SetExpr<Int>.literal(seed, seed + 9_223_372_036_854_775_807)))
            let proof = Algorithm(label: "DependentInitializationOutputProofModel") {
                Do(DependentInitializationOutputProofModel.Action.finish) {
                    Assign(choice, to: choice)
                    Stop()
                }
            }
            proof
        }
        let fallibleProgram = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: fallible.compile()))
        let outcomes = try CompiledRuntime(program: fallibleProgram).initialOutcomes()
        try #require(outcomes.states.count == 1)
        let seedID = try #require(fallibleProgram.layout.variables.first { $0.declaration.name == "seed" }).id
        let choiceID = try #require(fallibleProgram.layout.variables.first { $0.declaration.name == "choice" }).id
        #expect(try outcomes.states[0].value(for: seedID) == .integer(0))
        #expect(try outcomes.states[0].value(for: choiceID) == .integer(0))
        #expect(outcomes.firstFailure == .integerOverflow(.addition, operands: [1, Int.max]))
        #expect(outcomes.firstFailureInitializerOrdinal == choiceID.ordinal)
        try #require(outcomes.failures.count == 1)
        let seed = try #require(TLAStateProjection.Token(validating: "seed"))
        #expect(outcomes.failures[0].site == .initializer(choiceID.ordinal))
        #expect(try outcomes.failures[0].formalBindingsBeforeFailure() == TLAStateProjection(validating: [
            .init(token: seed, value: .int(1))
        ]))
        var fallibleEmitter = NativeSwiftEmitter(model: try MacroCompilation(
            typeName: "DependentInitializationOutputProofModel", program: fallibleProgram))
        let native = try #require(try fallibleEmitter.machineMembers().first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_initialStates"
        })
        try #require(native.description.contains("SwiftTLA._nativeIntAdd(_arithmetic0, _arithmetic1)"))
        let fallibleTLA = try fallibleProgram.renderModule().renderedModuleSource
        #expect(try fallible.compile().render().tlaBundle.root.tla == fallibleTLA)
        #expect(fallibleTLA.split(separator: "\n").contains { $0.hasPrefix("__SwiftTLAInitialFailureEvents == ") })
        if !fallibleTLA.contains("__SwiftTLAInitialOverflowFailure\(choiceID.ordinal)(") {
            Issue.record("Fallible memberOf domain lost its TLA initial failure relation")
        } else {
            try #require(fallibleTLA.split(separator: "\n").contains {
                $0.hasPrefix("  /\\ (IF ") && $0.contains("THEN choice \\in ")
            })
            #expect(!fallibleTLA.contains("__SwiftTLASelectedInitialFailureRecord"))
        }

        let plainSet = #spec("DependentInitializationOutputProofModel") {
            let seed = Var<Int>("seed")
            let choice = Var<Int>("choice")
            Variable(seed, in: IntRange(0, through: 1))
            Variable(choice, in: SetExpr<Int>.literal(seed, seed + 9_223_372_036_854_775_807))
            let proof = Algorithm(label: "DependentInitializationOutputProofModel") {
                Do(DependentInitializationOutputProofModel.Action.finish) {
                    Assign(choice, to: choice)
                    Stop()
                }
            }
            proof
        }
        let afterRange = #spec("DependentInitializationOutputProofModel") {
            let seed = Var<Int>("seed")
            let choice = Var<Int>("choice")
            Variable(seed, in: IntRange(0, through: 1))
            Variable(choice, seed + 9_223_372_036_854_775_807)
            let proof = Algorithm(label: "DependentInitializationOutputProofModel") {
                Do(DependentInitializationOutputProofModel.Action.finish) {
                    Assign(choice, to: choice)
                    Stop()
                }
            }
            proof
        }
        for (label, specification, expectedChoices) in [
            ("plainSet", plainSet, [0, Int.max]),
            ("afterRange", afterRange, [Int.max]),
        ] {
            let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
            let seed = try #require(program.layout.variables.first { $0.declaration.name == "seed" }).id
            let choice = try #require(program.layout.variables.first { $0.declaration.name == "choice" }).id
            let outcomes = try CompiledRuntime(program: program).initialOutcomes()
            try #require(outcomes.states.count == expectedChoices.count)
            #expect(try outcomes.states.map { try $0.value(for: seed) }
                == expectedChoices.map { _ in CompiledValue.integer(0) })
            #expect(Set(try outcomes.states.map { try $0.value(for: choice) })
                == Set(expectedChoices.map(CompiledValue.integer)))
            #expect(outcomes.firstFailure == .integerOverflow(.addition, operands: [1, Int.max]))
            #expect(outcomes.firstFailureInitializerOrdinal == choice.ordinal)
            var emitter = NativeSwiftEmitter(model: try MacroCompilation(
                typeName: "DependentInitializationOutputProofModel", program: program))
            _ = try emitter.machineMembers()
            let tla = try program.renderModule().renderedModuleSource
            #expect(try specification.compile().render().tlaBundle.root.tla == tla)
            if !tla.contains("__SwiftTLAInitialOverflowFailure\(choice.ordinal)(") {
                Issue.record("Fallible Int initialization lost its TLA failure relation: \(label)")
            }
        }
    }

    @Test("Generated Swift initial bindings follow the compiled initialization plan")
    func generatedSwiftInitialBindingsFollowPlan() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("DependentInitializationOutputProofFixtures.swift")
        let source = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(source.statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first { $0.name.text == "DependentInitializationOutputProofModel" })
        _ = try TLASpecVerifier.parseAndVerify(declaration)

        let authoredSource = try String(contentsOf: fixture, encoding: .utf8)
        let namedSource = authoredSource
            .replacingOccurrences(of: "var seed: Int", with: "var seed: Seed")
            .replacingOccurrences(of: "enum Action:", with: "enum Seed: Int, CaseIterable { case zero = 0, one = 1 }\n    enum Action:")
            .replacingOccurrences(of: "seed: .oneOf(IntRange(0, through: 1))", with: "seed: .oneOf(SetExpr<Seed>.literal(.zero, .one))")
            .replacingOccurrences(of: #"State.initial(\.seed) == 0"#, with: #"State.initial(\.seed) == Seed.zero"#)
        let namedDeclaration = try #require(Parser.parse(source: namedSource).statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first { $0.name.text == "DependentInitializationOutputProofModel" })
        let named = try TLASpecVerifier.parseAndVerify(namedDeclaration)
        let namedSeed = try #require(named.program.layout.variables.first {
            $0.declaration.name == "seed"
        })
        #expect(named.program.variableTypes[namedSeed.id] == .named("Seed"))
        _ = try named.program.renderModule()
        var namedEmitter = NativeSwiftEmitter(model: named)
        _ = try namedEmitter.machineMembers()

        let mathematicalSource = authoredSource.replacingOccurrences(of: "seed: .oneOf(IntRange(0, through: 1))",
            with: "seed: .oneOf(Int.all)")
        let mathematicalDeclaration = try #require(Parser.parse(source: mathematicalSource)
            .statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
            .first { $0.name.text == "DependentInitializationOutputProofModel" })
        let mathematical = try TLASpecVerifier.parseAndVerify(mathematicalDeclaration)
        let mathematicalSeed = try #require(mathematical.program.layout.variables.first {
            $0.declaration.name == "seed"
        })
        let mathematicalInitialization = try #require(mathematical.program.behavior.initializations.first {
            $0.variable == mathematicalSeed.id
        }?.initialization)
        guard case .memberOf(let mathematicalDomain) = mathematicalInitialization else {
            Issue.record("The mathematical Int initializer must retain its membership domain")
            return
        }
        #expect(mathematicalDomain.operation == .integerSet)
        #expect(mathematicalDomain.children.isEmpty)
        #expect(mathematicalDomain.resultType == .set(.int))
        _ = try mathematical.program.renderModule()
        var mathematicalEmitter = NativeSwiftEmitter(model: mathematical)
        _ = try mathematicalEmitter.machineMembers()

        let assumptionOnlySource = """
        @TLAModel
        enum AssumptionOnly {
            static var spec: TLASpec { #spec("AssumptionOnly") { Assume(true) } }
        }
        """
        let assumptionOnlyDeclaration = try #require(Parser.parse(source: assumptionOnlySource)
            .statements.first?.item.as(EnumDeclSyntax.self))
        let assumptionOnly = try TLASpecVerifier.parseAndVerify(assumptionOnlyDeclaration)
        #expect(assumptionOnly.program.layout.variables.isEmpty)
        #expect(assumptionOnly.program.behavior.initializations.isEmpty)
        let emptyStateOutcomes = try CompiledRuntime(program: assumptionOnly.program).initialOutcomes()
        #expect(emptyStateOutcomes.states.count == 1)
        #expect(emptyStateOutcomes.failures.isEmpty)
        var assumptionOnlyEmitter = NativeSwiftEmitter(model: assumptionOnly)
        _ = try assumptionOnlyEmitter.machineMembers()
    }
}
