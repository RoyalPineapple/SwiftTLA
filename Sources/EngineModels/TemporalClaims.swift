import SwiftTLA
import SwiftTLADeclarations

// The words the composed Checker's temporal check speaks: the kinds of claim, how a claim is judged, and its result.
// They match `TemporalPolicy`'s, which today's checker uses until the switch.

@TLAShared
package enum TemporalKind: String, CaseIterable, Hashable, Sendable {
    case always, eventually, alwaysEventually, eventuallyAlways, leadsTo, eventuallyIfEver, conjunction, conditional
    /// A fairness promise a behavior must keep, as a refinement's abstract model asks: `holds` is where its action
    /// is not enabled, `steps` the moves that take it.
    case weakFairness, strongFairness
}

@TLAShared
package enum TemporalPlan: String, CaseIterable, Hashable, Sendable {
    case safetyPrefix, fairTransition, lasso, conjunction, conditional, unavailable
}

@TLAShared
package enum TemporalStatus: String, CaseIterable, Hashable, Sendable {
    case none, satisfied, violated, unavailable, vacuous
}
@TLAShared
package enum TemporalSelection: String, CaseIterable, Hashable, Sendable {
    case keep, replace, stop
}
@TLAShared
package enum TemporalLassoShape: String, CaseIterable, Hashable, Sendable {
    case none, negativeThroughout, negativeCycle, visitsNegative, afterTrigger, triggeredThroughout
}

@TLAShared
package enum TemporalBehavior: String, CaseIterable, Hashable, Sendable {
    case absent, stuttering, components
}

/// One part of a temporal claim, as the check sees it over the explored graph. `holds` says, state by state, whether
/// the part's state condition holds there (an `always`'s condition on a state, the goal of a liveness part, or a
/// conditional's condition). `trigger` is a leads-to's or eventually-if-ever's trigger. `steps` says, move by move in
/// graph order, whether an `always`'s condition holds from the move's source to its target. `parts` are the indices
/// of a conjunction's parts, or a conditional's two branches (then, else); every part comes after its holder.
@TLAShared
package struct TemporalPart: Hashable, Sendable {
    package let kind: TemporalKind
    package let holds: StateSet
    package let trigger: StateSet
    package let steps: [Bool]
    package let parts: [Int]
}

/// A temporal claim: its parts, the whole claim first. `settled`: a result known before the graph is judged, `none`
/// otherwise: violated when an arrival the graph does not keep (a state constraint or a view turned it away) broke
/// the claim's `always` part, unavailable when the claim can't be judged (a refinement whose abstract model's
/// configuration or assumptions don't hold).
@TLAShared
package struct TemporalClaim: Hashable, Sendable {
    package let parts: [TemporalPart]
    package let settled: TemporalStatus
}
