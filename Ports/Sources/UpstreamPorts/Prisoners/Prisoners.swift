// Prisoners signal visits with two switches so a designated counter can count the group.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/Prisoners/Prisoners.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/Prisoners/Prisoners.tla, Prisoners.cfg.
@TLAModel
package enum PrisonersModel {
    package enum PrisonerID: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case p1, p2, p3, p4

        package static var defaultValue: Self { .p1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct State {
        package var switchAUp: Bool
        package var switchBUp: Bool
        package var timesSwitched: FormalDictionary<PrisonerID, Int>
        package var count: Int = 0
    }

    package enum Action: Hashable, Sendable {
        @TLAName("CounterStep") case countSignalOrFlipSwitchB
        @TLAName("NonCounterStep") case signalCounterOrFlipSwitchB(prisoner: PrisonerID)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "Prisoners") { (scope: SpecificationScope) in
            Extends(.naturals, .finiteSets)
            let prisoners = scope.parameter(tlaName: "Prisoner", as: Set<PrisonerID>.self,
                in: Subsets(of: Set<PrisonerID>([.p1, .p2, .p3, .p4])))
            let designatedCounter = scope.parameter(tlaName: "Counter", as: PrisonerID.self, in: PrisonerID.all)
            Assume(prisoners.contains(designatedCounter) && prisoners.count > 1)
            let otherPrisoners = prisoners.removing(designatedCounter)
            let state = State.initially(in: scope,
                switchAUp: .oneOf(Bool.all),
                switchBUp: .oneOf(Bool.all),
                timesSwitched: .value(FormalDictionary<PrisonerID, Int>.mapping(over: otherPrisoners) { _ in 0 }))

            let countSignalOrFlipSwitchB = Do(Action.Label.countSignalOrFlipSwitchB) {
                If(state.switchAUp) {
                    state.switchAUp.set(false)
                    state.count += 1
                } else: {
                    state.switchBUp.set(!state.switchBUp)
                }
            }
            let signalCounterOrFlipSwitchB = Do(Action.Label.signalCounterOrFlipSwitchB, over: otherPrisoners) { prisoner in
                If(!state.switchAUp && state.timesSwitched[prisoner] < 2) {
                    state.switchAUp.set(true)
                    state.timesSwitched[prisoner] += 1
                } else: {
                    state.switchBUp.set(!state.switchBUp)
                }
            }

            WeakFairness(countSignalOrFlipSwitchB)
            WeakFairness(each: signalCounterOrFlipSwitchB)

            let done = state.count == 2 * (prisoners.count - 1)
            Invariant("TypeOK") {
                Bool.all.contains(state.switchAUp)
                    && Bool.all.contains(state.switchBUp)
                    && Functions(from: otherPrisoners, to: IntRange(0, through: 2)).contains(state.timesSwitched)
                    && IntRange(0, through: 2 * prisoners.count - 1).contains(state.count)
            }
            Invariant("CountInvariant") {
                let total = LetRec("sum", over: Subsets(of: otherPrisoners), taking: Set<PrisonerID>.self,
                    { sum, remaining in
                        If(remaining.isEmpty, then: 0, else:
                            state.timesSwitched[Select(from: remaining) { _ in true }]
                                + sum(remaining.removing(Select(from: remaining) { _ in true })))
                    }, in: { sum in sum(otherPrisoners) })
                let oneIfUp = If(state.switchAUp, then: 1, else: 0)
                SetExpr<Int>.literal(total - oneIfUp, total - oneIfUp + 1).contains(state.count)
            }
            Temporal("Safety", .always(!done || otherPrisoners.allSatisfy { prisoner in
                state.timesSwitched[prisoner] > 0
            }))
            Eventually("Liveness", done)
        }
    }
}

package enum PrisonersChecks {
    package typealias Run = PrisonersModel.Machine.ValidationScenario

    package static var prisoners: Run {
        get throws {
            try .run("Prisoners",
                     configuration: .init(prisoners: [.p1, .p2, .p3, .p4], designatedCounter: .p1),
                     checking: [.TypeOK, .CountInvariant, .Safety, .Liveness])
        }
    }
}
