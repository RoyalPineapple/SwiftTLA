import Testing
@testable import SwiftTLA

struct ScenarioSymmetrySelectionTests {
    private func symmetry<Scenario: ModelValidationScenario>(generic scenario: Scenario) -> String? {
        scenario.selectedSymmetry
    }

    @Test("A scenario reports a symmetry only when its run selects one")
    func reportsSelectedSymmetry() throws {
        typealias Run = IndependentSymmetryCounter.Machine.ValidationScenario
        let configuration = try IndependentSymmetryCounter.Configuration(clients: [1, 2], keys: ["a", "b"])
        let reduced = Run.run("reduced", configuration: configuration, checking: [], symmetry: .individual)
        let complete = Run.run("complete", configuration: configuration, checking: [])
        #expect(reduced.selectedSymmetry == "Symmindividual")
        #expect(symmetry(generic: reduced) == "Symmindividual")
        #expect(complete.selectedSymmetry == nil)
        #expect(symmetry(generic: complete) == nil)

        let undeclared = ViewLassoCounter.Machine.ValidationScenario.run("complete", checking: [], deadlock: nil)
        #expect(undeclared.selectedSymmetry == nil)
        #expect(symmetry(generic: undeclared) == nil)
    }
}
