// Vehicles enter, cross, and leave a bridge where opposing traffic shares one lane.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SingleLaneBridge/SingleLaneBridge.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/SingleLaneBridge/SingleLaneBridge.tla, MC.tla, MC.cfg.
@TLAName("SingleLaneBridge") @TLAModel
package struct SingleLaneBridgeModel {
    package enum Car: String, CaseIterable {
        case rightOne = "r1", rightTwo = "r2", leftOne = "l1", leftTwo = "l2"
    }

    @TLAName("CarsRight") package let rightLane: Set<Car>
    @TLAName("CarsLeft") package let leftLane: Set<Car>
    @TLAName("Bridge") package let bridge: Set<Int>
    @TLAName("Positions") package let positions: Set<Int>

    @TLAName("Location") private(set) package var location: [Car: Int]
    @TLAName("WaitingBeforeBridge") private(set) package var waiting: [Car]

    var cars: Set<Car> { rightLane.union(leftLane) }
    var firstPosition: Int { Self.first(positions) }
    var lastPosition: Int { Self.last(positions) }
    var bridgeStart: Int { Self.first(bridge) }
    var bridgeEnd: Int { Self.last(bridge) }
    var carsOnBridge: Set<Car> { cars.filter { car in bridge.contains(location[car]!) } }

    init(rightLane: Set<Car>, leftLane: Set<Car>, bridge: Set<Int>, positions: Set<Int>) {
        self.rightLane = rightLane
        self.leftLane = leftLane
        self.bridge = bridge
        self.positions = positions
        location = Dictionary(uniqueKeysWithValues: rightLane.union(leftLane).map { car in
            (car, rightLane.contains(car) ? Self.last(positions) : Self.first(positions))
        })
        waiting = Self.sequence(of: rightLane.filter { _ in Self.last(positions) - Self.last(bridge) == 1 }
            .union(leftLane.filter { _ in Self.first(bridge) - Self.first(positions) == 1 }))
    }

    static func first(_ positions: Set<Int>) -> Int {
        #choose(from: positions) { candidate in positions.allSatisfy { position in candidate <= position } }
    }

    static func last(_ positions: Set<Int>) -> Int {
        #choose(from: positions) { candidate in positions.allSatisfy { position in candidate >= position } }
    }

    @TLAName("FirstWaitingCar") static func anyCar(_ members: Set<Car>) -> Car { #choose(from: members) { _ in true } }

    @TLAName("SeqFromSet") static func sequence(of members: Set<Car>) -> [Car] {
        func queue(_ remaining: Set<Car>) -> [Car] {
            guard !remaining.isEmpty else { return [] }
            let car = anyCar(remaining)
            return [car] + queue(remaining.subtracting(Set([car])))
        }
        return queue(members)
    }

    static func nextPosition(_ position: Int, _ right: Bool, _ first: Int, _ last: Int) -> Int {
        right ? (position > first ? position - 1 : last) : (position < last ? position + 1 : first)
    }

    @Assumption var nonemptyDisjointLanes: Bool {
        rightLane.allSatisfy { car in !leftLane.contains(car) } && !cars.isEmpty
    }
    @Assumption var spaceAroundBridge: Bool {
        firstPosition < bridgeStart && lastPosition > bridgeEnd && bridge.count < positions.count
    }

    @Fair(.each) @TLAName("MoveOutsideBridge") @Action
    mutating func moveOutsideBridge(@In(\Self.cars) car: Car) throws {
        let next = Self.nextPosition(location[car]!, rightLane.contains(car), firstPosition, lastPosition)
        try #when(!bridge.contains(next))
        if rightLane.contains(car) && next == bridgeEnd + 1 || leftLane.contains(car) && next == bridgeStart - 1 {
            waiting.append(car)
        }
        location[car] = next
    }

    @Fair(.each) @TLAName("MoveInsideBridge") @Action
    mutating func moveInsideBridge(@In(\Self.cars) car: Car) throws {
        let next = Self.nextPosition(location[car]!, rightLane.contains(car), firstPosition, lastPosition)
        try #when(carsOnBridge.contains(car) && cars.allSatisfy { other in location[other]! != next })
        if rightLane.contains(car) && next == bridgeEnd + 1 || leftLane.contains(car) && next == bridgeStart - 1 {
            waiting.append(car)
        }
        location[car] = next
    }

    @Fair @TLAName("EnterBridge") @Action mutating func enterBridge() throws {
        try #when(!waiting.isEmpty)
        let car = waiting[0]
        let next = Self.nextPosition(location[car]!, rightLane.contains(car), firstPosition, lastPosition)
        let canFollow = !carsOnBridge.contains(car)
            && carsOnBridge.allSatisfy { other in rightLane.contains(other) == rightLane.contains(car) }
            && cars.allSatisfy { other in location[other]! != next }
        try #when(carsOnBridge.isEmpty || canFollow)
        location[car] = next
        waiting = Array(waiting.dropFirst())
    }

    @TLAName("Invariants") @Invariant var safeCrossing: Bool {
        cars.allSatisfy { first in cars.allSatisfy { second in
            !(bridge.contains(location[first]!) && location[first]! == location[second]!) || first == second
        } } && carsOnBridge.count < bridge.count + 1
            && rightLane.allSatisfy { right in leftLane.allSatisfy { left in
                !(bridge.contains(location[right]!) && bridge.contains(location[left]!))
            } }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(location.keys) == cars && cars.allSatisfy { car in positions.contains(location[car]!) } && waiting.count <= cars.count
    }

    @TLAName("CarsInBridgeExitBridge") @Temporal func carsExitBridge(@In(\Self.cars) car: Car) -> TemporalProperty {
        .leadsTo(bridge.contains(location[car]!), !bridge.contains(location[car]!))
    }

    @TLAName("CarsEnterBridge") @Temporal func carsEnterBridge(@In(\Self.cars) car: Car) -> TemporalProperty {
        .leadsTo(!bridge.contains(location[car]!), bridge.contains(location[car]!))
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
