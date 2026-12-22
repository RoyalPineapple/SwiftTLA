// Vehicles enter, cross, and leave a bridge where opposing traffic shares one lane.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SingleLaneBridge/SingleLaneBridge.tla
// The published configuration is MC.tla with MC.cfg.

import SwiftTLA
import SwiftTLAMacros

@TLAName("SingleLaneBridge") @TLAModel
package struct SingleLaneBridgeModel {
    package enum Car: String, CaseIterable {
        case rightOne = "r1", rightTwo = "r2", leftOne = "l1", leftTwo = "l2"
    }

    @TLAName("CarsRight") package let rightLane: Set<Car>
    @TLAName("CarsLeft") package let leftLane: Set<Car>
    @TLAName("Bridge") package let bridge: Set<Int>
    @TLAName("Positions") package let positions: Set<Int>

    @TLAName("Location") private(set) package var location: TotalMap<Car, Int>
    @TLAName("WaitingBeforeBridge") private(set) package var waiting: [Car]

    var cars: Set<Car> { rightLane.union(leftLane) }
    var firstPosition: Int { Self.first(positions) }
    var lastPosition: Int { Self.last(positions) }
    var bridgeStart: Int { Self.first(bridge) }
    var bridgeEnd: Int { Self.last(bridge) }
    var carsOnBridge: Set<Car> { cars.filter { car in bridge.contains(location[car]) } }

    init(rightLane: Set<Car>, leftLane: Set<Car>, bridge: Set<Int>, positions: Set<Int>) {
        self.rightLane = rightLane
        self.leftLane = leftLane
        self.bridge = bridge
        self.positions = positions
        location = TotalMap(keys: rightLane.union(leftLane)) { car in
            rightLane.contains(car) ? Self.last(positions) : Self.first(positions)
        }
        waiting = Self.sequence(of: rightLane.filter { _ in Self.last(positions) - Self.last(bridge) == 1 }
            .union(leftLane.filter { _ in Self.first(bridge) - Self.first(positions) == 1 }))
    }

    static func first(_ positions: Set<Int>) -> Int {
        #choose(from: positions) { position in positions.allSatisfy { position <= $0 } }
    }

    static func last(_ positions: Set<Int>) -> Int {
        #choose(from: positions) { position in positions.allSatisfy { position >= $0 } }
    }

    @TLAName("FirstWaitingCar") static func anyCar(_ members: Set<Car>) -> Car { #choose(from: members) { _ in true } }

    @TLAName("SeqFromSet") static func sequence(of members: Set<Car>) -> [Car] {
        func queue(_ remaining: Set<Car>) -> [Car] {
            guard !remaining.isEmpty else { return [] }
            let car = anyCar(remaining)
            return [car] + queue(remaining.subtracting([car]))
        }
        return queue(members)
    }

    /// Upstream's `NextLocation(car)`: right-lane cars step down and left-lane cars step up, each wrapping round
    /// to the far end of the road. It takes the car's position rather than reading `location`: the export declares
    /// every helper in one RECURSIVE group, and a state-level member would lift the constant assumption's level.
    func nextLocation(of car: Car, from position: Int) -> Int {
        rightLane.contains(car)
            ? (position > firstPosition ? position - 1 : lastPosition)
            : (position < lastPosition ? position + 1 : firstPosition)
    }

    /// Upstream's `ChangeLocation(car)`: move `car` on, and queue it when it reaches the spot just before the bridge.
    private mutating func changeLocation(_ car: Car) {
        let next = nextLocation(of: car, from: location[car])
        if rightLane.contains(car) && next == bridgeEnd + 1 || leftLane.contains(car) && next == bridgeStart - 1 {
            waiting.append(car)
        }
        location[car] = next
    }

    @Assumption var nonemptyDisjointLanes: Bool {
        rightLane.allSatisfy { car in !leftLane.contains(car) } && !cars.isEmpty
    }
    @Assumption var spaceAroundBridge: Bool {
        firstPosition < bridgeStart && lastPosition > bridgeEnd && bridge.count < positions.count
    }

    @Fair(.each) @TLAName("MoveOutsideBridge") @Action
    mutating func moveOutsideBridge(@In(\Self.cars) car: Car) throws {
        try #when(!bridge.contains(nextLocation(of: car, from: location[car])))
        changeLocation(car)
    }

    @Fair(.each) @TLAName("MoveInsideBridge") @Action
    mutating func moveInsideBridge(@In(\Self.cars) car: Car) throws {
        try #when(carsOnBridge.contains(car) && !location.values.contains(nextLocation(of: car, from: location[car])))
        changeLocation(car)
    }

    @Fair @TLAName("EnterBridge") @Action mutating func enterBridge() throws {
        try #when(!waiting.isEmpty)
        let car = waiting[0]
        let next = nextLocation(of: car, from: location[car])
        let canFollow = !carsOnBridge.contains(car)
            && carsOnBridge.allSatisfy { other in rightLane.contains(other) == rightLane.contains(car) }
            && !location.values.contains(next)
        try #when(carsOnBridge.isEmpty || canFollow)
        location[car] = next
        waiting.remove(at: 0)
    }

    @TLAName("Invariants") @Invariant var safeCrossing: Bool {
        let crossing = carsOnBridge
        let occupied = Set(crossing.map { location[$0] })
        return occupied.count == crossing.count && crossing.count <= bridge.count
            && (crossing.isSubset(of: rightLane) || crossing.isSubset(of: leftLane))
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(location.keys) == cars && location.values.allSatisfy { positions.contains($0) } && waiting.count <= cars.count
    }

    @TLAName("CarsInBridgeExitBridge") @Temporal func carsExitBridge(@In(\Self.cars) car: Car) -> TemporalProperty {
        .leadsTo(bridge.contains(location[car]), !bridge.contains(location[car]))
    }

    @TLAName("CarsEnterBridge") @Temporal func carsEnterBridge(@In(\Self.cars) car: Car) -> TemporalProperty {
        .leadsTo(!bridge.contains(location[car]), bridge.contains(location[car]))
    }
}
