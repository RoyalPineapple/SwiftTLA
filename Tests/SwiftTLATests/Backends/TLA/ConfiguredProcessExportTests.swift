import SwiftTLACompilerSupport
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
        // The gate's checked model, read without exporting it: the export needs the configured members to split the
        // conditional temporal properties, and the state's shape doesn't.
        let file = testSourceFile("../../Sources/UpstreamParity/ValidationModels/RecurringPopulation.swift")
        let checked = try checkedModel(source: String(contentsOf: file, encoding: .utf8), declaration: "RecurringPopulation")
        let visited = try #require(checked.fields.first { ($0.name.tla ?? $0.name.swift) == "visited" })
        #expect(visited.type == .dictionary(.int, .bool))

        let token = try #require(TLAStateProjection.Token(validating: "visited"))
        for scenario in try RecurringPopulation.scenarios() {
            let members = scenario.configuration.members
            var machine = try RecurringPopulation(configuredWith: scenario.configuration)
            var flags = Dictionary(uniqueKeysWithValues: members.map { (TLAValue.int($0), TLAValue.bool(false)) })
            #expect(try machine.formalProjection(of: machine.snapshot).value(for: token) == .function(flags))
            for member in members.sorted() {
                try machine.step(.toggle(process: member))
                flags[.int(member)] = .bool(true)
                #expect(try machine.formalProjection(of: machine.snapshot).value(for: token) == .function(flags))
            }
        }
    }
}
