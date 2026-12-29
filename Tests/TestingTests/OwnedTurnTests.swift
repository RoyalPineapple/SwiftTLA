@testable import CheckFixtures
import Foundation
@_spi(Checking) @testable import SwiftTLA
import SwiftTLATesting
import Testing

/// The baseline rows of reference/owned.json, observed at the boundary of each committed turn.
struct OwnedTurnTests {
    @Test func aStartCompletesUnderTheLeafsWeakFairness() async throws {
        let report = try await #check(Outer.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 3)
        #expect(report.transitions == 3)
        #expect(report.claims["exact"] == .held)
        #expect(report.claims["finished"] == .reached)
        #expect(report.claims["completion"] == .held)
        #expect(report.claims["resolution"] == .held)
        #expect(report.witnesses["finished"]?.steps.count == 3)
        // The public report names the lifted step. The composer exposes the process owning it.
        #expect(report.fairnessAssumed == ["weak middle.leaf.finish"])
        print("OwnedTurn report \(report)")
    }

    private func assertWaiting(_ leaf: Leaf) {
        #expect(leaf.position == .finish)
    }

    private struct Row: Equatable {
        let operation: String
        let events: [Outer.Output]
        let destination: [Int]
    }

    private func fields(_ value: Outer) -> [Int] {
        [value.middle.leaf.phase, value.middle.code, value.code]
    }

    private func observedEvents(_ value: Outer) throws -> [Outer.Output] {
        try value._said.map { said in try #require(Outer._linkedOutput(said)) }
    }

    private var expected: [[Int]: Row] {
        [
            [0, 0, 0]: Row(operation: "start", events: [], destination: [1, 0, 0]),
            [1, 0, 0]: Row(operation: "middle.leaf.finish", events: [.first, .second], destination: [2, 12, 12]),
            [2, 12, 12]: Row(operation: "reset", events: [], destination: [0, 0, 0])
        ]
    }

    /// The composer drops events leaving the top. Replay the very same generated dispatch on the
    /// stored source to read the batch before it drains. Its complete target must match the graph.
    private func checkDispatch(_ source: Outer, name: String, target: Outer) throws {
        let inputs: [Outer._Input] = [.start, .reset]
        let row = try #require(expected[fields(source)])
        let turns = source._turnList
        #expect(source._said.isEmpty)
        #expect(turns.map { Outer._linkedName($0) } == ["middle_leaf_finish"])
        let marks = try #require(Outer._linkedFairness)
        try #require(marks.count == 1)
        #expect(!marks[0].strong)
        #expect(marks[0].name == "middle.leaf.run")
        for turn in turns { #expect(marks[0].covers?(.turn(turn)) == true) }
        for input in inputs { #expect(marks[0].covers?(.input(input)) == false) }
        typealias Dispatch = (name: String, run: (inout Outer) -> Bool)
        let requests: [Dispatch] = inputs.map { input in
            (Outer._linkedName(input), { (model: inout Outer) in model._apply(input) })
        }
        let processes: [Dispatch] = turns.map { turn in
            (Outer._linkedName(turn), { (model: inout Outer) in model._take(turn) })
        }

        var accepted: [Row] = []
        for (operation, dispatch) in requests + processes {
            var copy = source
            let ran = dispatch(&copy)
            let events = try observedEvents(copy)
            if !ran {
                #expect(copy._linkedKey == source._linkedKey)
                #expect(copy._linkedFormal == source._linkedFormal)
                #expect(events.isEmpty)
                #expect(operation != name)
                continue
            }
            #expect(operation == name)
            let destination = target
            if !events.isEmpty {
                // A second finish must preserve even the batch still waiting for its caller.
                var retry = copy
                let repeated = dispatch(&retry)
                #expect(!repeated)
                #expect(retry._linkedKey == copy._linkedKey)
                #expect(try observedEvents(retry) == events)
            }
            copy._said.removeAll()
            #expect(copy._linkedKey == destination._linkedKey)
            #expect(copy._linkedFormal == destination._linkedFormal)
            let label = operation.replacingOccurrences(of: "_", with: ".")
            accepted.append(Row(operation: label, events: events, destination: fields(destination)))
        }
        #expect(accepted == [row])
    }

    @MainActor
    @Test func liveSinkSeesTheCommittedPairInOrder() throws {
        var events: [Outer.Subject.Output] = []
        var states: [[Int]] = []
        let session = try Outer.Subject.makeMachine().connect { event, model in
            assertWaiting(model.middle.leaf)
            events.append(event)
            states.append(fields(model))
        }
        func refuse(_ action: Outer.Subject.Action) throws {
            let before = session.machine.snapshot
            let count = events.count
            do {
                try session.send(action)
                Issue.record("Accepted a disabled input \(action)")
            } catch GeneratedMachineError.noMatchingSuccessor {
                #expect(session.machine.snapshot == before)
                #expect(events.count == count)
            }
        }
        try refuse(.reset)
        try session.send(.start)
        #expect(events == [.first, .second])
        #expect(states == [[2, 12, 12], [2, 12, 12]])
        try refuse(.start)
        try session.send(.reset)
        #expect(events == [.first, .second])
        #expect(try session.machine.snapshot == Outer.Subject.makeMachine().snapshot)
        print("OwnedTurn live \(events) \(states)")
    }

    @Test func publicMachineGraphKeepsTheTwoCommitsSeparate() throws {
        typealias Machine = Outer.Subject
        let root = try Machine.makeMachine()
        let report = try root.checkReport(properties: [], checkDeadlock: false, maximumStates: 32)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Public machine exploration failed to exhaust: \(report)")
            return
        }
        #expect(graph.initialStates == [root.snapshot])
        #expect(try fields(root._liveState) == [0, 0, 0])
        var seen: Set<[Int]> = []
        for (snapshot, edges) in graph.transitions {
            var source = root
            source.snapshot = snapshot
            let state = try source._liveState
            let triple = fields(state)
            seen.insert(triple)
            let row = try #require(expected[triple])
            assertWaiting(state.middle.leaf)
            let observations = try source.steps()
            try #require(edges.count == 1)
            try #require(observations.count == 1)
            let step = observations[0]
            #expect(edges[0].action == step.action)
            #expect(edges[0].target == step.machine.snapshot)
            let name = try source.formalCall(for: step.action).name
            let delivered = try step.outputs.map { try $0.value(as: Outer.Output.self) }
            let target = try step.machine._liveState
            assertWaiting(target.middle.leaf)
            try checkDispatch(state, name: name, target: target)
            let actual = Row(operation: name.replacingOccurrences(of: "_", with: "."),
                             events: delivered, destination: fields(target))
            print("OwnedTurn machine \(snapshot) \(name) \(step.outputs) \(step.machine.snapshot)")
            #expect(actual == row)
        }
        #expect(seen == Set(expected.keys))
    }
}
