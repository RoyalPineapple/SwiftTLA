// Processes choose numbered tickets and wait their turn to enter a critical section.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/Bakery-Boulangerie/Bakery.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum BakeryModel {
    package struct State {
        package var num: [Int: Int]
        package var flag: [Int: Bool]
    }

    package enum Action: Hashable, Sendable {
        case ncs(process: Int)
        case e1(process: Int)
        case e2(process: Int)
        case e3(process: Int)
        case e4(process: Int)
        case w1(process: Int)
        case w2(process: Int)
        case cs(process: Int)
        case exit(process: Int)
        case Terminating
    }

    package struct Configuration {
        @TLAName("N") package let processCount: Int
        @TLAName("MaxNat") package let maximumNatural: Int
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "Bakery") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers)
            Assume(config.maximumNatural >= 0)
            Assume(IntRange(0, through: config.maximumNatural).contains(config.processCount))
            let Procs: Expr<Set<Int>> = IntRange(1, through: config.processCount)
            let Nat: Expr<Set<Int>> = IntRange(0, through: config.maximumNatural)

            let state = State.initially(in: scope,
                num: .oneOf(Functions(from: Procs, to: Nat)),
                flag: .oneOf(Functions(from: Procs, to: Set<Bool>([false, true]))))
            Algorithm("Bakery") {
                let MutualExclusion = Invariant {
                    Procs.allSatisfy { first in
                        Procs.allSatisfy { second in
                            first == second || !(At(Action.Label.cs, first) && At(Action.Label.cs, second))
                        }
                    }
                }
                Each(Procs, fairness: .weak(excluding: [Action.Label.ncs])) { (selfID: ProcessIdentifier<Int>, scope: ProcessScope) in
                    let unchecked: LocalVariable<Set<Int>> = scope.localVar(in: Subsets(of: Procs))
                    let max: LocalVariable<Int> = scope.localVar(in: Nat)
                    let nxt: LocalVariable<Int> = scope.localVar(in: Procs)
                    let uncheckeds = unchecked.family(for: Int.self)
                    let maxima = max.family(for: Int.self)
                    let nextMembers = nxt.family(for: Int.self)

                    Do(Action.Label.ncs) { Skip() }

                    Do(Action.Label.e1) {
                        Either {
                            state.flag[selfID].set(!state.flag[selfID])
                            Goto(Action.Label.e1)
                        } or: {
                            state.flag[selfID].set(true)
                            unchecked.set(Procs.removing(selfID))
                            max.set(0)
                        }
                    }

                    While(Action.Label.e2, !unchecked.isEmpty) {
                        With(unchecked) { process in
                            unchecked.remove(process)
                            If(state.num[process] > max) { max.set(state.num[process]) }
                        }
                    }

                    Do(Action.Label.e3) {
                        Either {
                            With(Nat) { ticket in
                                state.num[selfID].set(ticket.expr)
                                Goto(Action.Label.e3)
                            }
                        } or: {
                            With(Nat) { ticket in
                                Guard(ticket.expr > max)
                                state.num[selfID].set(ticket.expr)
                            }
                        }
                    }

                    Do(Action.Label.e4) {
                        Either {
                            state.flag[selfID].set(!state.flag[selfID])
                            Goto(Action.Label.e4)
                        } or: {
                            state.flag[selfID].set(false)
                            unchecked.set(Procs.removing(selfID))
                        }
                    }

                    Do(Action.Label.w1) {
                        If(!unchecked.isEmpty) {
                            With(unchecked) { process in
                                nxt.set(process.expr)
                                Guard(!state.flag[process])
                                Goto(Action.Label.w2)
                            }
                        } else: { Goto(Action.Label.cs) }
                    }

                    Do(Action.Label.w2) {
                        Guard(state.num[nxt] == 0 || state.num[selfID] < state.num[nxt]
                            || (state.num[selfID] == state.num[nxt] && selfID < nxt))
                        unchecked.remove(nxt.expr)
                        Goto(Action.Label.w1)
                    }

                    Do(Action.Label.cs) { Skip() }

                    Do(Action.Label.exit) {
                        Either {
                            With(Nat) { ticket in
                                state.num[selfID].set(ticket.expr)
                                Goto(Action.Label.exit)
                            }
                        } or: {
                            state.num[selfID].set(0)
                            Goto(Action.Label.ncs)
                        }
                    }

                    let domainsOK: Expr<Bool> = state.num.keys == Procs && state.flag.keys == Procs
                        && uncheckeds.keys == Procs && maxima.keys == Procs && nextMembers.keys == Procs
                    let valuesOK: Expr<Bool> = Nat.contains(state.num[selfID])
                        && Set<Bool>([false, true]).contains(state.flag[selfID])
                        && unchecked.isSubset(of: Procs) && Nat.contains(max) && Procs.contains(nxt)
                    let locationOK: Expr<Bool> = At(Action.Label.ncs, selfID) || At(Action.Label.e1, selfID)
                        || At(Action.Label.e2, selfID) || At(Action.Label.e3, selfID) || At(Action.Label.e4, selfID)
                        || At(Action.Label.w1, selfID) || At(Action.Label.w2, selfID) || At(Action.Label.cs, selfID)
                        || At(Action.Label.exit, selfID)
                    let typeOK: Expr<Bool> = domainsOK && valuesOK && locationOK
                    let activeTicket: Expr<Bool> = !(At(Action.Label.e4, selfID) || At(Action.Label.w1, selfID)
                        || At(Action.Label.w2, selfID) || At(Action.Label.cs, selfID)) || state.num[selfID] != 0
                    let choosingFlag: Expr<Bool> = !(At(Action.Label.e2, selfID) || At(Action.Label.e3, selfID)) || state.flag[selfID]
                    let distinctNext: Expr<Bool> = !At(Action.Label.w2, selfID) || nxt != selfID
                    let excludesSelf: Expr<Bool> = !(At(Action.Label.w1, selfID) || At(Action.Label.w2, selfID))
                        || !unchecked.contains(selfID)
                    let observedMaximum: Expr<Bool> = !(At(Action.Label.w2, selfID)
                        && ((At(Action.Label.e2, nxt) && !uncheckeds[nxt].contains(selfID)) || At(Action.Label.e3, nxt)))
                        || maxima[nxt] >= state.num[selfID]

                    Invariant("TypeOK") { typeOK }
                    let Inv = Invariant {
                        typeOK && activeTicket && choosingFlag && distinctNext
                            && excludesSelf && observedMaximum
                            && Procs.allSatisfy { (other: WithValue<Int>) -> Expr<Bool> in
                                let passedMember = (At(Action.Label.w1, selfID) || At(Action.Label.w2, selfID))
                                    && !unchecked.contains(other) && other != selfID
                                let criticalMember = At(Action.Label.cs, selfID) && other != selfID
                                let idle = At(Action.Label.ncs, other) || At(Action.Label.e1, other) || At(Action.Label.exit, other)
                                let scanning = At(Action.Label.e2, other)
                                    && (uncheckeds[other].contains(selfID) || maxima[other] >= state.num[selfID])
                                let choosing = At(Action.Label.e3, other) && maxima[other] >= state.num[selfID]
                                let waiting = At(Action.Label.w1, other) || At(Action.Label.w2, other)
                                let laterTicket = state.num[selfID] < state.num[other]
                                    || (state.num[selfID] == state.num[other] && selfID < other)
                                let competing = (At(Action.Label.e4, other) || waiting) && laterTicket
                                    && (!waiting || uncheckeds[other].contains(selfID))
                                let before = state.num[selfID] > 0 && (idle || scanning || choosing || competing)
                                return !(passedMember || criticalMember) || before
                            }
                    }
                    InitialStates(satisfying: Inv)
                }

                MutualExclusion
            }
        }
    }
}

package enum BakeryChecks {
    package typealias Run = BakeryModel.Machine.ValidationScenario

    package static let mcBakery = run("MCBakery", .init(processCount: 2, maximumNatural: 2))
    package static let oneProcess = run("OneProcess", .init(processCount: 1, maximumNatural: 1))

    private static func run(_ name: String, _ configuration: BakeryModel.Configuration) -> Run {
        .run(name, configuration: configuration,
             checking: [.MutualExclusion, .TypeOK, .Inv],
             deadlock: nil,
             behavior: .initialAndNext)
    }
}
