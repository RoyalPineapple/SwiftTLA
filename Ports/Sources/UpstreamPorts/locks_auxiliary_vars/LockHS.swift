// Extra lock-acquisition steps expose intermediate states used to relate the lock to Peterson’s
// algorithm.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/locks_auxiliary_vars/LockHS.tla

import SwiftTLA
import SwiftTLAMacros

/// Lock acquisition takes two extra steps so observers can also see Peterson's intermediate states.
@TLAModel
package enum LockHSModel {
    package enum Location: String, CaseIterable, Sendable {
        case l0, l1, cs, l2
    }

    package enum HistoryTag: String, CaseIterable, Sendable {
        case idle = "top"
        case acquire = "l1"
    }

    package struct Idle: Hashable, Sendable { package let top: HistoryTag }
    package struct Pending: Hashable, Sendable {
        package let id: HistoryTag
        package let ctxt: Int
        package let val: Int
    }
    package typealias Stutter = OneOf<Idle, Pending>
    package struct State {
        @TLAName("pc") package var locations: [Int: Location]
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
                locations: .value(Dictionary<Int, Location>.mapping(over: processes) { _ in Location.l0 }),
                acquisition: .oneOf(Set<Stutter>([Stutter.first(Idle(top: HistoryTag.idle))])))
            let idle = state.acquisition == Stutter.first(Idle(top: HistoryTag.idle))
            let pending = state.acquisition.assuming(Pending.self)

            Do(Action.Label.advanceOutsideAcquisition, when: idle) {
                With(processes) { process in
                    Guard(state.locations[process] == Location.l0 || state.locations[process] == Location.cs || state.locations[process] == Location.l2)
                    If(state.locations[process] == Location.l0) {
                        state.locations[process].set(Location.l1)
                    }.ElseIf(state.locations[process] == Location.cs) {
                        state.locations[process].set(Location.l2)
                    } else: {
                        state.lock.set(1)
                        state.locations[process].set(Location.l0)
                    }
                }
            }
            Do(Action.Label.acquireLockOrAdvanceHistory, over: processes) { process in
                If(idle) {
                    Guard(state.locations[process] == Location.l1 && state.lock == 1)
                    state.lock.set(0)
                    state.locations[process].set(Location.cs)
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

            let holders = processes.filter { process in state.locations[process] == Location.cs || state.locations[process] == Location.l2 }
            Invariant("LockInv") {
                holders.count <= 1
                holders.isEmpty || state.lock == 0
            }
            Invariant("TypeOKHS") {
                (0...1).contains(state.lock)
                processes.contains(state.turnHistory)
                state.locations.keys == processes
                processes.allSatisfy { process in Location.all.contains(state.locations[process]) }
                idle || (pending.id == HistoryTag.acquire && processes.contains(pending.ctxt) && (1...2).contains(pending.val))
            }
            Invariant("InvHS") {
                processes.allSatisfy { process in
                    let waiting = !idle && pending.ctxt == process
                    let mustYield = state.locations[process] == Location.l2 || (state.locations[process] == Location.cs && idle) || (waiting && pending.val == 1)
                    return (!waiting || state.locations[process] == Location.cs) && (!mustYield || state.turnHistory == 3 - process)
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
                return If(label == Location.l0, then: "a0", else: If(label == Location.l1, then: "a1", else:
                    If(label == Location.l2, then: "a4", else: inside)))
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
