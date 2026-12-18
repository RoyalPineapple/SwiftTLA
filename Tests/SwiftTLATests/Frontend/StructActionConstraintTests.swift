import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct StructActionConstraintTests {
    @Test("The projected before and after values filter checking edges while public send can still execute them")
    func filtersOnlyChecking() throws {
        typealias Model = StructTransitionCounter
        let initial = try Model.Machine.makeMachine()
        var application = initial
        try application.send(.advance)
        try application.send(.stay)
        try application.send(.advance)
        #expect(application.state == .init(count: 2, flipped: false))

        let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 4,
            checking: .init(properties: [], checkDeadlock: true))
        #expect(Set(graph.transitions.keys.map(\.state.count)) == [0, 1])
        #expect(graph.transitions.values.flatMap { $0 }.map(\.action) == [.advance])
        #expect(graph.deadlockedStates.isEmpty)

        let bundle = try compiledFixture(Model.self, in: "StructActionConstraintFixtures.swift").render().tlaBundle
        #expect(bundle.tla.contains("ActionConstraint =="))
        #expect(bundle.cfg.contains("ACTION_CONSTRAINT ActionConstraint"))
    }

    @Test("Action constraints reject foreign projections and mismatched parameters", arguments: [
        (#"@ActionConstraint(on: \Foreign.count) func allows(_ before: Int, _ after: Int) -> Bool { true }"#,
         "Use a key path to a model property"),
        (#"@ActionConstraint(on: \Self.count) func allows(_ before: Bool, _ after: Bool) -> Bool { true }"#,
         "must have the projected property's type"),
        (#"@ActionConstraint(on: \Self.count) var allows: Bool { true }"#,
         "method with before and after parameters")
    ])
    func rejectsUnsupportedDeclaration(_ member: String, _ diagnostic: String) {
        let source = """
        @TLAModel struct InvalidTransitionConstraint {
            var count = 0
            @TLAName("Advance") @Action mutating func advance() { count += 1 }
            \(member)
        }
        """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "InvalidTransitionConstraint")
            Issue.record("Expected the invalid action constraint to fail")
        } catch {
            #expect(String(describing: error).contains(diagnostic))
        }
    }
}
