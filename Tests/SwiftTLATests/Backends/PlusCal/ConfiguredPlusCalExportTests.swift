import SwiftTLACompilerSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

struct ConfiguredPlusCalExportTests {
    @Test("generated PlusCal shares symbolic parameters and exact scenario configuration with TLA")
    func preservesConfiguration() throws {
        var sources = Set<String>()
        for scenario in try ConfiguredCounter.scenarios() {
            let rendered = try renderCorpusValidation(scenario)
            let authored = try rendered.plusCalBundle()
            #expect(authored.cfg == rendered.tlaBundle.cfg)
            #expect(authored.provenance == rendered.tlaBundle.provenance)
            #expect(authored.tla.contains("CONSTANTS limit, stopAtLimit"))
            #expect(authored.tla.contains("ASSUME limit \\in 1..100"))
            #expect(authored.tla.contains("--algorithm Counter"))
            #expect(authored.tla.contains("value < limit"))
            sources.insert(authored.tla)
        }
        #expect(sources.count == 1)
    }

    @Test("authored process-local expressions retain complete types through resolution")
    func retainsResolvedTypes() throws {
        let processModel = AlgorithmProcessModel(typeName: "Int", population: .family(.setLiteral([.int(1)])), fairness: .none,
            components: [
                .local(.init(root: "visited", initialization: .value(.bool(false)), swiftTypeName: "Bool")),
                .step(.init(label: .init(name: "visit"), statements: [.set(target: .root("visited"), value: .bool(true))]))
            ], resolvedElementType: .int)
        let spec = TLASpec(name: "ProcessLocals", variables: [], actions: [], invariants: [], sourceAlgorithms: [
            .init(model: .init(name: "Workers", components: [.process(processModel)]))
        ])
        let program = try Pipeline.typedIR(Pipeline.lower(spec), types: SourceTypeResolver())
        let authored = try #require(program.authoredAlgorithm)
        var pending: [IRExpr] = []
        _ = authored.map { pending.append($0); return $0 }
        #expect(!pending.isEmpty)
        while let expression = pending.popLast() {
            #expect(expression.resultType.resolved)
            #expect(expression.computationType.resolved)
            if case .operatorApplication = expression.operation {
                Issue.record("Authored expressions must contain resolved calls, not unresolved operators")
            }
            pending.append(contentsOf: expression.children)
        }
        let process = try #require(authored.processes.first)
        #expect(program.bindingTypes[process.binder] == .int)
        let local = try #require(process.locals.first)
        #expect(program.variableTypes[local.variable] == .dictionary(.int, .bool))
        guard case .expression(let initializer) = local.initialization else {
            Issue.record("Expected a typed local initializer")
            return
        }
        #expect(initializer.resultType == .bool)
    }

    @Test("configured process visits initialize hidden state for every member and update only the acting member")
    func hiddenVisitedGraph() throws {
        let model = try compiledFixture(RecurringPopulation.self, in: "../../Sources/UpstreamParity/ValidationModels/RecurringPopulation.swift")
        let visited = try #require(model.program.layout.variables.first { $0.formalName == "visited" })
        #expect(visited.isControl && !visited.exposesPublicState)
        #expect(model.program.variableTypes[visited.id] == .dictionary(.int, .bool))

        let token = try #require(TLAStateProjection.Token(validating: "visited"))
        for scenario in try RecurringPopulation.scenarios() {
            let members = scenario.configuration.members
            var machine = try RecurringPopulation.Machine.makeMachine(configuration: scenario.configuration)
            var flags = Dictionary(uniqueKeysWithValues: members.map { (TLAValue.int($0), TLAValue.bool(false)) })
            #expect(try machine.formalProjection(of: machine.snapshot).value(for: token) == .function(flags))
            for member in members.sorted() {
                try machine.send(.toggle(process: member))
                flags[.int(member)] = .bool(true)
                #expect(try machine.formalProjection(of: machine.snapshot).value(for: token) == .function(flags))
            }
        }
    }
}
