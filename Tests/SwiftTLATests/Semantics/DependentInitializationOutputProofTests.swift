import Foundation
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import SwiftTLACompilerSupport
import SwiftParser
import SwiftSyntax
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

        // Each probe changes how the fixture starts `choice`, so the start can overflow at seed 1.
        let authoredSource = try String(contentsOf: testSourceFile("DependentInitializationOutputProofFixtures.swift"), encoding: .utf8)
        func probe(_ start: String) throws -> (compiled: MacroCompilation, model: CompiledModel) {
            let original = "choice = #anyOf(seed == 0 ? Set<Int>([0]) : Set<Int>([0, 1]))"
            try #require(authoredSource.contains(original))
            let source = authoredSource.replacingOccurrences(of: original, with: start)
            let declaration = try #require(Parser.parse(source: source).statements.compactMap {
                $0.item.as(StructDeclSyntax.self)
            }.first { $0.name.text == "DependentInitializationOutputProofModel" })
            return (try ModelSourceCompiler.parseAndVerify(declaration),
                try CompiledModel(fixtureSource: source, declarationNamed: "DependentInitializationOutputProofModel"))
        }

        let fallible = try probe("choice = #anyOf(seed == 0 ? Set<Int>([0]) : Set<Int>([seed, seed + 9_223_372_036_854_775_807]))")
        let fallibleProgram = fallible.compiled.program
        #expect(fallibleProgram.layout.variables.contains { $0.declaration.name == "seed" })
        let choiceID = try #require(fallibleProgram.layout.variables.first { $0.declaration.name == "choice" }).id
        var fallibleEmitter = SwiftEmitter(model: fallible.compiled)
        let native = try #require(try fallibleEmitter.machineMembers().first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_initialStates"
        })
        try #require(native.description.contains("SwiftTLA._nativeIntAdd(_arithmetic0, _arithmetic1)"))
        let fallibleTLA = try fallibleProgram.renderModule().renderedModuleSource
        #expect(try fallible.model.render().tlaBundle.root.tla == fallibleTLA)
        #expect(fallibleTLA.split(separator: "\n").contains { $0.hasPrefix("__SwiftTLAInitialFailureEvents == ") })
        if !fallibleTLA.contains("__SwiftTLAInitialOverflowFailure\(choiceID.ordinal)(") {
            Issue.record("Fallible memberOf domain lost its TLA initial failure relation")
        } else {
            try #require(fallibleTLA.split(separator: "\n").contains {
                $0.hasPrefix("  /\\ (IF ") && $0.contains("THEN choice \\in ")
            })
            #expect(!fallibleTLA.contains("__SwiftTLASelectedInitialFailureRecord"))
        }

        for (label, start) in [
            ("plainSet", "choice = #anyOf(Set<Int>([seed, seed + 9_223_372_036_854_775_807]))"),
            ("afterRange", "choice = seed + 9_223_372_036_854_775_807")
        ] {
            let specification = try probe(start)
            let program = specification.compiled.program
            let choice = try #require(program.layout.variables.first { $0.declaration.name == "choice" }).id
            var emitter = SwiftEmitter(model: specification.compiled)
            _ = try emitter.machineMembers()
            let tla = try program.renderModule().renderedModuleSource
            #expect(try specification.model.render().tlaBundle.root.tla == tla)
            if !tla.contains("__SwiftTLAInitialOverflowFailure\(choice.ordinal)(") {
                Issue.record("Fallible Int initialization lost its TLA failure relation: \(label)")
            }
        }
    }

    @Test("Generated Swift initial bindings follow the compiled initialization plan")
    func generatedSwiftInitialBindingsFollowPlan() throws {
        let fixture = testSourceFile("DependentInitializationOutputProofFixtures.swift")
        let source = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(source.statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == "DependentInitializationOutputProofModel" })
        _ = try ModelSourceCompiler.parseAndVerify(declaration)

        let authoredSource = try String(contentsOf: fixture, encoding: .utf8)
        let namedSource = authoredSource
            .replacingOccurrences(of: "var seed: Int", with: "enum Seed: Int, CaseIterable { case zero = 0, one = 1 }\n    var seed: Seed")
            .replacingOccurrences(of: "seed = #anyOf(0...1)", with: "seed = #anyOf(Set<Seed>([.zero, .one]))")
            .replacingOccurrences(of: "seed == 0 ?", with: "seed == Seed.zero ?")
        try #require(namedSource.contains("#anyOf(Set<Seed>") && namedSource.contains("seed == Seed.zero ?"))
        let namedDeclaration = try #require(Parser.parse(source: namedSource).statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == "DependentInitializationOutputProofModel" })
        let named = try ModelSourceCompiler.parseAndVerify(namedDeclaration)
        let namedSeed = try #require(named.program.layout.variables.first {
            $0.declaration.name == "seed"
        })
        #expect(named.program.variableTypes[namedSeed.id] == .named("Seed"))
        _ = try named.program.renderModule()
        var namedEmitter = SwiftEmitter(model: named)
        _ = try namedEmitter.machineMembers()

        let mathematicalSource = authoredSource.replacingOccurrences(of: "seed = #anyOf(0...1)",
            with: "seed = #anyOf(Int.all)")
        try #require(mathematicalSource != authoredSource)
        let mathematicalDeclaration = try #require(Parser.parse(source: mathematicalSource)
            .statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == "DependentInitializationOutputProofModel" })
        let mathematical = try ModelSourceCompiler.parseAndVerify(mathematicalDeclaration)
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
        var mathematicalEmitter = SwiftEmitter(model: mathematical)
        _ = try mathematicalEmitter.machineMembers()

        let assumptionOnlySource = """
        @TLAModel
        struct AssumptionOnly {
            @Assumption var holds: Bool { true }
        }
        """
        let assumptionOnlyDeclaration = try #require(Parser.parse(source: assumptionOnlySource)
            .statements.first?.item.as(StructDeclSyntax.self))
        let assumptionOnly = try ModelSourceCompiler.parseAndVerify(assumptionOnlyDeclaration)
        #expect(assumptionOnly.program.layout.variables.isEmpty)
        #expect(assumptionOnly.program.behavior.initializations.isEmpty)
        var assumptionOnlyEmitter = SwiftEmitter(model: assumptionOnly)
        _ = try assumptionOnlyEmitter.machineMembers()
    }
}
