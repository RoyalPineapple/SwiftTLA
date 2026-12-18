import Foundation
import SwiftTLACompiler
import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "TemporalMatrix")
private struct UnfairTemporalMatrix {
    private(set) var x: Int = 0

    @TLAName("A") @Action mutating func reachTwo() throws {
        try require(x == 0)
        x = 2
    }

    @TLAName("B") @Action mutating func enterCycle() throws {
        try require(x == 0)
        x = 1
    }

    @TLAName("C") @Action mutating func returnToZero() throws {
        try require(x == 1)
        x = 0
    }

    @TLAName("Stay") @Action mutating func stay() throws {
        try require(x == 2)
        x = 2
    }

    @TLAName("AlwaysP") @Temporal var alwaysTwo: TemporalProperty { .always(x == 2) }
    @TLAName("EventuallyP") @Temporal var eventuallyTwo: TemporalProperty { .eventually(x == 2) }
    @TLAName("AlwaysEventuallyP") @Temporal var alwaysEventuallyTwo: TemporalProperty { .alwaysEventually(x == 2) }
    @TLAName("EventuallyAlwaysP") @Temporal var eventuallyAlwaysTwo: TemporalProperty { .eventuallyAlways(x == 2) }
    @TLAName("LeadsToPQ") @Temporal var twoLeadsToOne: TemporalProperty { .leadsTo(x == 2, x == 1) }
    @TLAName("LeavesZero") @Temporal var leavesZero: TemporalProperty { .leadsTo(x == 0, x != 0) }
}

@TLAModel(named: "TemporalMatrix")
private struct WeaklyFairTemporalMatrix {
    private(set) var x: Int = 0

    @Fair @TLAName("A") @Action mutating func reachTwo() throws {
        try require(x == 0)
        x = 2
    }

    @TLAName("B") @Action mutating func enterCycle() throws {
        try require(x == 0)
        x = 1
    }

    @TLAName("C") @Action mutating func returnToZero() throws {
        try require(x == 1)
        x = 0
    }

    @TLAName("Stay") @Action mutating func stay() throws {
        try require(x == 2)
        x = 2
    }

    @TLAName("AlwaysP") @Temporal var alwaysTwo: TemporalProperty { .always(x == 2) }
    @TLAName("EventuallyP") @Temporal var eventuallyTwo: TemporalProperty { .eventually(x == 2) }
    @TLAName("AlwaysEventuallyP") @Temporal var alwaysEventuallyTwo: TemporalProperty { .alwaysEventually(x == 2) }
    @TLAName("EventuallyAlwaysP") @Temporal var eventuallyAlwaysTwo: TemporalProperty { .eventuallyAlways(x == 2) }
    @TLAName("LeadsToPQ") @Temporal var twoLeadsToOne: TemporalProperty { .leadsTo(x == 2, x == 1) }
    @TLAName("LeavesZero") @Temporal var leavesZero: TemporalProperty { .leadsTo(x == 0, x != 0) }
}

@TLAModel(named: "TemporalMatrix")
private struct StronglyFairTemporalMatrix {
    private(set) var x: Int = 0

    @Fair(.strong) @TLAName("A") @Action mutating func reachTwo() throws {
        try require(x == 0)
        x = 2
    }

    @TLAName("B") @Action mutating func enterCycle() throws {
        try require(x == 0)
        x = 1
    }

    @TLAName("C") @Action mutating func returnToZero() throws {
        try require(x == 1)
        x = 0
    }

    @TLAName("Stay") @Action mutating func stay() throws {
        try require(x == 2)
        x = 2
    }

    @TLAName("AlwaysP") @Temporal var alwaysTwo: TemporalProperty { .always(x == 2) }
    @TLAName("EventuallyP") @Temporal var eventuallyTwo: TemporalProperty { .eventually(x == 2) }
    @TLAName("AlwaysEventuallyP") @Temporal var alwaysEventuallyTwo: TemporalProperty { .alwaysEventually(x == 2) }
    @TLAName("EventuallyAlwaysP") @Temporal var eventuallyAlwaysTwo: TemporalProperty { .eventuallyAlways(x == 2) }
    @TLAName("LeadsToPQ") @Temporal var twoLeadsToOne: TemporalProperty { .leadsTo(x == 2, x == 1) }
    @TLAName("LeavesZero") @Temporal var leavesZero: TemporalProperty { .leadsTo(x == 0, x != 0) }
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
