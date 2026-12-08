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

    package struct Configuration {
        @TLAName("CarsRight") package let rightLane: FormalSet<Car>
        @TLAName("CarsLeft") package let leftLane: FormalSet<Car>
        @TLAName("Bridge") package let bridge: Set<Int>
        @TLAName("Positions") package let positions: Set<Int>
    }

    package struct State {
        @TLAName("Location") package var location: FormalDictionary<Car, Int>
        @TLAName("WaitingBeforeBridge") package var waiting: [Car]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("MoveOutsideBridge") case moveOutsideBridge(car: Car)
        @TLAName("MoveInsideBridge") case moveInsideBridge(car: Car)
        @TLAName("EnterBridge") case enterBridge
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SingleLaneBridge") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals, .finiteSets, .sequences)
            let cars = config.rightLane.union(config.leftLane)
            let firstPosition = Select(from: config.positions) { candidate in
                config.positions.allSatisfy { position in candidate <= position }
            }
            let lastPosition = Select(from: config.positions) { candidate in
                config.positions.allSatisfy { position in candidate >= position }
            }
            let bridgeStart = Select(from: config.bridge) { candidate in
                config.bridge.allSatisfy { position in candidate <= position }
            }
            let bridgeEnd = Select(from: config.bridge) { candidate in
                config.bridge.allSatisfy { position in candidate >= position }
            }

            Assume(config.rightLane.allSatisfy { car in !config.leftLane.contains(car) } && !cars.isEmpty)
            Assume(firstPosition < bridgeStart && lastPosition > bridgeEnd && config.bridge.count < config.positions.count)
            let waitingCars = config.rightLane.filter { _ in lastPosition - bridgeEnd == 1 }
                .union(config.leftLane.filter { _ in bridgeStart - firstPosition == 1 })
            FormalDefinition("FirstWaitingCar", taking: FormalSet<Car>.self) { remaining -> Expr<Car> in
                // Upstream CHOOSE admits any waiting car when several arrive together.
                Select(from: remaining) { _ in true }
            }
            let initialQueue = LetRec("SeqFromSet", taking: FormalSet<Car>.self,
                { (queue: LocalRecursion<FormalSet<Car>, [Car]>, remaining: WithValue<FormalSet<Car>>) in
                    If(remaining.isEmpty, then: [Car](),
                       else: queue(remaining.removing(FormalCall(as: Car.self, "FirstWaitingCar", remaining)))
                           .prepending(FormalCall(as: Car.self, "FirstWaitingCar", remaining)))
                }, in: { queue in queue(waitingCars) })

            let state = State.initially(in: scope,
                location: .value(FormalDictionary<Car, Int>.mapping(over: cars) { car in
                    If(config.rightLane.contains(car), then: lastPosition, else: firstPosition)
                }),
                waiting: .value(initialQueue))
            let carsOnBridge = cars.filter { car in config.bridge.contains(state.location[car]) }

            let moveOutside = Do(Action.Label.moveOutsideBridge, over: cars) { car in
                let next = If(config.rightLane.contains(car),
                    then: If(state.location[car] > firstPosition, then: state.location[car] - 1, else: lastPosition),
                    else: If(state.location[car] < lastPosition, then: state.location[car] + 1, else: firstPosition))
                Guard(!config.bridge.contains(next))
                If(config.rightLane.contains(car) && next == bridgeEnd + 1
                    || config.leftLane.contains(car) && next == bridgeStart - 1) {
                    state.waiting.append(car)
                }
                state.location[car].set(next)
            }

            let moveInside = Do(Action.Label.moveInsideBridge, over: cars) { car in
                let next = If(config.rightLane.contains(car),
                    then: If(state.location[car] > firstPosition, then: state.location[car] - 1, else: lastPosition),
                    else: If(state.location[car] < lastPosition, then: state.location[car] + 1, else: firstPosition))
                Guard(carsOnBridge.contains(car)
                    && cars.allSatisfy { other in state.location[other] != next })
                If(config.rightLane.contains(car) && next == bridgeEnd + 1
                    || config.leftLane.contains(car) && next == bridgeStart - 1) {
                    state.waiting.append(car)
                }
                state.location[car].set(next)
            }

            let enterBridge = Do(Action.Label.enterBridge, when: state.waiting.count > 0) {
                let car = state.waiting.head()
                let next = If(config.rightLane.contains(car),
                    then: If(state.location[car] > firstPosition, then: state.location[car] - 1, else: lastPosition),
                    else: If(state.location[car] < lastPosition, then: state.location[car] + 1, else: firstPosition))
                let canFollow = !carsOnBridge.contains(car)
                    && carsOnBridge.allSatisfy { other in
                        config.rightLane.contains(other) == config.rightLane.contains(car)
                    }
                    && cars.allSatisfy { other in state.location[other] != next }
                Guard(carsOnBridge.isEmpty || canFollow)
                state.location[car].set(next)
                state.waiting.set(state.waiting.tail())
            }

            WeakFairness(each: moveOutside)
            WeakFairness(each: moveInside)
            WeakFairness(enterBridge)

            Invariant("Invariants") {
                cars.allSatisfy { first in
                    cars.allSatisfy { second in
                        !(config.bridge.contains(state.location[first])
                            && state.location[first] == state.location[second]) || first == second
                    }
                }
                carsOnBridge.count < config.bridge.count + 1
                config.rightLane.allSatisfy { right in
                    config.leftLane.allSatisfy { left in
                        !(config.bridge.contains(state.location[right]) && config.bridge.contains(state.location[left]))
                    }
                }
            }
            Invariant("TypeOK") {
                Functions(from: cars, to: config.positions).contains(state.location)
                    && state.waiting.count <= cars.count
            }

            Temporal("CarsInBridgeExitBridge", forEach: cars) { car in
                .leadsTo(config.bridge.contains(state.location[car]), !config.bridge.contains(state.location[car]))
            }
            Temporal("CarsEnterBridge", forEach: cars) { car in
                .leadsTo(!config.bridge.contains(state.location[car]), config.bridge.contains(state.location[car]))
            }
        }
    }
}

package enum SingleLaneBridgeChecks {
    package typealias Run = SingleLaneBridgeModel.Machine.ValidationScenario

    package static let mc = run("MC", .init(rightLane: [.rightOne, .rightTwo], leftLane: [.leftOne, .leftTwo],
                                            bridge: [4, 5], positions: [1, 2, 3, 4, 5, 6, 7, 8]))
    package static let adjacentLanes = run("AdjacentLanes", .init(rightLane: [.rightOne], leftLane: [.leftOne],
                                                                  bridge: [2], positions: [1, 2, 3]))

    package static let swappedLanes = run("SwappedLanes", .init(rightLane: [.leftOne], leftLane: [.rightOne],
                                                                bridge: [2], positions: [1, 2, 3]))
    package static let rightApproach = run("RightApproach", .init(rightLane: [.rightOne], leftLane: [.leftOne],
                                                                 bridge: [3], positions: [1, 2, 3, 4]))

    // Must-fail check for TypeOK (Location \in [Cars -> Positions]); no published scenario selects it.
    // The upstream ASSUMEs do not require Positions to be contiguous. With Positions = {1, 3, 4} and
    // Bridge = {3}, l1 starts at StartPos = 1, and MoveOutsideBridge moves it to LMove(1) = 2, which is
    // not in Positions.
    package static let gappedPositions: Run = .run("GappedPositions",
        configuration: .init(rightLane: [.rightOne], leftLane: [.leftOne], bridge: [3], positions: [1, 3, 4]),
        checking: [], expectingViolations: [.TypeOK], deadlock: nil)

    private static func run(_ name: String, _ configuration: SingleLaneBridgeModel.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.Invariants, .CarsInBridgeExitBridge, .CarsEnterBridge])
    }
}
