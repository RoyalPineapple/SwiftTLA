import SwiftTLA
import SwiftTLAMacros

/// Chooses how the checker evaluates one temporal formula and how it combines the results of compound formulas.
///
/// ## Why this matters
///
/// An invariant describes a condition that must hold at each checked state. A temporal claim describes a condition along a behavior, which can be infinite.
/// For example, an eventuality says that a predicate must become true at some point. A leads-to claim says that a trigger must eventually receive its response.
/// Fairness says which actions a behavior must take often enough to count as a fair behavior.
///
/// A finite graph can contain an infinite behavior through a cycle that repeats. `LivenessChecker.swift` finds finite safety prefixes or repeating fair cycles to establish a failure.
/// This model decides which search is appropriate for the kind of claim and the evidence available. The checker carries out that search and returns its observation.
///
/// ## Inputs and search plans
///
/// The formula `kind` distinguishes an always predicate, eventuality, always-eventually, eventually-always, leads-to, eventually-if-ever, conjunction or conditional.
/// `safetyPrefixes` says whether the check can use a finite safety prefix, and `fairnessAvailable` says whether the required fairness observations are available.
/// `graphFailure` gives priority to incomplete exploration, then missing or invalid initial states, then bad topology and unknown actions.
/// `route` chooses a finite safety-prefix search, a fair transition analysis, a lasso search, a conjunction or a conditional. It can also report unavailable evidence.
///
/// A lasso consists of a finite prefix to a root and a cycle that repeats forever.
/// A negative state is a state where the selected predicate is false. The lasso shape tells which negative states must occur.
///
/// - An eventually failure stays negative throughout the relevant prefix and cycle.
/// - An always-eventually failure stays negative on the cycle, so the predicate never becomes true again after a finite prefix.
/// - An eventually-always failure has to visit a negative state in the repeating cycle.
/// - A leads-to failure starts after a matching trigger with no response and stays negative thereafter.
/// - An eventually-if-ever failure stays negative throughout, like an eventually failure, and visits a trigger on the way.
///
/// `LivenessChecker` also requests a fairness shape for a condition that an abstract behavior should satisfy. Weak fairness needs a cycle of enabled states with no matching action.
/// A strong-fairness violation can visit an enabled state in a larger cycle. The action must stay untaken in both cases.
///
/// ## Compound results
///
/// For a conjunction, a violated child is decisive. An unavailable child supplies the pending result, and a vacuous child supplies it only when no earlier such result exists.
/// For a conditional, the checker analyzes the relevant initial states of each branch. A violated or unavailable branch decides the result immediately.
/// A satisfied branch replaces an earlier passing observation. A vacuous observation supplies it only when no earlier passing result exists.
/// `select` specifies these replacement and stop decisions. `conjunctionCompletion` determines the result of a conjunction without a decisive child.
///
/// With no fair behavior, a fair-behavior claim has a vacuous result. The model distinguishes vacuity from satisfaction with a fair behavior.
/// `witnessResult` gives priority to a concrete counterexample. `behavior` requests component analysis when initial roots and fairness conditions require it.
/// With no fairness conditions, a root itself supplies a stuttering behavior. With no roots, there is no behavior to check.
///
/// ## What the model checks
///
/// The invariants specify the graph-failure priority, formula routing, lasso shape and compound result priorities for the supplied observations.
/// They also require that a positive fair-behavior result has an actual fair behavior and that a concrete witness decides a violation.
/// `decide` applies the same helpers that the checker calls. `terminates` requires this policy assessment to finish.
/// The model decides the search shape and the interpretation of its observations. The separate search engines establish the validity of actual witnesses across the graph.
@Fair
@TLAModel
package struct TemporalPolicy {
    package enum Kind: String, CaseIterable, Sendable {
        case always, eventually, alwaysEventually, eventuallyAlways, leadsTo, eventuallyIfEver, conjunction, conditional
    }

    package enum Plan: String, CaseIterable, Sendable {
        case safetyPrefix, fairTransition, lasso, conjunction, conditional, unavailable
    }

    package enum Status: String, CaseIterable, Sendable {
        case none, satisfied, violated, unavailable, vacuous
    }
    package enum GraphFailure: String, CaseIterable, Sendable {
        case none, incomplete, initials, topology, actions
    }
    package enum Selection: String, CaseIterable, Sendable {
        case keep, replace, stop
    }
    package enum LassoShape: String, CaseIterable, Sendable {
        case none, negativeThroughout, negativeCycle, visitsNegative, afterTrigger, triggeredThroughout
    }

    package enum BehaviorRequest: String, CaseIterable, Sendable {
        case absent, stuttering, components
    }

    package let kind: Kind
    package let safetyPrefixes: Bool
    package let fairnessAvailable: Bool
    package let complete: Bool
    package let initialsValid: Bool
    package let topologyValid: Bool
    package let actionsValid: Bool
    package let previous: Status
    package let child: Status
    package let hasBehavior: Bool
    package let hasWitness: Bool
    package let rootsExist: Bool
    package let fairnessEmpty: Bool

    private(set) package var plan: Plan = .unavailable
    private(set) package var failure: GraphFailure = .none
    private(set) package var selection: Selection = .keep
    private(set) package var shape: LassoShape = .none
    private(set) package var nonviolating: Status = .none
    private(set) package var result: Status = .none
    private(set) package var behaviorRequest: BehaviorRequest = .absent
    private(set) package var finished: Bool = false

    package static func route(_ kind: Kind, safetyPrefixes: Bool, fairnessAvailable: Bool) -> Plan {
        kind == .conjunction ? .conjunction
            : (kind == .always && safetyPrefixes ? .safetyPrefix
                : (!fairnessAvailable ? .unavailable
                    : (kind == .always ? .fairTransition : (kind == .conditional ? .conditional : .lasso))))
    }

    package static func graphFailure(complete: Bool, initials: Bool, topology: Bool, actions: Bool) -> GraphFailure {
        !complete ? .incomplete : (!initials ? .initials : (!topology ? .topology : (!actions ? .actions : .none)))
    }

    package static func select(previous: Status, child: Status, conditional: Bool) -> Selection {
        child == .violated || (conditional && child == .unavailable) ? .stop
            : (child == .unavailable || (conditional && child == .satisfied) || (child == .vacuous && previous == .none)
                ? .replace : .keep)
    }

    package static func lassoShape(_ kind: Kind) -> LassoShape {
        kind == .eventually ? .negativeThroughout
            : (kind == .alwaysEventually ? .negativeCycle
                : (kind == .eventuallyAlways ? .visitsNegative
                    : (kind == .leadsTo ? .afterTrigger : (kind == .eventuallyIfEver ? .triggeredThroughout : .none))))
    }

    package static func fairnessShape(isStrong: Bool) -> LassoShape {
        isStrong ? .visitsNegative : .negativeCycle
    }

    package static func conjunctionCompletion(safetyPrefixes: Bool, fairnessAvailable: Bool) -> Plan {
        safetyPrefixes ? .safetyPrefix : (fairnessAvailable ? .fairTransition : .unavailable)
    }

    @Invariant var completionAndFairnessShapes: Bool {
        [false, true].allSatisfy { safety in
            [false, true].allSatisfy { available in
                let completion = Self.conjunctionCompletion(safetyPrefixes: safety, fairnessAvailable: available)
                return (completion == .safetyPrefix) == safety
                    && (completion == .unavailable) == (!safety && !available)
                    && (completion == .fairTransition) == (!safety && available)
                    && Self.fairnessShape(isStrong: available) == (available ? .visitsNegative : .negativeCycle)
            }
        }
    }

    package static func nonviolating(safetyPrefixes: Bool, fairnessAvailable: Bool, hasBehavior: Bool) -> Status {
        safetyPrefixes ? .satisfied : (!fairnessAvailable ? .unavailable : (hasBehavior ? .satisfied : .vacuous))
    }

    package static func witnessResult(hasWitness: Bool, hasBehavior: Bool) -> Status {
        hasWitness ? .violated : (hasBehavior ? .satisfied : .vacuous)
    }

    package static func behavior(rootsExist: Bool, fairnessEmpty: Bool) -> BehaviorRequest {
        !rootsExist ? .absent : (fairnessEmpty ? .stuttering : .components)
    }

    @Action mutating func decide() throws {
        try #when(!finished)
        plan = Self.route(kind, safetyPrefixes: safetyPrefixes, fairnessAvailable: fairnessAvailable)
        failure = Self.graphFailure(complete: complete, initials: initialsValid, topology: topologyValid, actions: actionsValid)
        selection = Self.select(previous: previous, child: child, conditional: kind == .conditional)
        shape = Self.lassoShape(kind)
        nonviolating = Self.nonviolating(safetyPrefixes: safetyPrefixes, fairnessAvailable: fairnessAvailable, hasBehavior: hasBehavior)
        result = Self.witnessResult(hasWitness: hasWitness, hasBehavior: hasBehavior)
        behaviorRequest = Self.behavior(rootsExist: rootsExist, fairnessEmpty: fairnessEmpty)
        finished = true
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws { try #when(finished) }

    @Invariant var routeHonorsFormula: Bool {
        !finished || ((plan == .conjunction) == (kind == .conjunction)
            && (plan == .safetyPrefix) == (kind == .always && safetyPrefixes)
            && (plan == .fairTransition) == (kind == .always && !safetyPrefixes && fairnessAvailable)
            && (plan == .conditional) == (kind == .conditional && fairnessAvailable)
            && (plan == .lasso) == (kind != .always && kind != .conditional && kind != .conjunction && fairnessAvailable))
    }

    @Invariant var graphFailuresHaveFirstCause: Bool {
        !finished || (failure == .incomplete && !complete)
            || (failure == .initials && complete && !initialsValid)
            || (failure == .topology && complete && initialsValid && !topologyValid)
            || (failure == .actions && complete && initialsValid && topologyValid && !actionsValid)
            || (failure == .none && complete && initialsValid && topologyValid && actionsValid)
    }

    @Invariant var violativeChildStops: Bool {
        !finished || ((selection == .stop) == (child == .violated || (kind == .conditional && child == .unavailable)))
    }

    @Invariant var replacementPreservesChildPriority: Bool {
        !finished || ((selection == .replace) == ((kind != .conditional && child == .unavailable)
            || (kind == .conditional && child == .satisfied) || (child == .vacuous && previous == .none)))
    }

    @Invariant var shapeMatchesFormula: Bool {
        !finished || ((shape == .negativeThroughout) == (kind == .eventually)
            && (shape == .negativeCycle) == (kind == .alwaysEventually)
            && (shape == .visitsNegative) == (kind == .eventuallyAlways)
            && (shape == .afterTrigger) == (kind == .leadsTo)
            && (shape == .triggeredThroughout) == (kind == .eventuallyIfEver))
    }

    @Invariant var concreteWitnessIsDecisive: Bool {
        !finished || ((result == .violated) == hasWitness
            && (result == .satisfied) == (!hasWitness && hasBehavior)
            && (result == .vacuous) == (!hasWitness && !hasBehavior))
    }

    @Invariant var nonviolationNeedsFairBehavior: Bool {
        !finished || ((nonviolating == .satisfied) == (safetyPrefixes || (fairnessAvailable && hasBehavior))
            && (nonviolating == .unavailable) == (!safetyPrefixes && !fairnessAvailable)
            && (nonviolating == .vacuous) == (!safetyPrefixes && fairnessAvailable && !hasBehavior))
    }

    @Invariant var behaviorRequestHonorsRoots: Bool {
        !finished || ((behaviorRequest == .absent) == !rootsExist
            && (behaviorRequest == .stuttering) == (rootsExist && fairnessEmpty)
            && (behaviorRequest == .components) == (rootsExist && !fairnessEmpty))
    }

    @Temporal var terminates: TemporalProperty { .eventually(finished) }
}
