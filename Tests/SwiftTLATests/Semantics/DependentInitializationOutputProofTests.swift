import Foundation
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import SwiftTLACompilerSupport
import SwiftTLAGateCore
import SwiftTLAExport
import SwiftParser
import SwiftSyntax
import Testing

@Suite("Dependent initialization output proof input")
struct DependentInitializationOutputProofTests {
    @Test("Generated initial machines and checked TLA module retain dependent choices")
    func emittedInitialStates() throws {
        let machines = try DependentInitializationOutputProofModel.initialMachines()
        #expect(Set(machines.map { [$0.seed, $0.choice] }) == [[0, 0], [1, 0], [1, 1]])
        for seed in [-1, 0, 1, 2] {
            for choice in [-1, 0, 1, 2] {
                let selected = DependentInitializationOutputProofModel(seed: seed, choice: choice)
                if (seed == 0 && choice == 0) || (seed == 1 && (choice == 0 || choice == 1)) {
                    let start = try DependentInitializationOutputProofModel.makeMachine(selected)
                    #expect(start.seed == seed && start.choice == choice)
                } else {
                    #expect(throws: GeneratedMachineError.invalidInitialState) {
                        try DependentInitializationOutputProofModel.makeMachine(selected)
                    }
                }
            }
        }

        let original = try CheckedTurn(machine: DependentInitializationOutputProofModel.self, in: "DependentInitializationOutputProofFixtures.swift")
        #expect(original.bundle.tla.contains("choice \\in"))

        // Each probe changes how the fixture starts `choice`, so the start can overflow at seed 1.
        let authoredSource = try String(contentsOf: testSourceFile("DependentInitializationOutputProofFixtures.swift"), encoding: .utf8)
        func probe(_ start: String) throws -> (compiled: MacroCompilation, export: ExportedModule) {
            let original = "choice = #anyOf(seed == 0 ? Set<Int>([0]) : Set<Int>([0, 1]))"
            try #require(authoredSource.contains(original))
            let source = authoredSource.replacingOccurrences(of: original, with: start)
            let declaration = try #require(Parser.parse(source: source).statements.compactMap {
                $0.item.as(StructDeclSyntax.self)
            }.first { $0.name.text == "DependentInitializationOutputProofModel" })
            let result = Gate.check(source: source, file: "DependentInitializationOutputProofFixtures.swift")
            try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
            let export = try #require(result.models.first).exportedForComparison()
            let compiled = try ModelSourceCompiler.parseForExpansion(declaration).model
            let assembled = try CheckedTurn(source: source, declaration: "DependentInitializationOutputProofModel",
                file: "DependentInitializationOutputProofFixtures.swift", identity: compiled.program.identity)
            #expect(assembled.bundle.tla == export.tla)
            return (compiled, export)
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
        let fallibleTLA = fallible.export.tla
        let events = try #require(fallibleTLA.split(separator: "\n").first { $0.hasPrefix("__SwiftTLAInitialFailureEvents == ") })
        #expect(events.contains("UNION {") && events.contains("site |-> \(choiceID.ordinal)"))
        #expect(events.contains("name |-> \"seed\", value |-> initial_seed"))
        #expect(events.contains("__SwiftIntCanAdd(initial_seed"))
        let start = try #require(fallibleTLA.components(separatedBy: "\nInit ==").dropFirst().first)
        let guardIndex = try #require(start.range(of: "__SwiftIntCanAdd(seed,"))
        let choiceIndex = try #require(start.range(of: "choice \\in "))
        #expect(guardIndex.lowerBound < choiceIndex.lowerBound)
        #expect(fallible.export.initialProbe() != nil)
        #expect(fallible.export.initialProbe(capturingRecord: true) == nil)
        #expect(!fallibleTLA.contains("__SwiftTLASelectedInitialFailureRecord"))

        for (label, start) in [
            ("plainSet", "choice = #anyOf(Set<Int>([seed, seed + 9_223_372_036_854_775_807]))"),
            ("afterRange", "choice = seed + 9_223_372_036_854_775_807")
        ] {
            let specification = try probe(start)
            let program = specification.compiled.program
            let choice = try #require(program.layout.variables.first { $0.declaration.name == "choice" }).id
            var emitter = SwiftEmitter(model: specification.compiled)
            _ = try emitter.machineMembers()
            let failures = try #require(specification.export.tla.split(separator: "\n").first {
                $0.hasPrefix("__SwiftTLAInitialFailureEvents == ")
            })
            #expect(failures.contains("site |-> \(choice.ordinal)") && failures.contains("__SwiftIntCanAdd(initial_seed"),
                "Fallible Int initialization lost its TLA failure relation: \(label)")
        }
    }

    @Test("Generated Swift initial bindings follow the compiled initialization plan")
    func generatedSwiftInitialBindingsFollowPlan() throws {
        let fixture = testSourceFile("DependentInitializationOutputProofFixtures.swift")
        let source = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(source.statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == "DependentInitializationOutputProofModel" })
        _ = try ModelSourceCompiler.parseForExpansion(declaration).model

        let authoredSource = try String(contentsOf: fixture, encoding: .utf8)
        let namedSource = authoredSource
            .replacingOccurrences(of: "private(set) var seed: Int",
                with: "enum Seed: Int, CaseIterable { case zero = 0, one = 1 }\n    private(set) var seed: Seed")
            .replacingOccurrences(of: "seed = #anyOf(0...1)", with: "seed = #anyOf(Set<Seed>([.zero, .one]))")
            .replacingOccurrences(of: "seed == 0 ?", with: "seed == Seed.zero ?")
        try #require(namedSource.contains("#anyOf(Set<Seed>") && namedSource.contains("seed == Seed.zero ?"))
        let namedDeclaration = try #require(Parser.parse(source: namedSource).statements.compactMap {
            $0.item.as(StructDeclSyntax.self)
        }.first { $0.name.text == "DependentInitializationOutputProofModel" })
        let named = try ModelSourceCompiler.parseForExpansion(namedDeclaration).model
        let namedSeed = try #require(named.program.layout.variables.first {
            $0.declaration.name == "seed"
        })
        #expect(named.program.variableTypes[namedSeed.id] == .named("Seed"))
        let checked = Gate.check(source: namedSource, file: fixture.path)
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        let namedExport = try #require(checked.models.first).exported()
        #expect(namedExport.tla.contains("seed \\in {"))
        var namedEmitter = SwiftEmitter(model: named)
        _ = try namedEmitter.machineMembers()

        let mathematicalSource = authoredSource.replacingOccurrences(of: "seed = #anyOf(0...1)",
            with: "seed = #anyOf(Int.all)")
        try #require(mathematicalSource != authoredSource)
        let mathematicalDeclaration = try #require(Parser.parse(source: mathematicalSource)
            .statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == "DependentInitializationOutputProofModel" })
        let mathematical = try ModelSourceCompiler.parseForExpansion(mathematicalDeclaration).model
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
        let unbounded = Gate.check(source: mathematicalSource, file: fixture.path)
        try #require(unbounded.diagnostics.isEmpty, "\(unbounded.diagnostics)")
        let mathematicalExport = try #require(unbounded.models.first).exported()
        #expect(mathematicalExport.tla.contains("seed \\in Int"))
        #expect(mathematicalExport.configuration.contains("unbounded"))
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
        let assumptionOnly = try ModelSourceCompiler.parseForExpansion(assumptionOnlyDeclaration).model
        #expect(assumptionOnly.program.layout.variables.isEmpty)
        #expect(assumptionOnly.program.behavior.initializations.isEmpty)
        var assumptionOnlyEmitter = SwiftEmitter(model: assumptionOnly)
        _ = try assumptionOnlyEmitter.machineMembers()
    }
}
