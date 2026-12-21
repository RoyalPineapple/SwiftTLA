import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import Testing
@testable import SwiftTLA
@testable import UpstreamParity

struct SymmetryParserFidelityTests {
    @Test("Configured symmetry retains the parameter through native compilation and TLA export")
    func parameterBoundSymmetry() throws {
        let file = "SymmetryParserFidelityFixtures.swift"
        let source = try String(contentsOf: testSourceFile(file), encoding: .utf8)
        let model = try checkedModel(source: source, declaration: "GeneratedParameterSymmetryModel")
        let domain = try #require(model.symmetries.first?.domains.first)
        guard case .setting(let id) = domain.kind else {
            Issue.record("The permutation must refer to the supplied setting")
            return
        }
        #expect(model.settings[id.index].name.swift == "members")
        let scenarios = try GeneratedParameterSymmetryModel.scenarios()
        try #require(scenarios.count == 2)
        let groups = try #require(TLAName("membersSymmetry"))
        let exported = try scenarios.map { scenario in
            let settings = try #require(try scenario.externalRunParameters())
            let module = try model.configured(with: settings).exported()
            #expect(throws: ExportedConfiguration.SelectionError.primitiveSymmetry(groups)) {
                try checkedScenario(scenario, in: file)
            }
            return module
        }
        #expect(exported[0].tla == exported[1].tla)
        #expect(exported[0].tla.contains("membersSymmetry == Permutations(members)"))
        #expect(exported.allSatisfy { !$0.configuration.contains("SYMMETRY") })
        #expect(exported[0].configuration.contains("CONSTANT members = {1, 2}"))
        #expect(exported[1].configuration.contains("CONSTANT members = {3, 4}"))
    }
}
