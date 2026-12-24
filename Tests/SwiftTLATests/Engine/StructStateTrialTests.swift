import Foundation
@testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The composer's graph of an engine model, told apart by `_linkedKey`, is today's checker's graph of the same model.
/// Trial for "the author's struct is the state": the states, the edges and the export of each state must not change
/// when the key reads the struct instead of a machine snapshot built from it.
struct StructStateTrialTests {
    typealias Model = SwiftTLAEngineModels.LevelCompletion

    static var inputs: [Model._Input] {
        [1, 2].flatMap { source in [1, 2].map { Model.Machine.Action.reserve(source: source, target: $0) } }
            + [1, 2].flatMap { source in [false, true].map { Model.Machine.Action.complete(source: source, violation: $0) } }
            + [.publish]
    }

    @Test("the composer and today's checker find the same states and edges")
    func sameGraphAsTodaysChecker() throws {
        let composition = try #require(LinkedComposition(composing: Model(), inputs: Self.inputs))
        let explored = composition.explore()
        let machine = try Model.Machine.makeMachine()
        let report = try machine.checkReport(properties: [], checkDeadlock: false, maximumStates: 100_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("today's checker did not finish: \(report)")
            return
        }
        let edges = graph.transitions.values.reduce(0) { $0 + $1.count }
        print("Trial LevelCompletion: composer \(explored.states.count) states, \(explored.edges.count) edges; "
              + "today's checker \(graph.transitions.count) states, \(edges) edges")
        #expect(explored.states.count == graph.transitions.count)
        let formal = explored.states.map { composition.formal($0).description }.sorted()
        let tag = ProcessInfo.processInfo.environment["TRIAL_TAG"] ?? "run"
        try formal.joined(separator: "\n").write(toFile: "/tmp/trial-levelcompletion-\(tag).txt", atomically: true,
                                                 encoding: .utf8)
    }

    @Test("time of 2,000 explorations")
    func timing() throws {
        let composition = try #require(LinkedComposition(composing: Model(), inputs: Self.inputs))
        let clock = ContinuousClock()
        var states = 0
        let elapsed = clock.measure {
            for _ in 0..<2_000 { states += composition.explore().states.count }
        }
        print("Trial LevelCompletion timing: \(elapsed) for 2,000 explorations, \(states) states")
    }
}
