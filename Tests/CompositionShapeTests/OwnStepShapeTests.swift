@_spi(Checking) @testable import SwiftTLA
import Testing

/// A holder's own process whose `@Step` calls an `@Owned` member runs that step in place on the whole struct. The
/// composer over the one model protocol must give TLC's graph of the holder's export (OwnStepShapes.swift).
@Suite("A holder's own step that calls an owned member gives TLC's graph")
struct OwnStepShapeTests {
    static let shapes: [ComposedCase] = [
        .init("OS_Desk") { (OS_Desk(), []) }, .init("OS_Porter") { (OS_Porter(), []) }, .init("OS_Hall") { (OS_Hall(), []) },
        .init("OwnTick") { (OwnTick(), [OwnTick.Subject.Action.press]) },
        .init("OwnTickW") { (OwnTickW(), [OwnTickW.Subject.Action.press]) },
        .init("OwnSpin") { (OwnSpin(), [OwnSpin.Subject.Action.press]) },
        .init("OwnSay") { (OwnSay(), [OwnSay.Subject.Action.press]) },
    ]

    static let checked: [CompiledShape] = [
        .init(OS_Desk.Subject.self, "OS_Desk"),
        .init(OS_Porter.Subject.self, "OS_Porter"),
        .init(OS_Hall.Subject.self, "OS_Hall"),
        .init(OwnTick.Subject.self, "OwnTick"), .init(OwnTickW.Subject.self, "OwnTickW"),
        .init(OwnSpin.Subject.self, "OwnSpin"), .init(OwnSay.Subject.self, "OwnSay"),
    ]

    static func held(_ name: String) throws -> ShapeGraph {
        let file = ShapeFiles.tests.deletingLastPathComponent().appendingPathComponent("Fixtures/OwnStepShapes/\(name).graph")
        return try ShapeGraph(held: Set(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)))
    }

    @Test("#check gives TLC's graph", arguments: checked)
    func checkedGraphIsTLCs(_ shape: CompiledShape) throws {
        let expected = try Self.held(shape.name)
        let found = try shape.graph(nil)
        #expect(found.isIsomorphic(to: expected), """
            \(shape.name): Swift \(found.states.count) states, \(found.edgeCount) edges; \
            TLC \(expected.states.count) states, \(expected.edgeCount) edges
            """)
    }

    @Test("The composer gives TLC's graph", arguments: shapes)
    func composedGraphIsTLCs(_ shape: ComposedCase) throws {
        let expected = try Self.held(shape.name)
        let found = try shape.graph().get()
        #expect(found.isIsomorphic(to: expected), """
            \(shape.name): Swift \(found.states.count) states, \(found.edgeCount) edges; \
            TLC \(expected.states.count) states, \(expected.edgeCount) edges
            """)
    }

    @Test("The checker distinguishes a finished process from a blocked step")
    func checkerGraphIsTLCs() throws {
        func compare<Spec: SystemSpecification>(_ name: String, _: Spec.Type, deadlock: Bool) throws
        where Spec.Model: _LinkedComposable, Spec.Configuration == EmptyModelConfiguration {
            let start = try #require(try SystemMachine<Spec>.initialMachines().first)
            let root = try start._systemModel()
            let composition = try #require(LinkedComposition(composing: root, inputs: []))
            let linked = try composition.explore(maximumStates: 100)
            let expected = try Self.held(name)
            let observed = linked.observed(in: composition)
            #expect(observed.isIsomorphic(to: expected))
            #expect(linked.index.count == linked.states.count)
            let sources = Set(linked.edges.map(\.from))
            let terminals = linked.states.indices.filter { !sources.contains($0) }
            try #require(terminals.count == 1)
            let model = try #require(linked.states[terminals[0]].values.first?.base as? LinkedKeyed<Spec.Model>)
            let finished = model.value._finished
            #expect(finished == !deadlock)
            let report = try start.checkReport(properties: Set(Spec.Property.allCases), checkDeadlock: true, maximumStates: 100)
            #expect(report.deadlockResult?.observed == (deadlock ? .violated : .satisfied))
            if deadlock {
                guard case .counterexample(let violation) = report.outcome else {
                    Issue.record("Expected a concrete blocked process")
                    return
                }
                #expect(violation.violations == [.deadlock])
                #expect(violation.trace.count == 3)
                let arrival = try #require(violation.trace.last)
                let last = ShapeGraph.observe(swift: try start.formalProjection(of: arrival.state))
                #expect(last == observed.states[terminals[0]])
            } else {
                guard case .exhausted(let graph) = report.outcome else {
                    Issue.record("Expected a completed process")
                    return
                }
                #expect(graph.safetyViolations.isEmpty)
                #expect(graph.stateCount == 4)
            }
        }
        try compare("OS_Desk", OS_Desk._SwiftTLASystem.self, deadlock: false)
        try compare("OS_Hall", OS_Hall._SwiftTLASystem.self, deadlock: true)
    }

    @Test func nestedWriteThenSilentTurnThenOutputOnly() throws {
        var holder = ShelfSignal()
        let turn = try #require(holder._turnList.first)
        let changed = holder._take(turn)
        #expect(changed)
        #expect(holder.shelf.lamp.on)
        #expect(holder._said.isEmpty)
        let still = holder._take(turn)
        #expect(!still)
        let listening = holder._apply(.listen)
        try #require(listening)
        let before = holder.structuralIdentity
        let emitted = holder._take(turn)
        #expect(emitted)
        #expect(holder._said == [.lit])
        holder._said = []
        #expect(holder.structuralIdentity == before)
    }

    @Test("A looping step changes just an owned member once, then stutters")
    func memberOnlyWrite() throws {
        var holder = OS_Once()
        let turn = try #require(holder._turnList.first)
        let changed = holder._take(turn)
        #expect(changed)
        #expect(holder.lamp.on)
        let still = holder._take(turn)
        #expect(!still)
        #expect(holder.lamp.on)
    }

    @Test("The check and the actor see the same member-only write and suppress the following stutter")
    func memberOnlySuccessor() throws {
        var root = try #require(try OS_Once.Subject.initialMachines().first)
        let inPlace = try root._liveTakeInPlace(1)
        #expect(inPlace == nil)
        let checked = try root.successors()
        let live = try root._liveInsideOutcomes(1)
        try #require(checked.count == 1 && live.count == 1)
        let moved = checked[0].machine
        #expect(try moved._systemModel().lamp.on)
        #expect(moved.snapshot == live[0].machine.snapshot)
        // Raw readiness includes the enabled silent binding even after the visible write.
        #expect(try !root.isIdle)
        #expect(try !moved.isIdle)
        #expect(try moved.successors().isEmpty)
        #expect(try moved._liveInsideOutcomes(1).isEmpty)
    }

    @Test("One fair turn enumerates both accepted picks and forwards exactly one output per pick")
    func ownedChoices() throws {
        let start = try #require(try PickingOwner.Subject.initialMachines().first)
        let moves = try start.successors()
        try #require(moves.count == 2)
        let fair = try start.fairnessConditions()
        for move in moves {
            #expect(fair.contains { $0.matches(move.action) })
            #expect(try move.machine.successors().isEmpty)
        }
        let outcomes = try start._liveInsideOutcomes(1)
        try #require(outcomes.count == 2)
        var values: Set<Int> = []
        for outcome in outcomes {
            let model = try outcome.machine._systemModel()
            let value = model.die.value
            values.insert(value)
            let output = try #require(outcome.requests.first)
            #expect(outcome.requests.count == 1)
            #expect(try PickingOwner.Subject._liveOutput(output) == .rolled(value: value))
        }
        #expect(values == [1, 3])
        #expect(Set(moves.map { $0.machine.snapshot }) == Set(outcomes.map { $0.machine.snapshot }))
    }

    @Test("The enclosing holder takes its child's output in the same fair turn")
    func nestedChoices() throws {
        let start = try #require(try PickingObserver.Subject.initialMachines().first)
        let moves = try start.successors()
        let fair = try start.fairnessConditions()
        try #require(moves.count == 2)
        var heard: Set<Int> = []
        for move in moves {
            let model = try move.machine._systemModel()
            #expect(model.heard == model.owner.die.value)
            #expect(fair.contains { $0.matches(move.action) })
            heard.insert(model.heard)
        }
        #expect(heard == [1, 3])
    }
}
