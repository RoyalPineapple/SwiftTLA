import SwiftTLA
import SwiftTLAMacros

/// Weak fairness forces one exit. Only the left sink can refute arrival and only the right can refute stabilization.
@TLAModel
struct OrderedObligations {
    let leftOK: Bool
    let rightOK: Bool
    private(set) var node = 0

    init(leftOK: Bool, rightOK: Bool) {
        self.leftOK = leftOK
        self.rightOK = rightOK
    }

    @Fair @Action mutating func left() throws(Refusal) {
        try #when(node == 0)
        node = 1
    }

    @Fair @Action mutating func right() throws(Refusal) {
        try #when(node == 0)
        node = 2
    }

    var p: Bool { node == 2 || (node == 1 && leftOK) }
    var q: Bool { node != 2 || rightOK }

    @Reachable var reachedLeft: Bool { node == 1 }
    @Reachable var reachedRight: Bool { node == 2 }
    @Temporal var arrive: TemporalProperty { .eventually(p) }
    @Temporal var stabilize: TemporalProperty { .eventuallyAlways(q) }
    @Temporal var forward: TemporalProperty { .all([.eventually(p), .eventuallyAlways(q)]) }
    @Temporal var reverse: TemporalProperty { .all([.eventuallyAlways(q), .eventually(p)]) }

    @Temporal var noTrigger: TemporalProperty { .eventuallyIfEver(node == 3, node == 4) }
    @Temporal var noTarget: TemporalProperty { .eventuallyIfEver(node == 1, node == 4) }
}

/// The target holds only at the start. The next state triggers the obligation and the last stutters forever.
@TLAModel
struct TargetBeforeTrigger {
    private(set) var vertex = 1

    var target: Bool { vertex == 1 }
    var trigger: Bool { vertex == 2 }

    @Fair(.strong) @Action mutating func edge1() throws {
        try #when(vertex == 1)
        vertex = 2
    }

    @Fair(.strong) @Action mutating func edge2() throws {
        try #when(vertex == 2)
        vertex = 3
    }

    @Temporal var responds: TemporalProperty { .leadsTo(trigger, target) }
    @Temporal var ifEver: TemporalProperty { .eventuallyIfEver(trigger, target) }
}
