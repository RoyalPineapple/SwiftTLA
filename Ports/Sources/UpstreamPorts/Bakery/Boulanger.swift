// This bakery-algorithm variant coordinates entry to the critical section using shared ticket
// information.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/Bakery-Boulangerie/Boulanger.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum BoulangerModel {
    private enum Label: String, CaseIterable {
        case ncs, e1, e2, e3, e4, w1, w2, cs, exit
    }

    package static var spec: TLASpec {
        #spec("Boulanger") { scope in
            Extends(.integers)
            let N = scope.parameter(as: Int.self, in: 1...3)
            let MaxNat = scope.parameter(as: Int.self, in: 1...3)
            let _ = MaxNat
            let Procs: Expr<Set<Int>> = IntRange(1, through: N)
            Assume(IntRange(0, through: MaxNat).contains(N))
            Algorithm("Boulanger") { scope in
                let num: SharedVariable<[Int: Int]> = scope.sharedVar(initial: Dictionary<Int, Int>.mapping(over: Procs) { _ in 0 })
                let flag: SharedVariable<[Int: Bool]> = scope.sharedVar(initial: Dictionary<Int, Bool>.mapping(over: Procs) { _ in false })

                Each(Procs, fairness: .weak(excluding: [Label.ncs])) { (selfID: ProcessIdentifier<Int>, scope: ProcessScope) in
                    let unchecked: LocalVariable<Set<Int>> = scope.localVar(initial: Set<Int>())
                    let max: LocalVariable<Int> = scope.localVar(initial: 0)
                    let nxt: LocalVariable<Int> = scope.localVar(initial: 1)
                    let previous: LocalVariable<Int> = scope.localVar(initial: -1)
                    let uncheckeds = unchecked.family(for: Int.self)
                    let maxima = max.family(for: Int.self)
                    let nextMembers = nxt.family(for: Int.self)
                    let previousValues = previous.family(for: Int.self)
                    let domainsOK: Expr<Bool> = num.keys == Procs && flag.keys == Procs
                        && uncheckeds.keys == Procs && maxima.keys == Procs
                        && nextMembers.keys == Procs && previousValues.keys == Procs
                    let valuesOK: Expr<Bool> = IntRange(0, through: MaxNat).contains(num[selfID])
                        && Set<Bool>([false, true]).contains(flag[selfID])
                        && unchecked.isSubset(of: Procs)
                        && IntRange(0, through: MaxNat).contains(max)
                        && Procs.contains(nxt)
                        && IntRange(-1, through: MaxNat).contains(previous)
                    let locationOK: Expr<Bool> = At(Label.ncs, selfID) || At(Label.e1, selfID)
                            || At(Label.e2, selfID) || At(Label.e3, selfID)
                            || At(Label.e4, selfID) || At(Label.w1, selfID)
                            || At(Label.w2, selfID) || At(Label.cs, selfID)
                            || At(Label.exit, selfID)
                    let typeOK: Expr<Bool> = domainsOK && valuesOK && locationOK
                    let inactiveTicket: Expr<Bool> = !(At(Label.ncs, selfID) || At(Label.e1, selfID) || At(Label.e2, selfID)) || num[selfID] == 0
                    let activeTicket: Expr<Bool> = !(At(Label.e4, selfID) || At(Label.w1, selfID) || At(Label.w2, selfID) || At(Label.cs, selfID)) || num[selfID] != 0
                    let choosingFlag: Expr<Bool> = !(At(Label.e2, selfID) || At(Label.e3, selfID)) || flag[selfID]
                    let distinctNext: Expr<Bool> = !At(Label.w2, selfID) || nxt != selfID
                    let excludesSelf: Expr<Bool> = !(At(Label.e2, selfID) || At(Label.w1, selfID) || At(Label.w2, selfID)) || !unchecked.contains(selfID)
                    let observedMaximum: Expr<Bool> = !(At(Label.w2, selfID)
                        && ((At(Label.e2, nxt) && !uncheckeds[nxt].contains(selfID)) || At(Label.e3, nxt)))
                        || maxima[nxt] >= num[selfID]
                    let localInvariant: Expr<Bool> = inactiveTicket && activeTicket && choosingFlag
                        && distinctNext && excludesSelf && observedMaximum

                    Do(Label.ncs) { Skip() }

                    Do(Label.e1) {
                        Either {
                            flag[selfID].set(!flag[selfID])
                            Goto(Label.e1)
                        } or: {
                            flag[selfID].set(true)
                            unchecked.set(Procs.removing(selfID))
                            max.set(0)
                        }
                    }

                    While(Label.e2, !unchecked.isEmpty) {
                        With(unchecked) { process in
                            unchecked.remove(process)
                            If(num[process] > max) { max.set(num[process]) }
                        }
                    }

                    Do(Label.e3) {
                        Either {
                            With(IntRange(0, through: MaxNat)) { ticket in
                                num[selfID].set(ticket.expr)
                                Goto(Label.e3)
                            }
                        } or: {
                            num[selfID].set(max + 1)
                        }
                    }

                    Do(Label.e4) {
                        Either {
                            flag[selfID].set(!flag[selfID])
                            Goto(Label.e4)
                        } or: {
                            flag[selfID].set(false)
                            unchecked.set(If(num[selfID] == 1,
                                then: IntRange(1, through: selfID - 1), else: Procs.removing(selfID)))
                        }
                    }

                    Do(Label.w1) {
                        If(!unchecked.isEmpty) {
                            With(unchecked) { process in
                                nxt.set(process.expr)
                                Guard(!flag[process])
                                previous.set(-1)
                                Goto(Label.w2)
                            }
                        } else: { Goto(Label.cs) }
                    }

                    Do(Label.w2) {
                        If(num[nxt] == 0 || num[selfID] < num[nxt] || (num[selfID] == num[nxt] && selfID < nxt) || (previous != -1 && num[nxt] != previous)) {
                            Let(unchecked.removing(nxt.expr)) { remaining in
                                unchecked.set(remaining.expr)
                                If(remaining.expr.isEmpty) { Goto(Label.cs) } else: { Goto(Label.w1) }
                            }
                        } else: {
                            previous.set(num[nxt])
                            Goto(Label.w2)
                        }
                    }

                    Do(Label.cs) { Skip() }

                    Do(Label.exit) {
                        Either {
                            With(IntRange(0, through: MaxNat)) { ticket in
                                num[selfID].set(ticket.expr)
                                Goto(Label.exit)
                            }
                        } or: {
                            num[selfID].set(0)
                            Goto(Label.ncs)
                        }
                    }

                    Invariant("TypeOK") { typeOK }
                    Invariant("Inv") {
                        typeOK
                            && localInvariant
                            && Procs.allSatisfy { (other: WithValue<Int>) -> Expr<Bool> in
                                let passedMember: Expr<Bool> = (At(Label.w1, selfID) || At(Label.w2, selfID))
                                    && !unchecked.contains(other) && other != selfID
                                let nextCompeting = At(Label.e4, nxt) || At(Label.w1, nxt)
                                    || At(Label.w2, nxt) || At(Label.cs, nxt)
                                let changedTicket = At(Label.w2, selfID) && previous != -1
                                    && previous != num[nxt] && nextCompeting && other == nxt
                                let criticalMember = At(Label.cs, selfID) && other != selfID
                                let requiresBefore = passedMember || changedTicket || criticalMember
                                let idle = At(Label.ncs, other) || At(Label.e1, other) || At(Label.exit, other)
                                let laterMaximum = maxima[other] >= num[selfID]
                                    || (other > selfID && maxima[other] + 1 == num[selfID])
                                let scanning = At(Label.e2, other)
                                    && (uncheckeds[other].contains(selfID) || laterMaximum)
                                let choosing = At(Label.e3, other) && laterMaximum
                                let waiting = At(Label.w1, other) || At(Label.w2, other)
                                let laterTicket = num[selfID] < num[other]
                                    || (num[selfID] == num[other] && selfID < other)
                                let competing = (At(Label.e4, other) || waiting) && laterTicket
                                    && (!waiting || uncheckeds[other].contains(selfID))
                                let firstTicket = num[selfID] == 1 && selfID < other
                                let before = num[selfID] > 0 && (idle || scanning || choosing || competing || firstTicket)
                                return !requiresBefore || before
                            }
                    }
                }

                StateConstraint(Procs.allSatisfy { process in num[process] < MaxNat })
                Invariant("MutualExclusion") {
                    Procs.allSatisfy { first in
                        Procs.allSatisfy { second in
                            first == second || !(At(Label.cs, first) && At(Label.cs, second))
                        }
                    }
                }
            }
        }
    }
}

package enum BoulangerChecks {
    package typealias Run = BoulangerModel.Machine.ValidationScenario

    package static var mcBoulanger: Run {
        get throws {
            try .run("MCBoulanger",
                     configuration: .init(N: 3, MaxNat: 3),
                     checking: [.MutualExclusion, .TypeOK, .Inv])
        }
    }

    package static var scenarios: [Run] { get throws { try [mcBoulanger] } }
}
