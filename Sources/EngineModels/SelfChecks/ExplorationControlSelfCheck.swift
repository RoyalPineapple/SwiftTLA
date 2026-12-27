import SwiftTLA
import SwiftTLAMacros

/// Supply every observation the search driver can make, one call per step. The driver decides when a call is legal.
/// The production control decides how it changes the search, and its own claims judge the resulting states.
@Fair
@TLAModel
struct ExplorationControlSelfCheck {
    let budget: Int
    @Owned private(set) var control: ExplorationControl

    init(budget: Int) {
        self.budget = budget
        control = ExplorationControl(budget: budget)
    }

    /// The budget bounds the search. An arrival may still fail a claim when the budget is full.
    @Action mutating func admitInitial() throws {
        try #when(control.phase == .admitting && control.discovered < budget)
        control.admitInitial()
    }

    @Action mutating func initialOverBudget() throws {
        try #when(control.phase == .admitting && control.discovered == budget)
        control.initialOverBudget()
    }

    @Action mutating func initialViolation() throws {
        try #when(control.phase == .admitting)
        control.initialViolation()
    }

    @Action mutating func initialReachability() throws {
        try #when(control.phase == .admitting)
        control.initialReachability()
    }

    @Action mutating func initialEvaluationFailure() throws {
        try #when(control.phase == .admitting)
        control.initialEvaluationFailure()
    }

    @Action mutating func finishAdmission() throws {
        try #when(control.phase == .admitting && control.discovered > 0)
        control.finishAdmission()
    }

    @Action mutating func noInitialStates() throws {
        try #when(control.phase == .admitting && control.discovered == 0 && !control.failureRecorded)
        control.noInitialStates()
    }

    @Action mutating func startLayer() throws {
        try #when(control.phase == .expanding && !control.visiting && !control.violationHeld
            && control.head == control.layerEnd && control.head < control.discovered)
        control.startLayer()
    }

    @Action mutating func takeSource() throws {
        try #when(control.phase == .expanding && !control.visiting && control.head < control.layerEnd)
        control.takeSource()
    }

    @Action mutating func discoverSuccessor() throws {
        try #when(control.phase == .expanding && control.visiting && !control.violationHeld && control.discovered < budget)
        control.discoverSuccessor()
    }

    @Action mutating func successorOverBudget() throws {
        try #when(control.phase == .expanding && control.visiting && !control.violationHeld && control.discovered == budget)
        control.successorOverBudget()
    }

    @Action mutating func arrivalViolation(@In([false, true]) lookForShorterStop: Bool) throws {
        try #when(control.phase == .expanding && control.visiting && !control.violationHeld)
        control.arrivalViolation(lookForShorterStop: lookForShorterStop)
    }

    /// With a violation waiting, each remaining source either stops (a shorter violation) or has a move.
    @Action mutating func successorViolation() throws {
        try #when(control.phase == .expanding && control.visiting)
        control.successorViolation()
    }

    @Action mutating func noStop() throws {
        try #when(control.phase == .expanding && control.visiting && control.violationHeld)
        control.noStop()
    }

    @Action mutating func successorReachability() throws {
        try #when(control.phase == .expanding && control.visiting && !control.violationHeld)
        control.successorReachability()
    }

    @Action mutating func successorEvaluationFailure() throws {
        try #when(control.phase == .expanding && control.visiting && !control.violationHeld)
        control.successorEvaluationFailure()
    }

    @Action mutating func recordEvaluationFailure() throws {
        try #when(control.phase != .done && !control.failureRecorded && !control.violationHeld)
        control.recordEvaluationFailure()
    }

    @Action mutating func finishSource() throws {
        try #when(control.phase == .expanding && control.visiting && !control.violationHeld)
        control.finishSource()
    }

    @Action mutating func exhaust() throws {
        try #when(control.phase == .expanding && !control.visiting && !control.violationHeld && control.head == control.discovered
            && !control.failureRecorded)
        control.exhaust()
    }

    @Action mutating func exhaustAfterFailure() throws {
        try #when(control.phase == .expanding && !control.visiting && !control.violationHeld && control.head == control.discovered
            && control.failureRecorded)
        control.exhaustAfterFailure()
    }
}
