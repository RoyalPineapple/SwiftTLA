@testable import SwiftTLACompiler
import Testing
@testable import SwiftTLA
import SwiftTLAMacros

@Suite(.serialized)
struct SymmetryParserFidelityTests {
    @Test("Configured symmetry retains the parameter through native compilation and TLA export")
    func parameterBoundSymmetry() throws {
        let specification = try syntaxSource(GeneratedParameterSymmetryModel.self, in: "SymmetryParserFidelityTests.swift")
        let parameter = try #require(specification.parameters.first)
        #expect(specification.symmetrySets.map(\.domain) == [.parameter(parameter.reference)])

        let scenarios = try GeneratedParameterSymmetryModel.scenarios()
        #expect(scenarios.count == 2)
        let exported = try scenarios.map {
            try compiledFixture(GeneratedParameterSymmetryModel.self, in: "SymmetryParserFidelityTests.swift").render(configuration: $0.configuration).tlaBundle
        }
        #expect(exported[0].tla == exported[1].tla)
        #expect(exported[0].tla.contains("SymmmembersSymmetry == Permutations(members)"))
        #expect(exported.allSatisfy { !$0.cfg.contains("SYMMETRY") })
        #expect(exported[0].cfg.contains("CONSTANT members = {1, 2}"))
        #expect(exported[1].cfg.contains("CONSTANT members = {3, 4}"))
        for scenario in scenarios {
            let source = try compiledFixture(GeneratedParameterSymmetryModel.self, in: "SymmetryParserFidelityTests.swift")
            #expect(throws: CompilationDiagnostic.self) { try source.render(validation: scenario) }
            let unreduced = try source.render(configuration: scenario.configuration)
            #expect(unreduced.tlaBundle.tla.contains("SymmmembersSymmetry == Permutations(members)"))
        }
    }
}

/// A symmetry over a configured set: the export names it, and a scenario may select it.
@TLAName("GeneratedParameterSymmetry") @TLAModel
struct GeneratedParameterSymmetryModel {
    let members: Set<Int>

    private(set) var value: Int = 0

    @Action mutating func stay() throws { try #when(true) }

    @Symmetry var membersSymmetry: Set<Int> { members }

    @TLAName("TypeOK") @Invariant var typeOK: Bool { value >= 0 }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [
            .run("first", configuration: .init(members: [1, 2]), checking: [.TypeOK], symmetry: .membersSymmetry),
            .run("second", configuration: .init(members: [3, 4]), checking: [.TypeOK], symmetry: .membersSymmetry)
        ]
    }
}
