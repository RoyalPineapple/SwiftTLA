import SwiftTLA
import SwiftTLAMacros

/// Counts to three under a fair step and starts again. `climbs` holds: every step that changes the count adds one or
/// returns to zero. `onlyClimbs` fails on the step back to zero.
@TLAModel
struct ClimbingCounter {
    let allowReset: Bool
    private(set) var count = 0

    @Fair @Action mutating func advance() {
        count = count == 3 ? 0 : count + 1
    }

    @Temporal var climbs: TemporalProperty {
        .alwaysStep(on: count) { before, after in after == before + 1 || after == 0 }
    }

    @Temporal var onlyClimbs: TemporalProperty {
        .alwaysStep(on: count) { before, after in after > before || (allowReset && after == 0) }
    }

    /// One claim for each count: the count comes back to it forever.
    @Temporal func returnsTo(@In(0...3) target: Int) -> TemporalProperty { .alwaysEventually(count == target) }

    /// The shape is fixed; the test picks a branch by the starting state.
    @Temporal var startsLow: TemporalProperty {
        .conditional(count == 0, then: .eventually(count == 3), else: .always(false))
    }
}

/// A temporal leaf that divides by zero: the author's code traps, and the check reports a crash.
@TLAModel
struct DividingTemporal {
    private(set) var value = 1
    private(set) var divisor = 0

    @Fair @Action mutating func flip() {
        value = 1 - value
    }

    @Temporal var divides: TemporalProperty { .always(value / divisor == 0) }
}

/// Packet 6, case 201. Only the initial state is reachable. The temporal graph has no physical moves.
@TLAModel
struct StationaryArrival {
    private(set) var vertex = 1

    @Temporal var arrives: TemporalProperty { .eventually(vertex == 1) }
}

@TLAModel
struct TypedStepLeaf {
    private(set) var value = 0

    @Action mutating func advance() throws(Refusal) {
        try #when(value < 2)
        value += 1
    }

    private func shifted(_ offset: Int) -> Int { value + offset }

    @Temporal func shiftedBounds(@In(1...2) offset: Int) -> TemporalProperty {
        .all([
            .alwaysStep(on: value > 0) { before, after in !before && after && value == 0 },
            .alwaysStep(on: shifted(offset)) { before, after in
                before == value + offset && after == before + 1 && after <= 3
            }
        ])
    }
}

@TLAModel
struct TypedStepHolder {
    @Owned private(set) var counter = TypedStepLeaf()

    @Action mutating func advance() throws(Refusal) { try counter.advance() }

    private func shifted(_ offset: Int) -> Int { counter.value + offset }

    @Temporal var finishesEarly: TemporalProperty {
        .all([
            .alwaysStep(on: shifted(2)) { before, after in
                before == counter.value + 2 && after == before + 1
            },
            .alwaysStep(on: counter.value == 2) { before, after in
                !before && after && counter.value == 0
            }
        ])
    }
}
