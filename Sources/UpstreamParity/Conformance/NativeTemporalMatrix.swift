import Foundation
import SwiftTLANativeCompiler
import SwiftTLA
import SwiftTLAMacros

@TLAModel
private struct UnfairTemporalMatrix {
  enum Step: String, CaseIterable { case A, B, C, Stay }

  static var spec: TLASpec {
    #spec("TemporalMatrix") { scope in
      let x = scope.sharedVar(initial: 0)
      let a = Do(Step.A, when: x == 0) { Assign(x, to: 2) }
      a
      Do(Step.B, when: x == 0) { Assign(x, to: 1) }
      Do(Step.C, when: x == 1) { Assign(x, to: 0) }
      Do(Step.Stay, when: x == 2) { Assign(x, to: 2) }

      Always("AlwaysP", x == 2)
      Eventually("EventuallyP", x == 2)
      AlwaysEventually("AlwaysEventuallyP", x == 2)
      EventuallyAlways("EventuallyAlwaysP", x == 2)
      LeadsTo("LeadsToPQ", x == 2, x == 1)
      LeadsTo("LeavesZero", x == 0, x != 0)
    }
  }
}

@TLAModel
private struct WeaklyFairTemporalMatrix {
  enum Step: String, CaseIterable { case A, B, C, Stay }

  static var spec: TLASpec {
    #spec("TemporalMatrix") { scope in
      let x = scope.sharedVar(initial: 0)
      let a = Do(Step.A, when: x == 0) { Assign(x, to: 2) }
      a
      Do(Step.B, when: x == 0) { Assign(x, to: 1) }
      Do(Step.C, when: x == 1) { Assign(x, to: 0) }
      Do(Step.Stay, when: x == 2) { Assign(x, to: 2) }
      WeakFairness(a)
      Always("AlwaysP", x == 2)
      Eventually("EventuallyP", x == 2)
      AlwaysEventually("AlwaysEventuallyP", x == 2)
      EventuallyAlways("EventuallyAlwaysP", x == 2)
      LeadsTo("LeadsToPQ", x == 2, x == 1)
      LeadsTo("LeavesZero", x == 0, x != 0)
    }
  }
}

@TLAModel
private struct StronglyFairTemporalMatrix {
  enum Step: String, CaseIterable { case A, B, C, Stay }

  static var spec: TLASpec {
    #spec("TemporalMatrix") { scope in
      let x = scope.sharedVar(initial: 0)
      let a = Do(Step.A, when: x == 0) { Assign(x, to: 2) }
      a
      Do(Step.B, when: x == 0) { Assign(x, to: 1) }
      Do(Step.C, when: x == 1) { Assign(x, to: 0) }
      Do(Step.Stay, when: x == 2) { Assign(x, to: 2) }
      StrongFairness(a)
      Always("AlwaysP", x == 2)
      Eventually("EventuallyP", x == 2)
      AlwaysEventually("AlwaysEventuallyP", x == 2)
      EventuallyAlways("EventuallyAlwaysP", x == 2)
      LeadsTo("LeadsToPQ", x == 2, x == 1)
      LeadsTo("LeavesZero", x == 0, x != 0)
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
    return try exportTemporalRun(UnfairTemporalMatrix.initialMachines(),
      rendered: CompiledModel(contentsOf: source, declarationNamed: "UnfairTemporalMatrix").render(),
      maximumStates: maximumStates)
  case .weak:
    return try exportTemporalRun(WeaklyFairTemporalMatrix.initialMachines(),
      rendered: CompiledModel(contentsOf: source, declarationNamed: "WeaklyFairTemporalMatrix").render(),
      maximumStates: maximumStates)
  case .strong:
    return try exportTemporalRun(StronglyFairTemporalMatrix.initialMachines(),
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
