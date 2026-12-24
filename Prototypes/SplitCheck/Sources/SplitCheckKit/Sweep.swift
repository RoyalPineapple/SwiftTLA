import Foundation
import SwiftTLA

/// Every reachable state of a machine, with each invariant (and stopping) judged in every state: what `#check` would
/// say of each invariant if it did not stop at its first finding.
///
/// `#check` stops at its first finding and leaves every other claim *undetermined*; a full check that ended at a bug
/// would leave most rows of a verdict table undecided. The kit then walks the same machine's `successors()` itself
/// and evaluates the machine's own invariants (`violatedInvariants`) and stopping rule (`_isStopped`) in every state.
/// It judges no claim the machine does not judge, and decides nothing about eventually claims. Not used for a
/// machine with `@Constraint`, `@ActionConstraint` or `@Assumption`, whose search it would not reproduce.
public struct InvariantSweep: Sendable, Equatable {
    /// Every invariant the machine checks, by the name a report gives it.
    public let checked: Set<String>
    public let violated: Set<String>
    /// A reachable state where a process has not finished and nothing can run; nil when the machine does not check
    /// stopping.
    public let stopped: Bool?
    public let states: Int
    public let seconds: Double
    /// The walk visited every reachable state within its limit.
    public let complete: Bool

    public func verdict(of claim: String) -> Verdict? {
        guard complete, checked.contains(claim) else { return nil }
        return violated.contains(claim) ? .violated : .held
    }
}

public func sweepInvariants<Machine: StateMachine>(_ initial: [Machine], maximumStates: Int = 2_000_000) throws
    -> InvariantSweep? {
    guard Machine.stateConstraintNames.isEmpty, Machine.actionConstraintNames.isEmpty,
          Machine.hasStateConstraintForReport != true, !Machine.hasActionConstraint else { return nil }
    let started = Date()
    let properties = Machine.invariantProperties
    func name(_ property: Machine.Property) -> String? {
        Machine.claimSwiftNames[property] ?? Machine.propertyDisplayNames[property] ?? Machine.formalPropertyNames[property]
    }
    var violated: Set<String> = []
    var stopped = false
    var seen: Set<Machine.Snapshot> = []
    var level: [Machine] = []
    for machine in initial where seen.insert(machine.snapshot).inserted {
        guard try machine.assumptionsHold() else { return nil }
        level.append(machine)
    }
    var depth = 1
    var complete = true
    while !level.isEmpty {
        var next: [Machine] = []
        for machine in level where complete {
            for property in try machine.violatedInvariants(checking: Set(properties), atLevel: depth) {
                if let found = name(property) { violated.insert(found) }
            }
            let successors = try machine.successors()
            if Machine._checksStopping, successors.isEmpty, try machine._isStopped(hasSuccessor: false) { stopped = true }
            for (_, successor) in successors where seen.insert(successor.snapshot).inserted {
                next.append(successor)
            }
            if seen.count > maximumStates { complete = false }
        }
        if !complete { break }
        level = next
        depth += 1
    }
    return InvariantSweep(checked: Set(properties.compactMap(name)), violated: violated,
                          stopped: Machine._checksStopping ? stopped : nil, states: seen.count,
                          seconds: Date().timeIntervalSince(started), complete: complete)
}
