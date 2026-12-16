import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("An inferred set retains its element type in either branch of an initial domain")
struct StructConditionalDomainTests {
    @Test("The selected set supplies every possible configured starting function")
    func conditionalDictionaryRange() throws {
        typealias Model = ConditionalPhaseDomain
        typealias Phase = Model.Phase

        let restricted = Model.Configuration(restricted: true)
        let restrictedStarts = try Model.Machine.initialMachines(configuration: restricted)
        #expect(restrictedStarts.map { $0.state.phases } == [[1: .idle, 2: .idle]])
        #expect(restrictedStarts.map { $0.state.processes } == [[1, 2]])

        let open = Model.Configuration(restricted: false)
        let openStarts = try Model.Machine.initialMachines(configuration: open)
        let expected: Set<[Int: Phase]> = [
            [1: .idle, 2: .idle], [1: .idle, 2: .active],
            [1: .active, 2: .idle], [1: .active, 2: .active],
        ]
        #expect(Set(openStarts.map { $0.state.phases }) == expected)

        let model = try compiledFixture(Model.self, in: "StructConditionalDomainFixtures.swift")
        let scenario = Model.Machine.ValidationScenario.run("Open", configuration: open, checking: [])
        let source = try model.render(validation: scenario).tlaBundle.root.tla
        #expect(source.contains("IF restricted THEN"))
    }
}
