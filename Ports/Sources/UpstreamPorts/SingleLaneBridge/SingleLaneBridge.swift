// Vehicles enter, cross, and leave a bridge where opposing traffic shares one lane.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SingleLaneBridge/SingleLaneBridge.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/SingleLaneBridge/SingleLaneBridge.tla, MC.tla, MC.cfg.
@TLAModel
package enum SingleLaneBridgeModel {
    package enum Car: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case rightOne = "r1"
        case rightTwo = "r2"
        case leftOne = "l1"
        case leftTwo = "l2"

        package static var defaultValue: Self { .rightOne }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .string(rawValue) }
    }

    package struct State {
        package var Location: FormalDictionary<Car, Int>
        package var WaitingBeforeBridge: [Car]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("MoveOutsideBridge") case moveOutsideBridge(car: Car)
        @TLAName("MoveInsideBridge") case moveInsideBridge(car: Car)
        @TLAName("EnterBridge") case enterBridge
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SingleLaneBridge") { (scope: SpecificationScope) in
            Extends(.naturals, .finiteSets, .sequences)
            let CarsRight = scope.parameter(as: Set<Car>.self,
                in: Set<Set<Car>>([Set([.rightOne, .rightTwo])]))
            let CarsLeft = scope.parameter(as: Set<Car>.self,
                in: Set<Set<Car>>([Set([.leftOne, .leftTwo])]))
            let Bridge = scope.parameter(as: Set<Int>.self,
                in: Set<Set<Int>>([Set([4, 5])]))
            let Positions = scope.parameter(as: Set<Int>.self,
                in: Set<Set<Int>>([Set([1, 2, 3, 4, 5, 6, 7, 8])]))
            let Cars = CarsRight.union(CarsLeft)
            let StartPos = Select(from: Positions) { candidate in
                Positions.allSatisfy { position in candidate <= position }
            }
            let EndPos = Select(from: Positions) { candidate in
                Positions.allSatisfy { position in candidate >= position }
            }
            let StartBridge = Select(from: Bridge) { candidate in
                Bridge.allSatisfy { position in candidate <= position }
            }
            let EndBridge = Select(from: Bridge) { candidate in
                Bridge.allSatisfy { position in candidate >= position }
            }

            let state = State.initially(in: scope,
                Location: .value(FormalDictionary<Car, Int>.mapping(over: Cars) { car in
                    If(CarsRight.contains(car), then: EndPos, else: StartPos)
                }),
                WaitingBeforeBridge: .value(Array<Car>([])))
            let CarsInBridge = Cars.filter { car in Bridge.contains(state.Location[car]) }

            let moveOutside = Do(Action.Label.moveOutsideBridge, over: Cars) { car in
                let next = If(CarsRight.contains(car),
                    then: If(state.Location[car] > StartPos, then: state.Location[car] - 1, else: EndPos),
                    else: If(state.Location[car] < EndPos, then: state.Location[car] + 1, else: StartPos))
                Guard(!Bridge.contains(next))
                If(CarsRight.contains(car) && next == EndBridge + 1
                    || CarsLeft.contains(car) && next == StartBridge - 1) {
                    state.WaitingBeforeBridge.append(car)
                }
                state.Location[car].set(next)
            }

            let moveInside = Do(Action.Label.moveInsideBridge, over: Cars) { car in
                let next = If(CarsRight.contains(car),
                    then: If(state.Location[car] > StartPos, then: state.Location[car] - 1, else: EndPos),
                    else: If(state.Location[car] < EndPos, then: state.Location[car] + 1, else: StartPos))
                Guard(CarsInBridge.contains(car)
                    && Cars.allSatisfy { other in state.Location[other] != next })
                If(CarsRight.contains(car) && next == EndBridge + 1
                    || CarsLeft.contains(car) && next == StartBridge - 1) {
                    state.WaitingBeforeBridge.append(car)
                }
                state.Location[car].set(next)
            }

            let enterBridge = Do(Action.Label.enterBridge, when: state.WaitingBeforeBridge.count > 0) {
                let car = state.WaitingBeforeBridge.head()
                let next = If(CarsRight.contains(car),
                    then: If(state.Location[car] > StartPos, then: state.Location[car] - 1, else: EndPos),
                    else: If(state.Location[car] < EndPos, then: state.Location[car] + 1, else: StartPos))
                let canFollow = !CarsInBridge.contains(car)
                    && CarsInBridge.allSatisfy { other in
                        CarsRight.contains(other) == CarsRight.contains(car)
                    }
                    && Cars.allSatisfy { other in state.Location[other] != next }
                Guard(CarsInBridge.isEmpty || canFollow)
                state.Location[car].set(next)
                state.WaitingBeforeBridge.set(state.WaitingBeforeBridge.tail())
            }

            WeakFairness(each: moveOutside)
            WeakFairness(each: moveInside)
            WeakFairness(enterBridge)

            Invariant("Invariants") {
                Cars.allSatisfy { first in
                    Cars.allSatisfy { second in
                        !(Bridge.contains(state.Location[first])
                            && state.Location[first] == state.Location[second]) || first == second
                    }
                }
                CarsInBridge.count < Bridge.count + 1
                CarsRight.allSatisfy { right in
                    CarsLeft.allSatisfy { left in
                        !(Bridge.contains(state.Location[right]) && Bridge.contains(state.Location[left]))
                    }
                }
            }
            Invariant("TypeOK") {
                Functions(from: Cars, to: Positions).contains(state.Location)
                    && state.WaitingBeforeBridge.count <= Cars.count
            }

            Temporal("CarsInBridgeExitBridge", .all([
                Bridge.contains(state.Location[Car.rightOne]).leadsTo(!Bridge.contains(state.Location[Car.rightOne])),
                Bridge.contains(state.Location[Car.rightTwo]).leadsTo(!Bridge.contains(state.Location[Car.rightTwo])),
                Bridge.contains(state.Location[Car.leftOne]).leadsTo(!Bridge.contains(state.Location[Car.leftOne])),
                Bridge.contains(state.Location[Car.leftTwo]).leadsTo(!Bridge.contains(state.Location[Car.leftTwo])),
            ]))
            Temporal("CarsEnterBridge", .all([
                (!Bridge.contains(state.Location[Car.rightOne])).leadsTo(Bridge.contains(state.Location[Car.rightOne])),
                (!Bridge.contains(state.Location[Car.rightTwo])).leadsTo(Bridge.contains(state.Location[Car.rightTwo])),
                (!Bridge.contains(state.Location[Car.leftOne])).leadsTo(Bridge.contains(state.Location[Car.leftOne])),
                (!Bridge.contains(state.Location[Car.leftTwo])).leadsTo(Bridge.contains(state.Location[Car.leftTwo])),
            ]))
        }
    }
}

package enum SingleLaneBridgeChecks {
    package typealias Run = SingleLaneBridgeModel.Machine.ValidationScenario

    package static var mc: Run {
        get throws {
            try .run("MC",
                     configuration: .init(CarsRight: [.rightOne, .rightTwo], CarsLeft: [.leftOne, .leftTwo], Bridge: [4, 5], Positions: [1, 2, 3, 4, 5, 6, 7, 8]),
                     checking: [.Invariants, .CarsInBridgeExitBridge, .CarsEnterBridge])
        }
    }
}
