import SwiftTLACompilerSupport
import ModelRunSupport
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler
@testable import SwiftTLAModelExpansion

struct ConfiguredProcessExportTests {
    @Test("the TLA+ export keeps symbolic parameters, so every scenario of one model shares one module")
    func preservesConfiguration() throws {
        var sources = Set<String>()
        for scenario in try ConfiguredCounter.scenarios() {
            let module = try renderCorpusValidation(scenario).tlaBundle.tla
            #expect(module.contains("CONSTANTS limit, stopAtLimit"))
            #expect(module.contains("ASSUME limit \\in 1..100"))
            #expect(module.contains("value < limit"))
            sources.insert(module)
        }
        #expect(sources.count == 1)
    }

    @Test("configured process visits initialize state for every member and update only the acting member")
    func visitedGraph() throws {
        let model = try compiledFixture(RecurringPopulation.self, in: "../../Sources/UpstreamParity/ValidationModels/RecurringPopulation.swift")
        let visited = try #require(model.program.layout.variables.first { $0.formalName == "visited" })
        #expect(visited.exposesPublicState)
        #expect(model.program.variableTypes[visited.id] == .dictionary(.int, .bool))

        for scenario in try RecurringPopulation.scenarios() {
            let members = scenario.configuration.members
            var machine = ModelRun(RecurringPopulation(members: members))
            var flags = Dictionary(uniqueKeysWithValues: members.map { (TLAValue.int($0), TLAValue.bool(false)) })
            #expect(machine.formal("visited") == .function(flags))
            for member in members.sorted() {
                try machine.step(.toggle(process: member))
                flags[.int(member)] = .bool(true)
                #expect(machine.formal("visited") == .function(flags))
            }
        }
    }
}
