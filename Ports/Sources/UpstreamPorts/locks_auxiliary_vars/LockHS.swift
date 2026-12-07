// Extra lock-acquisition steps expose intermediate states used to relate the lock to Peterson’s
// algorithm.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/locks_auxiliary_vars/LockHS.tla

import SwiftTLA
import SwiftTLAMacros

/// Lock acquisition takes two extra steps so observers can also see Peterson's intermediate states.
@TLAModel
package enum LockHSModel {
    package enum HistoryTag: String, CaseIterable, Sendable {
        case idle = "top"
        case acquire = "l1"
        package static var defaultValue: Self { .idle }
    }

    package struct Idle: Hashable, Sendable { package let top: HistoryTag }
    package struct Pending: Hashable, Sendable {
        package let id: HistoryTag
        package let ctxt: Int
        package let val: Int
    }
    package typealias Stutter = OneOf<Idle, Pending>
    package struct State {
        @TLAName("pc") package var locations: [Int: FormalString]
        package var lock = 1
        @TLAName("h_turn") package var turnHistory = 1
        @TLAName("s") package var acquisition: Stutter
    }

    package enum Action: Hashable, Sendable {
        @TLAName("NoStutter") case advanceOutsideAcquisition
        @TLAName("l1HS") case acquireLockOrAdvanceHistory(process: Int)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "LockHS") { (scope: SpecificationScope) in
            let processes = IntRange(1, through: 2)
            let state = State.initially(in: scope,
                locations: .value(Dictionary<Int, FormalString>.mapping(over: processes) { _ in "l0" }),
                acquisition: .oneOf(Set<Stutter>([Stutter.first(Idle(top: HistoryTag.idle))])))
            let idle = state.acquisition == Stutter.first(Idle(top: HistoryTag.idle))
            let pending = state.acquisition.assuming(Pending.self)

            Do(Action.Label.advanceOutsideAcquisition, when: idle) {
                With(processes) { process in
                    Guard(state.locations[process] == "l0" || state.locations[process] == "cs" || state.locations[process] == "l2")
                    If(state.locations[process] == "l0") {
                        state.locations[process].set("l1")
                    }.ElseIf(state.locations[process] == "cs") {
                        state.locations[process].set("l2")
                    } else: {
                        state.lock.set(1)
                        state.locations[process].set("l0")
                    }
                }
            }
            Do(Action.Label.acquireLockOrAdvanceHistory, over: processes) { process in
                If(idle) {
                    Guard(state.locations[process] == "l1" && state.lock == 1)
                    state.lock.set(0)
                    state.locations[process].set("cs")
                    Assign(state.acquisition, to: Stutter.second(Pending.expression(id: HistoryTag.acquire, ctxt: process, val: 2)))
                } else: {
                    Guard(pending.id == HistoryTag.acquire && pending.ctxt == process)
                    If(pending.val == 1) {
                        Assign(state.acquisition, to: Stutter.first(Idle(top: HistoryTag.idle)))
                    } else: {
                        If(pending.val == 2) { state.turnHistory.set(3 - process) }
                        Assign(state.acquisition, to: Stutter.second(Pending.expression(id: HistoryTag.acquire, ctxt: process, val: pending.val - 1)))
                    }
                }
            }

            let holders = processes.filter { process in state.locations[process] == "cs" || state.locations[process] == "l2" }
            Invariant("LockInv") {
                holders.count <= 1
                holders.isEmpty || state.lock == 0
            }
            Invariant("TypeOKHS") {
                (0...1).contains(state.lock)
                processes.contains(state.turnHistory)
                state.locations.keys == processes
                processes.allSatisfy { process in Set<FormalString>(["l0", "l1", "cs", "l2"]).contains(state.locations[process]) }
                idle || (pending.id == HistoryTag.acquire && processes.contains(pending.ctxt) && (1...2).contains(pending.val))
            }
            Invariant("InvHS") {
                processes.allSatisfy { process in
                    let waiting = !idle && pending.ctxt == process
                    let mustYield = state.locations[process] == "l2" || (state.locations[process] == "cs" && idle) || (waiting && pending.val == 1)
                    return (!waiting || state.locations[process] == "cs") && (!mustYield || state.turnHistory == 3 - process)
                }
            }
            let L = Instance(of: LockModel.Machine.self) {}
            Refinement("Spec", instance: L) {
                Map(\.lock, from: state.lock)
                Map(\.pc, projecting: state.locations)
            }

            let translatedPC = Dictionary<Int, String>.mapping(over: processes) { process in
                let label = state.locations[process]
                let inside = If(idle, then: "cs", else: If(pending.ctxt != process, then: "cs", else:
                    If(pending.val == 2, then: "a2", else: If(pending.val == 1, then: "a3", else: "error"))))
                return If(label == "l0", then: "a0", else: If(label == "l1", then: "a1", else:
                    If(label == "l2", then: "a4", else: inside)))
            }
            let flags = Dictionary<Int, Bool>.mapping(over: processes) { process in
                Set<String>(["a2", "a3", "cs", "a4"]).contains(translatedPC[process])
            }
            let P = Instance(of: PetersonModel.Machine.self) {}
            Refinement("PSpec", instance: P) {
                Map(\.interested, projecting: flags)
                Map(\.turn, projecting: state.turnHistory)
                Map(\.pc, projecting: translatedPC)
            }
        }
    }
}

package enum LockHSChecks {
    package typealias Run = LockHSModel.Machine.ValidationScenario

    package static let published = Run.run("published",
        label: "LockHS",
        checking: [.LockInv, .TypeOKHS, .InvHS, .Spec, .PSpec])

    package static let scenarios = [published]
}
