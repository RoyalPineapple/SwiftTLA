@_spi(Checking) @testable import SwiftTLA
import Testing

/// A holder's own process whose `@Step` calls an `@Owned` member runs that step in place on the whole struct. The
/// checker must give TLC's graph of the holder's export (OwnStepShapes.swift).
@Suite("A holder's own step that calls an owned member gives TLC's graph")
struct OwnStepShapeTests {
    static let checked: [CompiledShape] = [
        .init(_CheckedSubject<OS_Desk>.self, "OS_Desk"),
        .init(_CheckedSubject<OS_Porter>.self, "OS_Porter"),
        .init(_CheckedSubject<OS_Hall>.self, "OS_Hall"),
        .init(_CheckedSubject<OwnTick>.self, "OwnTick"), .init(_CheckedSubject<OwnTickW>.self, "OwnTickW"),
        .init(_CheckedSubject<OwnSpin>.self, "OwnSpin"), .init(_CheckedSubject<OwnSay>.self, "OwnSay"),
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

    @Test("A press can violate pressAfterWalk on the first step")
    func earlyPress() throws {
        var machine = try _CheckedSubject<OwnTickW>(configuredWith: .init())
        #expect(try machine._liveState.pressAfterWalk)
        try machine.step(.press)
        let model = try machine._liveState
        #expect(model.pressed && model.w.s == 0 && !model.ticked)
        #expect(!model.pressAfterWalk)
    }

    @Test("The checker distinguishes a finished process from a blocked step")
    func checkerGraphIsTLCs() throws {
        func compare<Spec: SystemSpecification>(_ name: String, _: Spec.Type, deadlock: Bool) throws
        where Spec.Model: _LinkedComposable, Spec.Configuration == EmptyModelConfiguration {
            let start = try #require(try SystemSnapshot<Spec>.initialMachines().first)
            let graph = try ReachabilityGraph(initialMachines: [start], maximumStates: 100)
            let terminals = graph.states.filter { graph.actions(leaving: $0).isEmpty }
            try #require(terminals.count == 1)
            let terminal = terminals[0]
            #expect(try terminal._systemModel()._finished == !deadlock)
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
                #expect(arrival.state == terminal.snapshot)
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
        let root = try #require(try _CheckedSubject<OS_Once>.initialMachines().first)
        let checked = try root.successors()
        try #require(checked.count == 1)
        let moved = checked[0].machine
        #expect(try moved._systemModel().lamp.on)
        var live = 0
        try root.visitSite(1, on: root.row, for: nil, services: nil) { event in
            guard case .step(let step) = event, step.visible else { return true }
            live += 1
            #expect(moved.snapshot == step.successor.snapshot)
            return true
        }
        #expect(live == 1)
        // Raw readiness includes the enabled silent binding even after the visible write.
        #expect(try !root.isIdle)
        #expect(try !moved.isIdle)
        #expect(try moved.successors().isEmpty)
        var stutters = 0
        try moved.visitSite(1, on: moved.row, for: nil, services: nil) { event in
            if case .step(let step) = event, step.visible { stutters += 1 }
            return true
        }
        #expect(stutters == 0)
    }

    @Test("One fair turn enumerates both accepted picks and forwards exactly one output per pick")
    func ownedChoices() throws {
        let start = try #require(try _CheckedSubject<PickingOwner>.initialMachines().first)
        let moves = try start.successors()
        try #require(moves.count == 2)
        let fair = try start.fairnessConditions()
        for move in moves {
            #expect(fair.contains { $0.matches(move.action) })
            #expect(try move.machine.successors().isEmpty)
        }
        var count = 0
        var values: Set<Int> = []
        try start.visitSite(1, on: start.row, for: nil, services: nil) { event in
            guard case .step(let step) = event, step.visible else { return true }
            count += 1
            #expect(moves.contains { $0.machine.snapshot == step.successor.snapshot })
            let value = try step.successor._systemModel().die.value
            values.insert(value)
            let output = try #require(step.outputs.first)
            #expect(step.outputs.count == 1)
            #expect(try _CheckedSubject<PickingOwner>._liveOutput(output) == .rolled(value: value))
            return true
        }
        #expect(count == 2)
        #expect(values == [1, 3])
    }

    @Test("The enclosing holder takes its child's output in the same fair turn")
    func nestedChoices() throws {
        let start = try #require(try _CheckedSubject<PickingObserver>.initialMachines().first)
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
