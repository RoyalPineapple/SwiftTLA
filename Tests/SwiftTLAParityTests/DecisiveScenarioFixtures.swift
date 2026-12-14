import Foundation
import SwiftTLA
import SwiftTLAMacros
import UpstreamParity

@TLAModel
enum TraceReplayCounter {
    struct State {
        var x: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case Next
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "TraceReplayCounter") { state in
            Do(Action.Next) { Assign(state.x, to: state.x + 1) }
            let BelowThree = Invariant("BelowThree") { state.x < 3 }
            Validation("infinite", label: "Infinite") {}.expect(BelowThree, .violated)
        }
    }
}

@TLAModel
enum TraceReplayInitialFailure {
    struct State {
        var x: Int = 3
    }

    enum Action: String, CaseIterable, Sendable {
        case Next
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "TraceReplayInitialFailure") { state in
            Do(Action.Next) { Assign(state.x, to: state.x + 1) }
            let BelowThree = Invariant("BelowThree") { state.x < 3 }
            Validation("initialFailure", label: "Initial failure") {}.expect(BelowThree, .violated)
            Validation("sampledFailure") {}.checking(only: [BelowThree]).checkingDeadlock(false)
                .simulating(traces: 2, maximumDepth: 3).expect(BelowThree, .violated)
            Validation("sampledUnchecked") {}.checking(only: []).checkingDeadlock(false)
                .simulating(traces: 2, maximumDepth: 3)
        }
    }
}

@TLAModel
enum TraceReplaySampledConstraints {
    struct Configuration {
        let includeBoundary: Bool
    }

    struct State {
        var x: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case jump
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            Do(Action.advance, when: state.x < 4) { Assign(state.x, to: state.x + 1) }
            Do(Action.jump, when: state.x == 0) { Assign(state.x, to: 2) }
            Constraint(config.includeBoundary || state.x < 3)
            ActionConstraint(on: state.x) { before, after in after == before + 1 }
            Invariant("BelowThree") { state.x < 3 }
        }
    }
}

@TLAModel
enum TraceReplayDeadlock {
    struct State {
        var x: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case Next
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "TraceReplayDeadlock") { state in
            Do(Action.Next, when: state.x < 0) { Assign(state.x, to: state.x + 1) }
            Validation("deadlock", label: "Deadlock") {}.expectDeadlock(.violated)
        }
    }
}

@TLAModel
enum TraceReplayQueries {
    struct State {
        var x: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case Next
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "TraceReplayQueries") { state in
            Do(Action.Next) { Assign(state.x, to: state.x + 1) }
            let BelowThree = Invariant("BelowThree") { state.x < 3 }
            Reachable("Started") { state.x == 0 }
            Reachable("ReachedTwo") { state.x == 2 }
            Reachable("Later") { state.x == 4 }
            Validation("mixedQueries", label: "Mixed queries") {}.expect(BelowThree, .violated)
        }
    }
}

func decisiveTraceData() throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/FiniteGraph/TLCTrace/violation-counterexample.json"))
}
