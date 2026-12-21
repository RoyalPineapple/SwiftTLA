import SwiftTLA
import SwiftTLAMacros

@TLAName("TemporalMatrix") @TLAModel
private struct UnfairTemporalMatrix {
    private(set) var x: Int = 0

    @TLAName("A") @Action mutating func reachTwo() throws {
        try #when(x == 0)
        x = 2
    }

    @TLAName("B") @Action mutating func enterCycle() throws {
        try #when(x == 0)
        x = 1
    }

    @TLAName("C") @Action mutating func returnToZero() throws {
        try #when(x == 1)
        x = 0
    }

    @TLAName("Stay") @Action mutating func stay() throws {
        try #when(x == 2)
        x = 2
    }

    @TLAName("AlwaysP") @Temporal var alwaysTwo: TemporalProperty { .always(x == 2) }
    @TLAName("EventuallyP") @Temporal var eventuallyTwo: TemporalProperty { .eventually(x == 2) }
    @TLAName("AlwaysEventuallyP") @Temporal var alwaysEventuallyTwo: TemporalProperty { .alwaysEventually(x == 2) }
    @TLAName("EventuallyAlwaysP") @Temporal var eventuallyAlwaysTwo: TemporalProperty { .eventuallyAlways(x == 2) }
    @TLAName("LeadsToPQ") @Temporal var twoLeadsToOne: TemporalProperty { .leadsTo(x == 2, x == 1) }
    @TLAName("LeavesZero") @Temporal var leavesZero: TemporalProperty { .leadsTo(x == 0, x != 0) }
}

@TLAName("TemporalMatrix") @TLAModel
private struct WeaklyFairTemporalMatrix {
    private(set) var x: Int = 0

    @Fair @TLAName("A") @Action mutating func reachTwo() throws {
        try #when(x == 0)
        x = 2
    }

    @TLAName("B") @Action mutating func enterCycle() throws {
        try #when(x == 0)
        x = 1
    }

    @TLAName("C") @Action mutating func returnToZero() throws {
        try #when(x == 1)
        x = 0
    }

    @TLAName("Stay") @Action mutating func stay() throws {
        try #when(x == 2)
        x = 2
    }

    @TLAName("AlwaysP") @Temporal var alwaysTwo: TemporalProperty { .always(x == 2) }
    @TLAName("EventuallyP") @Temporal var eventuallyTwo: TemporalProperty { .eventually(x == 2) }
    @TLAName("AlwaysEventuallyP") @Temporal var alwaysEventuallyTwo: TemporalProperty { .alwaysEventually(x == 2) }
    @TLAName("EventuallyAlwaysP") @Temporal var eventuallyAlwaysTwo: TemporalProperty { .eventuallyAlways(x == 2) }
    @TLAName("LeadsToPQ") @Temporal var twoLeadsToOne: TemporalProperty { .leadsTo(x == 2, x == 1) }
    @TLAName("LeavesZero") @Temporal var leavesZero: TemporalProperty { .leadsTo(x == 0, x != 0) }
}

@TLAName("TemporalMatrix") @TLAModel
private struct StronglyFairTemporalMatrix {
    private(set) var x: Int = 0

    @Fair(.strong) @TLAName("A") @Action mutating func reachTwo() throws {
        try #when(x == 0)
        x = 2
    }

    @TLAName("B") @Action mutating func enterCycle() throws {
        try #when(x == 0)
        x = 1
    }

    @TLAName("C") @Action mutating func returnToZero() throws {
        try #when(x == 1)
        x = 0
    }

    @TLAName("Stay") @Action mutating func stay() throws {
        try #when(x == 2)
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
  func run<Machine: StateMachine>(_ initial: [Machine]) throws -> NativeModelRun {
    let file = "Sources/UpstreamParity/Conformance/NativeTemporalMatrix.swift"
    let exported = try CheckedGraphSpecification(file: file, declaration: Machine._modelDeclarationName)
    return try NativeModelRun(ReachabilityGraph(initialMachines: initial, maximumStates: maximumStates),
      rendered: exported)
  }
  switch fairness {
  case .none: return try run(UnfairTemporalMatrix.Machine.initialMachines())
  case .weak: return try run(WeaklyFairTemporalMatrix.Machine.initialMachines())
  case .strong: return try run(StronglyFairTemporalMatrix.Machine.initialMachines())
  }
}
