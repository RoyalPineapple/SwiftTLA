// This bakery-algorithm variant coordinates entry to the critical section using shared ticket
// information.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/Bakery-Boulangerie/Boulanger.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum BoulangerModel {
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
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "Boulanger") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers)
            Assume(config.maximumNatural >= 0)
            Assume(IntRange(0, through: config.maximumNatural).contains(config.processCount))
            let Procs: Expr<Set<Int>> = IntRange(1, through: config.processCount)
            let state = State.initially(in: scope,
                num: .value(Dictionary<Int, Int>.mapping(over: Procs) { _ in 0 }),
                flag: .value(Dictionary<Int, Bool>.mapping(over: Procs) { _ in false }))
            Algorithm("Boulanger") {
                Each(Procs, fairness: .weak(excluding: [Action.Label.ncs])) { (selfID: ProcessIdentifier<Int>, scope: ProcessScope) in
                    let unchecked: LocalVariable<Set<Int>> = scope.localVar(initial: Set<Int>())
                    let max: LocalVariable<Int> = scope.localVar(initial: 0)
                    let nxt: LocalVariable<Int> = scope.localVar(initial: 1)
                    let previous: LocalVariable<Int> = scope.localVar(initial: -1)
                    let uncheckeds = unchecked.family(for: Int.self)
                    let maxima = max.family(for: Int.self)
                    let nextMembers = nxt.family(for: Int.self)
                    let previousValues = previous.family(for: Int.self)
                    let domainsOK: Expr<Bool> = state.num.keys == Procs && state.flag.keys == Procs
                        && uncheckeds.keys == Procs && maxima.keys == Procs
                        && nextMembers.keys == Procs && previousValues.keys == Procs
                    let valuesOK: Expr<Bool> = IntRange(0, through: config.maximumNatural).contains(state.num[selfID])
                        && Set<Bool>([false, true]).contains(state.flag[selfID])
                        && unchecked.isSubset(of: Procs)
                        && IntRange(0, through: config.maximumNatural).contains(max)
                        && Procs.contains(nxt)
                        && IntRange(-1, through: config.maximumNatural).contains(previous)
                    let locationOK: Expr<Bool> = At(Action.Label.ncs, selfID) || At(Action.Label.e1, selfID)
                            || At(Action.Label.e2, selfID) || At(Action.Label.e3, selfID)
                            || At(Action.Label.e4, selfID) || At(Action.Label.w1, selfID)
                            || At(Action.Label.w2, selfID) || At(Action.Label.cs, selfID)
                            || At(Action.Label.exit, selfID)
                    let typeOK: Expr<Bool> = domainsOK && valuesOK && locationOK
                    let inactiveTicket: Expr<Bool> = !(At(Action.Label.ncs, selfID) || At(Action.Label.e1, selfID) || At(Action.Label.e2, selfID)) || state.num[selfID] == 0
                    let activeTicket: Expr<Bool> = !(At(Action.Label.e4, selfID) || At(Action.Label.w1, selfID) || At(Action.Label.w2, selfID) || At(Action.Label.cs, selfID)) || state.num[selfID] != 0
                    let choosingFlag: Expr<Bool> = !(At(Action.Label.e2, selfID) || At(Action.Label.e3, selfID)) || state.flag[selfID]
                    let distinctNext: Expr<Bool> = !At(Action.Label.w2, selfID) || nxt != selfID
                    let excludesSelf: Expr<Bool> = !(At(Action.Label.e2, selfID) || At(Action.Label.w1, selfID) || At(Action.Label.w2, selfID)) || !unchecked.contains(selfID)
                    let observedMaximum: Expr<Bool> = !(At(Action.Label.w2, selfID)
                        && ((At(Action.Label.e2, nxt) && !uncheckeds[nxt].contains(selfID)) || At(Action.Label.e3, nxt)))
                        || maxima[nxt] >= state.num[selfID]
                    let localInvariant: Expr<Bool> = inactiveTicket && activeTicket && choosingFlag
                        && distinctNext && excludesSelf && observedMaximum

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
                            With(IntRange(0, through: config.maximumNatural)) { ticket in
                                state.num[selfID].set(ticket.expr)
                                Goto(Action.Label.e3)
                            }
                        } or: {
                            state.num[selfID].set(max + 1)
                        }
                    }

                    Do(Action.Label.e4) {
                        Either {
                            state.flag[selfID].set(!state.flag[selfID])
                            Goto(Action.Label.e4)
                        } or: {
                            state.flag[selfID].set(false)
                            unchecked.set(If(state.num[selfID] == 1,
                                then: IntRange(1, through: selfID - 1), else: Procs.removing(selfID)))
                        }
                    }

                    Do(Action.Label.w1) {
                        If(!unchecked.isEmpty) {
                            With(unchecked) { process in
                                nxt.set(process.expr)
                                Guard(!state.flag[process])
                                previous.set(-1)
                                Goto(Action.Label.w2)
                            }
                        } else: { Goto(Action.Label.cs) }
                    }

                    Do(Action.Label.w2) {
                        If(state.num[nxt] == 0 || state.num[selfID] < state.num[nxt] || (state.num[selfID] == state.num[nxt] && selfID < nxt) || (previous != -1 && state.num[nxt] != previous)) {
                            Let(unchecked.removing(nxt.expr)) { remaining in
                                unchecked.set(remaining.expr)
                                If(remaining.expr.isEmpty) { Goto(Action.Label.cs) } else: { Goto(Action.Label.w1) }
                            }
                        } else: {
                            previous.set(state.num[nxt])
                            Goto(Action.Label.w2)
                        }
                    }

                    Do(Action.Label.cs) { Skip() }

                    Do(Action.Label.exit) {
                        Either {
                            With(IntRange(0, through: config.maximumNatural)) { ticket in
                                state.num[selfID].set(ticket.expr)
                                Goto(Action.Label.exit)
                            }
                        } or: {
                            state.num[selfID].set(0)
                            Goto(Action.Label.ncs)
                        }
                    }

                    Invariant("TypeOK") { typeOK }
                    Invariant("Inv") {
                        typeOK
                            && localInvariant
                            && Procs.allSatisfy { (other: WithValue<Int>) -> Expr<Bool> in
                                let passedMember: Expr<Bool> = (At(Action.Label.w1, selfID) || At(Action.Label.w2, selfID))
                                    && !unchecked.contains(other) && other != selfID
                                let nextCompeting = At(Action.Label.e4, nxt) || At(Action.Label.w1, nxt)
                                    || At(Action.Label.w2, nxt) || At(Action.Label.cs, nxt)
                                let changedTicket = At(Action.Label.w2, selfID) && previous != -1
                                    && previous != state.num[nxt] && nextCompeting && other == nxt
                                let criticalMember = At(Action.Label.cs, selfID) && other != selfID
                                let requiresBefore = passedMember || changedTicket || criticalMember
                                let idle = At(Action.Label.ncs, other) || At(Action.Label.e1, other) || At(Action.Label.exit, other)
                                let laterMaximum = maxima[other] >= state.num[selfID]
                                    || (other > selfID && maxima[other] + 1 == state.num[selfID])
                                let scanning = At(Action.Label.e2, other)
                                    && (uncheckeds[other].contains(selfID) || laterMaximum)
                                let choosing = At(Action.Label.e3, other) && laterMaximum
                                let waiting = At(Action.Label.w1, other) || At(Action.Label.w2, other)
                                let laterTicket = state.num[selfID] < state.num[other]
                                    || (state.num[selfID] == state.num[other] && selfID < other)
                                let competing = (At(Action.Label.e4, other) || waiting) && laterTicket
                                    && (!waiting || uncheckeds[other].contains(selfID))
                                let firstTicket = state.num[selfID] == 1 && selfID < other
                                let before = state.num[selfID] > 0 && (idle || scanning || choosing || competing || firstTicket)
                                return !requiresBefore || before
                            }
                    }
                }

                StateConstraint(Procs.allSatisfy { process in state.num[process] < config.maximumNatural })
                Invariant("MutualExclusion") {
                    Procs.allSatisfy { first in
                        Procs.allSatisfy { second in
                            first == second || !(At(Action.Label.cs, first) && At(Action.Label.cs, second))
                        }
                    }
                }
            }
        }
    }
}

package enum BoulangerChecks {
    package typealias Run = BoulangerModel.Machine.ValidationScenario

    package static let mcBoulanger = run("MCBoulanger", .init(processCount: 3, maximumNatural: 3))
    package static let oneProcess = run("OneProcess", .init(processCount: 1, maximumNatural: 1))

    private static func run(_ name: String, _ configuration: BoulangerModel.Configuration) -> Run {
        .run(name, configuration: configuration,
             checking: [.MutualExclusion, .TypeOK, .Inv])
    }
}
