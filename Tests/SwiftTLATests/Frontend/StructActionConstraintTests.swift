import Testing
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLACompiler

struct StructActionConstraintTests {
    @Test("The before and after states filter checking edges while public send can still execute them")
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

        let bundle = try CheckedTurn(machine: Model.Machine.self, in: "StructActionConstraintFixtures.swift").bundle
        #expect(bundle.tla.contains("permits == LET advanced == count' = count + 1 IN advanced /\\ flipped /= flipped' /\\ count' < 2"))
        #expect(bundle.cfg.contains("ACTION_CONSTRAINT permits"))
    }

    @Test("Several action constraints all limit the search, and the report names each by its method or @TLAName")
    func namesEachConstraint() throws {
        typealias Model = TwoActionConstraints
        #expect(Model.Machine.actionConstraintNames == ["belowThree", "Steady"])
        #expect(Model.Machine.stateConstraintNames == ["belowFour"])
        let initial = try Model.Machine.makeMachine()
        let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 8,
            checking: .init(properties: [], checkDeadlock: false))
        // `belowThree` stops the step to three; `Steady` stops the jump by two.
        #expect(Set(graph.transitions.keys.map(\.state.count)) == [0, 1, 2])
        #expect(Set(graph.transitions.values.flatMap { $0 }.map(\.action)) == [.step])

        var application = initial
        try application.send(.jump)
        try application.send(.step)
        #expect(application.state.count == 3)

        let report = try CheckRequest<Model.Machine>("all", checking: [], deadlock: nil)
            .checkReport(maximumStates: 8)
        #expect(report.coverage.context.actionConstraintNames == ["belowThree", "Steady"])
        #expect(report.description.contains("action constraint belowThree, Steady"))
        #expect(report.description.contains("state constraint belowFour"))
    }

    @Test("An action constraint has one form: a nonmutating method that takes the state after the step", arguments: [
        (#"@ActionConstraint(on: \Self.count) func allows(_ before: Int, _ after: Int) -> Bool { true }"#,
         "func allowed(next: Self) -> Bool"),
        (#"@ActionConstraint func allows(after: Self) -> Bool { true }"#, "func allowed(next: Self) -> Bool"),
        (#"@ActionConstraint func allows(next: Int) -> Bool { true }"#, "func allowed(next: Self) -> Bool"),
        (#"@ActionConstraint func allows(next: Self) throws -> Bool { true }"#, "func allowed(next: Self) -> Bool"),
        (#"@ActionConstraint mutating func allows(next: Self) -> Bool { true }"#, "func allowed(next: Self) -> Bool"),
        (#"@ActionConstraint var allows: Bool { true }"#, "func allowed(next: Self) -> Bool"),
        (#"@ActionConstraint func allows(next: Self) -> Bool { next.count > 0 && next.doubled > 0 }"#,
         "only through its stored properties, as `next.name`")
    ])
    func rejectsUnsupportedDeclaration(_ member: String, _ diagnostic: String) {
        let source = """
        @TLAModel struct InvalidTransitionConstraint {
            var count = 0
            var doubled: Int { count * 2 }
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
