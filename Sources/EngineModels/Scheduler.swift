import SwiftTLA
import SwiftTLAMacros

/// The order used by a running actor, session or single input. Only the
/// environment that checks fairness needs readiness sets and history counters.
@TLAModel
package struct Scheduler {
    private(set) var order: [Int] = []

    /// Old positions have already been translated to current roster numbers.
    /// Departed lifetimes have no position in the present roster.
    @Action mutating func reconcile(@In([[1, 2], [2]]) _ present: [Int], @In([[1, 2], [2, 1]]) in previous: [Int]) {
        order = AdmissionRules.reconcile(present, in: previous)
    }

    /// The enclosing model has accepted this turn and its effects together.
    @Action mutating func record(@In([1, 2]) _ turn: Int) {
        order = AdmissionRules.afterRunning(turn, in: order)
    }
}
