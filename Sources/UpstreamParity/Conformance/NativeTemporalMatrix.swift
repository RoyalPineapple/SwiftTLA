import Foundation
import SwiftTLACompiler
import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "TemporalMatrix")
private struct UnfairTemporalMatrix {
    private(set) var x: Int = 0

    @Action("A") mutating func reachTwo() throws {
        try require(x == 0)
        x = 2
    }

    @Action("B") mutating func enterCycle() throws {
        try require(x == 0)
        x = 1
    }

    @Action("C") mutating func returnToZero() throws {
        try require(x == 1)
        x = 0
    }

    @Action("Stay") mutating func stay() throws {
        try require(x == 2)
        x = 2
    }

    @Temporal("AlwaysP") var alwaysTwo: TemporalProperty { .always(x == 2) }
    @Temporal("EventuallyP") var eventuallyTwo: TemporalProperty { .eventually(x == 2) }
    @Temporal("AlwaysEventuallyP") var alwaysEventuallyTwo: TemporalProperty { .alwaysEventually(x == 2) }
    @Temporal("EventuallyAlwaysP") var eventuallyAlwaysTwo: TemporalProperty { .eventuallyAlways(x == 2) }
    @Temporal("LeadsToPQ") var twoLeadsToOne: TemporalProperty { .leadsTo(x == 2, x == 1) }
    @Temporal("LeavesZero") var leavesZero: TemporalProperty { .leadsTo(x == 0, x != 0) }
}

@TLAModel(named: "TemporalMatrix")
private struct WeaklyFairTemporalMatrix {
    private(set) var x: Int = 0

    @Fair @Action("A") mutating func reachTwo() throws {
        try require(x == 0)
        x = 2
    }

    @Action("B") mutating func enterCycle() throws {
        try require(x == 0)
        x = 1
    }

    @Action("C") mutating func returnToZero() throws {
        try require(x == 1)
        x = 0
    }

    @Action("Stay") mutating func stay() throws {
        try require(x == 2)
        x = 2
    }

    @Temporal("AlwaysP") var alwaysTwo: TemporalProperty { .always(x == 2) }
    @Temporal("EventuallyP") var eventuallyTwo: TemporalProperty { .eventually(x == 2) }
    @Temporal("AlwaysEventuallyP") var alwaysEventuallyTwo: TemporalProperty { .alwaysEventually(x == 2) }
    @Temporal("EventuallyAlwaysP") var eventuallyAlwaysTwo: TemporalProperty { .eventuallyAlways(x == 2) }
    @Temporal("LeadsToPQ") var twoLeadsToOne: TemporalProperty { .leadsTo(x == 2, x == 1) }
    @Temporal("LeavesZero") var leavesZero: TemporalProperty { .leadsTo(x == 0, x != 0) }
}

@TLAModel(named: "TemporalMatrix")
private struct StronglyFairTemporalMatrix {
    private(set) var x: Int = 0

    @Fair(.strong) @Action("A") mutating func reachTwo() throws {
        try require(x == 0)
        x = 2
    }

    @Action("B") mutating func enterCycle() throws {
        try require(x == 0)
        x = 1
    }

    @Action("C") mutating func returnToZero() throws {
        try require(x == 1)
        x = 0
    }

    @Action("Stay") mutating func stay() throws {
        try require(x == 2)
        x = 2
    }

    @Temporal("AlwaysP") var alwaysTwo: TemporalProperty { .always(x == 2) }
    @Temporal("EventuallyP") var eventuallyTwo: TemporalProperty { .eventually(x == 2) }
    @Temporal("AlwaysEventuallyP") var alwaysEventuallyTwo: TemporalProperty { .alwaysEventually(x == 2) }
    @Temporal("EventuallyAlwaysP") var eventuallyAlwaysTwo: TemporalProperty { .eventuallyAlways(x == 2) }
    @Temporal("LeadsToPQ") var twoLeadsToOne: TemporalProperty { .leadsTo(x == 2, x == 1) }
    @Temporal("LeavesZero") var leavesZero: TemporalProperty { .leadsTo(x == 0, x != 0) }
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
