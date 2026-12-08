import Foundation
import SwiftTLANativeCompiler
import SwiftTLA
import SwiftTLAMacros

@TLAModel
private enum UnfairTemporalMatrix {
    struct State {
        var x: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case A
        case B
        case C
        case Stay
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "TemporalMatrix") { state in

            let a = Do(Action.A, when: state.x == 0) { Assign(state.x, to: 2) }
            a
            Do(Action.B, when: state.x == 0) { Assign(state.x, to: 1) }
            Do(Action.C, when: state.x == 1) { Assign(state.x, to: 0) }
            Do(Action.Stay, when: state.x == 2) { Assign(state.x, to: 2) }

            Always("AlwaysP", state.x == 2)
            Eventually("EventuallyP", state.x == 2)
            AlwaysEventually("AlwaysEventuallyP", state.x == 2)
            EventuallyAlways("EventuallyAlwaysP", state.x == 2)
            LeadsTo("LeadsToPQ", state.x == 2, state.x == 1)
            LeadsTo("LeavesZero", state.x == 0, state.x != 0)
        }
    }
}

@TLAModel
private enum WeaklyFairTemporalMatrix {
    struct State {
        var x: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case A
        case B
        case C
        case Stay
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "TemporalMatrix") { state in

            let a = Do(Action.A, when: state.x == 0) { Assign(state.x, to: 2) }
            a
            Do(Action.B, when: state.x == 0) { Assign(state.x, to: 1) }
            Do(Action.C, when: state.x == 1) { Assign(state.x, to: 0) }
            Do(Action.Stay, when: state.x == 2) { Assign(state.x, to: 2) }
            WeakFairness(a)
            Always("AlwaysP", state.x == 2)
            Eventually("EventuallyP", state.x == 2)
            AlwaysEventually("AlwaysEventuallyP", state.x == 2)
            EventuallyAlways("EventuallyAlwaysP", state.x == 2)
            LeadsTo("LeadsToPQ", state.x == 2, state.x == 1)
            LeadsTo("LeavesZero", state.x == 0, state.x != 0)
        }
    }
}

@TLAModel
private enum StronglyFairTemporalMatrix {
    struct State {
        var x: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case A
        case B
        case C
        case Stay
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "TemporalMatrix") { state in

            let a = Do(Action.A, when: state.x == 0) { Assign(state.x, to: 2) }
            a
            Do(Action.B, when: state.x == 0) { Assign(state.x, to: 1) }
            Do(Action.C, when: state.x == 1) { Assign(state.x, to: 0) }
            Do(Action.Stay, when: state.x == 2) { Assign(state.x, to: 2) }
            StrongFairness(a)
            Always("AlwaysP", state.x == 2)
            Eventually("EventuallyP", state.x == 2)
            AlwaysEventually("AlwaysEventuallyP", state.x == 2)
            EventuallyAlways("EventuallyAlwaysP", state.x == 2)
            LeadsTo("LeadsToPQ", state.x == 2, state.x == 1)
            LeadsTo("LeavesZero", state.x == 0, state.x != 0)
        }
    }
}

package func temporalConformanceRun(
  fairness: TemporalFairnessMode, maximumStates: Int
) throws -> NativeModelRun {
  let source = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("Sources/UpstreamParity/Conformance/NativeTemporalMatrix.swift")
  switch fairness {
  case .none:
    return try exportTemporalRun(UnfairTemporalMatrix.Machine.initialMachines(),
      rendered: CompiledModel(contentsOf: source, declarationNamed: "UnfairTemporalMatrix").render(),
      maximumStates: maximumStates)
  case .weak:
    return try exportTemporalRun(WeaklyFairTemporalMatrix.Machine.initialMachines(),
      rendered: CompiledModel(contentsOf: source, declarationNamed: "WeaklyFairTemporalMatrix").render(),
      maximumStates: maximumStates)
  case .strong:
    return try exportTemporalRun(StronglyFairTemporalMatrix.Machine.initialMachines(),
      rendered: CompiledModel(contentsOf: source, declarationNamed: "StronglyFairTemporalMatrix").render(),
      maximumStates: maximumStates)
  }
}

private func exportTemporalRun<Machine: StateMachine>(
  _ initialMachines: [Machine], rendered: RenderedSpecification, maximumStates: Int
) throws -> NativeModelRun {
  try NativeModelRun(ReachabilityGraph(initialMachines: initialMachines, maximumStates: maximumStates),
    rendered: rendered)
}
