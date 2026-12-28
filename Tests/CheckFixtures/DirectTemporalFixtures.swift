import SwiftTLA
import SwiftTLAMacros

/// Fairness forces 0 → 1 → 2. A finite failure at 1 and a fair behavior ending at 2
/// give different evidence even when both disprove the same state predicate.
@TLAModel
struct DirectTemporalProgress {
    private(set) var phase = 0

    @Fair @Action mutating func advance() throws(Refusal) {
        try #when(phase < 2)
        phase += 1
    }

    @Temporal var empty: TemporalProperty { .all([]) }

    @Temporal var selected: TemporalProperty {
        .conditional(phase == 0,
            then: .all([.eventually(phase == 2), .all([.always(phase != 1)])]),
            else: .all([]))
    }

    @Temporal var skipped: TemporalProperty {
        .conditional(phase == 1,
            then: .all([.always(phase != 1), .eventually(phase == 3)]),
            else: .all([.always(phase < 3), .all([.eventually(phase == 2)])]))
    }

    @Temporal var finiteOnly: TemporalProperty { .always(phase != 1) }
    @Temporal var falseAtStart: TemporalProperty { .always(phase != 0) }

    @Temporal var firstMove: TemporalProperty {
        .alwaysStep(on: phase) { before, after in before != 0 || after != 1 }
    }

    @Temporal var safetyFirst: TemporalProperty {
        .all([.always(phase != 1), .eventually(phase == 3)])
    }

    @Temporal var progressFirst: TemporalProperty {
        .all([.eventually(phase == 3), .always(phase != 1)])
    }
}

/// The first path to 3 enters from 1. The second arrival has the same state and a different physical edge.
@TLAModel
struct DirectTemporalDiamond {
    private(set) var node = 0

    @Action mutating func left() throws(Refusal) {
        try #when(node == 0)
        node = 1
    }

    @Action mutating func right() throws(Refusal) {
        try #when(node == 0)
        node = 2
    }

    @Action mutating func joinLeft() throws(Refusal) {
        try #when(node == 1)
        node = 3
    }

    @Action mutating func joinRight() throws(Refusal) {
        try #when(node == 2)
        node = 3
    }

    @Action mutating func later() throws(Refusal) {
        try #when(node == 2)
        node = 4
    }

    @Reachable var joined: Bool { node == 3 }
    @Temporal var rejectRightJoin: TemporalProperty {
        .alwaysStep(on: node) { before, after in before != 2 || after != 3 }
    }
}
