import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// The model of effect delivery keeps its invariants in every reachable state.
struct EffectDeliveryModelTests {
    @Test("Every reachable control state keeps the model's invariants",
        arguments: zip([1, 1, 2, 2, 3], [0, 1, 1, 2, 2]))
    func everyReachableControlStateKeepsTheInvariants(maximumRequests: Int, maximumNesting: Int) throws {
        let machine = try EffectDelivery.Machine.makeMachine(
            configuration: .init(maximumRequests: maximumRequests, maximumNesting: maximumNesting))
        let report = try machine.checkReport(
            properties: Set(EffectDelivery.Machine.Property.allCases), checkDeadlock: false, maximumStates: 1_000_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish without a finding:\n\(report)")
            return
        }
        let states = graph.transitions.keys.map(\.state)
        // Every way a send ends and every phase is reachable: the model is not vacuous.
        #expect(Set(states.map(\.outcome)) == Set(EffectDelivery.Outcome.allCases))
        #expect(Set(states.map(\.phase)) == Set(EffectDelivery.Phase.allCases))
        // Every action is taken somewhere: no step of the model is dead.
        let taken = Set(graph.transitions.values.flatMap { edges in edges.map { $0.action } })
        #expect(taken == Set(EffectDelivery.Machine.Action.allCases))
        // A step issues up to the bound, and a rejected step may have issued requests that nobody receives.
        #expect(Set(states.filter { $0.outcome == .delivered }.map(\.lastDelivered)) == Set(0...maximumRequests))
        #expect(Set(states.filter { $0.outcome == .rejected }.map(\.lastIssued)) == Set(0...maximumRequests))
        // Sends nest up to the bound, and a send waits in its step as well as in its delivery.
        #expect(Set(states.map(\.outerIssued.count)) == Set(0...maximumNesting))
        let waiting = states.filter { !$0.outerDelivered.isEmpty }
        #expect(waiting.contains { $0.outerDelivered.contains(0) } == (maximumNesting > 0))
        #expect(waiting.contains { $0.outerDelivered.contains { $0 > 0 } } == (maximumNesting > 0))
        // A waiting send keeps its own order: it never delivered more than it issued.
        #expect(waiting.allSatisfy { state in zip(state.outerDelivered, state.outerIssued).allSatisfy { $0 <= $1 } })
        print("EffectDelivery: \(maximumRequests) requests, nesting \(maximumNesting), \(graph.transitions.count) states")
    }

    /// Sends the steps to a fresh control machine: at most two requests a step, one nested send.
    private func replay(_ steps: [EffectDelivery.Action]) throws -> EffectDelivery.State {
        var machine = try EffectDelivery.Machine.makeMachine(configuration: .init(maximumRequests: 2, maximumNesting: 1))
        for step in steps { try machine.send(step) }
        return machine.state
    }

    // The sequences below are the steps `TransitionEffectSession.send` sends, written out by reading
    // TransitionEffects.swift. `ReentrantEffectSendTests` runs the session itself through the nested orders.
    @Test("The steps the session sends for a send that returns are a behaviour of the model")
    func returningSendsAreBehaviours() throws {
        let silent = try replay([.begin, .commit, .finish])
        #expect(silent.phase == .idle && silent.outcome == .delivered && silent.lastIssued == 0)

        let two = try replay([.begin, .issue, .issue, .commit, .deliver, .deliver, .finish])
        #expect(two.phase == .idle && two.outcome == .delivered && two.lastIssued == 2 && two.lastDelivered == 2)

        // A second send starts from idle with fresh counters.
        let again = try replay([.begin, .issue, .commit, .deliver, .finish, .begin, .commit, .finish])
        #expect(again.phase == .idle && again.lastIssued == 0)

        // A receiver sends again inside the first of two deliveries. The outer send then goes on.
        let nested = try replay([.begin, .issue, .issue, .commit, .deliver,
            .begin, .issue, .commit, .deliver, .finish])
        #expect(nested.phase == .delivering && nested.issued == 2 && nested.delivered == 1 && nested.lastIssued == 1)
        let resumed = try replay([.begin, .issue, .issue, .commit, .deliver,
            .begin, .issue, .commit, .deliver, .finish, .deliver, .finish])
        #expect(resumed.phase == .idle && resumed.lastIssued == 2 && resumed.lastDelivered == 2)

        // A step sends again before it returns. The outer step then goes on to its own commit.
        let inStep = try replay([.begin, .begin, .commit, .finish])
        #expect(inStep.phase == .stepping && inStep.outerIssued.isEmpty)
        #expect(try replay([.begin, .begin, .commit, .finish, .issue, .commit, .deliver, .finish]).phase == .idle)
    }

    @Test("The steps the session sends for a send that throws are a behaviour of the model")
    func throwingSendsAreBehaviours() throws {
        let rejected = try replay([.begin, .rejectStep])
        #expect(rejected.phase == .idle && rejected.outcome == .rejected && rejected.lastDelivered == 0)
        // A send after a rejected one is an ordinary send.
        #expect(try replay([.begin, .rejectStep, .begin, .issue, .commit, .deliver, .finish]).outcome == .delivered)

        // A nested send is rejected inside a delivery. The outer send delivers the rest.
        let nested = try replay([.begin, .issue, .issue, .commit, .deliver, .begin, .rejectStep])
        #expect(nested.phase == .delivering && nested.issued == 2 && nested.delivered == 1 && nested.outcome == .rejected)
        #expect(try replay([.begin, .issue, .issue, .commit, .deliver, .begin, .rejectStep, .deliver, .finish])
            .outcome == .delivered)

        // No receiver, or no session: the send is refused and nothing changes.
        #expect(try replay([.refuse]).outcome == .cancelled)
        // A session closed inside a delivery refuses a nested send; the send in flight keeps its counters and ends.
        let closedInFlight = try replay([.begin, .issue, .issue, .commit, .deliver, .refuse])
        #expect(closedInFlight.outcome == .cancelled)
        #expect(closedInFlight.issued == 2)
        #expect(closedInFlight.delivered == 1)
        #expect(try replay([.begin, .issue, .issue, .commit, .deliver, .refuse, .deliver, .finish]).outcome == .delivered)
        let released = try replay([.begin, .commit, .finish, .release, .refuse])
        #expect(released.phase == .released && released.outcome == .cancelled)
    }

    @Test("A step out of order is refused")
    func stepsOutOfOrderAreRefused() throws {
        // Nothing is delivered before the commit.
        #expect(throws: (any Error).self) { _ = try replay([.begin, .issue, .deliver]) }
        // A rejected step delivers nothing and commits nothing.
        #expect(throws: (any Error).self) { _ = try replay([.begin, .issue, .rejectStep, .deliver]) }
        #expect(throws: (any Error).self) { _ = try replay([.begin, .issue, .rejectStep, .commit]) }
        // A send does not return while a request is undelivered, and delivers no request twice.
        #expect(throws: (any Error).self) { _ = try replay([.begin, .issue, .issue, .commit, .deliver, .finish]) }
        #expect(throws: (any Error).self) { _ = try replay([.begin, .issue, .commit, .deliver, .deliver]) }
        // A step is not rejected after its commit, and issues nothing after it.
        #expect(throws: (any Error).self) { _ = try replay([.begin, .commit, .rejectStep]) }
        #expect(throws: (any Error).self) { _ = try replay([.begin, .commit, .issue]) }
        // No send starts between a commit and the first delivery: no user code runs there.
        #expect(throws: (any Error).self) { _ = try replay([.begin, .issue, .commit, .begin]) }
        // The session is not released while a send is in flight.
        #expect(throws: (any Error).self) { _ = try replay([.begin, .release]) }
        // Nothing but a refusal follows release.
        #expect(throws: (any Error).self) { _ = try replay([.release, .begin]) }
        // The check instance bounds the requests of one step and the nesting.
        #expect(throws: (any Error).self) { _ = try replay([.begin, .issue, .issue, .issue]) }
        #expect(throws: (any Error).self) { _ = try replay([.begin, .begin, .begin]) }
    }
}
