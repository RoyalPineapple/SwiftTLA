// People call elevators, board together, and leave at their destination. Dispatch picks a closest eligible car.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/MultiCarElevator/Elevator.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("Elevator") @TLAModel
package struct MultiCarElevator {
    package enum PersonID: CaseIterable {
        case p1, p2, p3
    }

    package enum CarID: CaseIterable {
        case e1, e2, e3
    }

    package enum Direction: String, CaseIterable {
        case up = "Up", down = "Down", stationary = "Stationary"
    }

    /// Where a person is: on a floor, or in a car.
    package enum Location: Hashable, Sendable {
        case floor(Int)
        case car(CarID)
    }
    package struct Rider: Hashable, Sendable {
        package var location: Location
        package var destination: Int
        package var waiting: Bool
    }
    package struct Car: Hashable, Sendable {
        package var floor: Int
        package var direction: Direction
        package var doorsOpen: Bool
        package var buttonsPressed: Set<Int>
    }
    package struct Call: Hashable, Sendable {
        package let floor: Int
        package let direction: Direction
    }
    package struct LivenessSubject: Hashable, Sendable {
        package let floor: Int
        package let direction: Direction
        package let person: PersonID
    }

    @TLAName("Person") package let people: Set<PersonID>
    @TLAName("Elevator") package let carIDs: Set<CarID>
    @TLAName("FloorCount") package let floorCount: Int

    @TLAName("PersonState") private(set) package var riders: TotalMap<PersonID, Rider>
    @TLAName("ActiveElevatorCalls") private(set) package var calls: Set<Call> = []
    @TLAName("ElevatorState") private(set) package var cars: TotalMap<CarID, Car>

    init(people: Set<PersonID>, carIDs: Set<CarID>, floorCount: Int) {
        self.people = people
        self.carIDs = carIDs
        self.floorCount = floorCount
        riders = #anyOf(TotalMap.all(from: people, to: Self.initialRiders(floorCount)))
        cars = #anyOf(TotalMap.all(from: carIDs, to: Self.initialCars(floorCount)))
    }

    static let directions = Set([Direction.up, Direction.down])
    var floors: Set<Int> { Set(1...floorCount) }

    static func initialRiders(_ floorCount: Int) -> Set<Rider> {
        let floors = Set(1...floorCount)
        return Set(floors.flatMap { floor in floors.map { destination in
            Rider(location: Location.floor(floor), destination: destination, waiting: false)
        } })
    }

    static func initialCars(_ floorCount: Int) -> Set<Car> {
        let floors = Set(1...floorCount)
        return Set(floors.map { floor in
            Car(floor: floor, direction: Direction.stationary, doorsOpen: false, buttonsPressed: Set<Int>())
        })
    }

    var possibleCalls: Set<Call> {
        Set(floors.flatMap { floor in Self.directions.map { direction in Call(floor: floor, direction: direction) } })
    }

    static func distance(_ first: Int, _ second: Int) -> Int { first > second ? first - second : second - first }

    static func direction(_ current: Int, _ destination: Int) -> Direction {
        destination > current ? Direction.up : Direction.down
    }

    static func canService(_ car: Car, _ call: Call) -> Bool {
        car.floor == call.floor && car.direction == call.direction
    }

    static func waitingRiders(
        _ people: Set<PersonID>, _ riders: TotalMap<PersonID, Rider>, _ floor: Int, _ travel: Direction
    ) -> Set<PersonID> {
        people.filter { p in
            riders[p].location == Location.floor(floor) && riders[p].waiting
                && direction(floor, riders[p].destination) == travel
        }
    }

    @TLAName("PickNewDestination") @Action mutating func pickNewDestination(@In(\Self.people) person: PersonID) throws {
        try #when(!riders[person].waiting && floors.contains { floor in riders[person].location == Location.floor(floor) })
        let floor = try #oneOf(floors)
        try #when(riders[person].location != Location.floor(floor))
        riders[person].destination = floor
    }

    @Fair(.each) @TLAName("CallElevator") @Action
    mutating func callElevator(@In(\Self.people) person: PersonID) throws {
        let rider = riders[person]
        try #when(!rider.waiting && rider.location != Location.floor(rider.destination))
        // A person who is not waiting is on a floor: entering a car needs waiting, and leaving one clears it.
        switch rider.location {
        case .floor(let floor):
            let call = Call(floor: floor, direction: Self.direction(floor, rider.destination))
            if !carIDs.contains(where: { car in Self.canService(cars[car], call) && cars[car].doorsOpen }) {
                calls.insert(call)
            }
            riders[person].waiting = true
        default: break
        }
    }

    @Fair(.each) @TLAName("OpenElevatorDoors") @Action
    mutating func openElevatorDoors(@In(\Self.carIDs) car: CarID) throws {
        let current = cars[car]
        try #when(!current.doorsOpen && (calls.contains { call in Self.canService(current, call) }
            || current.buttonsPressed.contains(current.floor)))
        calls.remove(Call(floor: current.floor, direction: current.direction))
        cars[car].buttonsPressed.remove(current.floor)
        cars[car].doorsOpen = true
    }

    @Fair(.each) @TLAName("EnterElevator") @Action
    mutating func enterElevator(@In(\Self.carIDs) car: CarID) throws {
        let current = cars[car]
        let gettingOn = Self.waitingRiders(people, riders, current.floor, current.direction)
        try #when(current.doorsOpen && current.direction != .stationary && !gettingOn.isEmpty)
        let destinations = Set(gettingOn.map { person in riders[person].destination })
        cars[car].buttonsPressed.formUnion(destinations)
        riders = TotalMap(keys: people) { person in
            gettingOn.contains(person)
                ? Rider(location: Location.car(car), destination: riders[person].destination, waiting: riders[person].waiting)
                : riders[person]
        }
    }

    @Fair(.each) @TLAName("ExitElevator") @Action
    mutating func exitElevator(@In(\Self.carIDs) car: CarID) throws {
        let current = cars[car]
        let gettingOff = people.filter { person in
            riders[person].location == Location.car(car) && riders[person].destination == current.floor
        }
        try #when(current.doorsOpen && !gettingOff.isEmpty)
        riders = TotalMap(keys: people) { person in
            gettingOff.contains(person)
                ? Rider(location: Location.floor(current.floor), destination: riders[person].destination, waiting: false)
                : riders[person]
        }
    }

    @Fair(.strong, .each) @TLAName("CloseElevatorDoors") @Action
    mutating func closeElevatorDoors(@In(\Self.carIDs) car: CarID) throws {
        try #when(cars[car].doorsOpen)
        try #when(!isEnabled(.action(.enterElevator(car: car))))
        try #when(!isEnabled(.action(.exitElevator(car: car))))
        cars[car].doorsOpen = false
    }

    @Fair(.strong, .each) @TLAName("MoveElevator") @Action
    mutating func moveElevator(@In(\Self.carIDs) car: CarID) throws {
        let current = cars[car]
        let next = current.direction == .up ? current.floor + 1 : current.floor - 1
        try #when(current.direction != .stationary && !current.doorsOpen && !current.buttonsPressed.contains(current.floor))
        try #when(calls.allSatisfy { call in
            !Self.canService(current, call) || carIDs.contains { other in other != car && Self.canService(cars[other], call) }
        })
        try #when(floors.contains(next))
        cars[car].floor = next
    }

    @Fair(.each) @TLAName("StopElevator") @Action
    mutating func stopElevator(@In(\Self.carIDs) car: CarID) throws {
        let current = cars[car]
        let next = current.direction == .up ? current.floor + 1 : current.floor - 1
        try #when(!current.doorsOpen && !isEnabled(.action(.openElevatorDoors(car: car))) && !floors.contains(next))
        cars[car].direction = Direction.stationary
    }

    @Fair(.strong, .each) @TLAName("DispatchElevator") @Action
    mutating func dispatchElevator(@In(\Self.possibleCalls) call: Call) throws {
        try #when(calls.contains(call))
        let stationary = carIDs.filter { car in cars[car].direction == .stationary }
        let approaching = carIDs.filter { car in
            cars[car].direction == call.direction && (cars[car].floor == call.floor
                || Self.direction(cars[car].floor, call.floor) == call.direction)
        }
        let eligible = stationary.union(approaching)
        try #when(!eligible.isEmpty)
        let closest = #choose(from: eligible) { car in eligible.allSatisfy { other in
            Self.distance(cars[car].floor, call.floor) <= Self.distance(cars[other].floor, call.floor)
        } }
        if stationary.contains(closest) {
            cars[closest].floor = call.floor
            cars[closest].direction = call.direction
        }
    }

    @TLAName("TypeInvariant") @Invariant var typeInvariant: Bool {
        Set(riders.keys) == people && Set(cars.keys) == carIDs && calls.isSubset(of: possibleCalls)
            && people.allSatisfy { person in
                floors.contains(riders[person].destination)
                    && (floors.contains { floor in riders[person].location == Location.floor(floor) }
                        || carIDs.contains { car in riders[person].location == Location.car(car) })
            }
            && carIDs.allSatisfy { car in
                floors.contains(cars[car].floor)
                    && cars[car].buttonsPressed.isSubset(of: floors)
            }
    }

    @TLAName("SafetyInvariant") @Invariant var safetyInvariant: Bool {
        carIDs.allSatisfy { car in cars[car].buttonsPressed.allSatisfy { floor in
            people.contains { person in riders[person].location == Location.car(car) && riders[person].destination == floor }
        } } && people.allSatisfy { person in carIDs.allSatisfy { car in
            riders[person].location != Location.car(car) || cars[car].floor == riders[person].destination
                || cars[car].direction == Self.direction(cars[car].floor, riders[person].destination)
        } } && calls.allSatisfy { call in !Self.waitingRiders(people, riders, call.floor, call.direction).isEmpty }
    }

    // Floor zero selects the rider's arrival obligation, which reads only the person field.
    var subjects: Set<LivenessSubject> {
        Set(possibleCalls.map { call in LivenessSubject(floor: call.floor, direction: call.direction, person: PersonID.p1) })
            .union(Set(people.map { person in LivenessSubject(floor: 0, direction: Direction.stationary, person: person) }))
    }

    @TLAName("TemporalInvariant") @Temporal func temporalInvariant(@In(\Self.subjects) subject: LivenessSubject) -> TemporalProperty {
        .conditional(subject.floor == 0,
            then: .leadsTo(riders[subject.person].waiting,
                riders[subject.person].location == Location.floor(riders[subject.person].destination)),
            else: .leadsTo(calls.contains { call in call.floor == subject.floor && call.direction == subject.direction },
                carIDs.contains { car in cars[car].floor == subject.floor && cars[car].direction == subject.direction }))
    }
}

extension MultiCarElevator.Call {
    package init(at floor: Int, going direction: MultiCarElevator.Direction) {
        self.init(floor: floor, direction: direction)
    }
}

package enum MultiCarElevatorChecks {
    package typealias Run = MultiCarElevator.Machine.ValidationScenario

    package static var elevatorLivenessLarge: Run {
        get throws {
            .run("ElevatorLivenessLarge",
                     configuration: .init(people: [.p1, .p2], carIDs: [.e1, .e2], floorCount: 3),
                     checking: [.TypeInvariant, .SafetyInvariant, .TemporalInvariant])
        }
    }

    package static var elevatorLivenessMedium: Run {
        get throws {
            .run("ElevatorLivenessMedium",
                     configuration: .init(people: [.p1, .p2], carIDs: [.e1, .e2], floorCount: 2),
                     checking: [.TypeInvariant, .SafetyInvariant, .TemporalInvariant])
        }
    }

    package static var elevatorSafetyLarge: Run {
        get throws {
            .run("ElevatorSafetyLarge",
                     configuration: .init(people: [.p1, .p2, .p3], carIDs: [.e1, .e2], floorCount: 5),
                     checking: [.TypeInvariant, .SafetyInvariant])
        }
    }

    package static var elevatorSafetyMedium: Run {
        get throws {
            .run("ElevatorSafetyMedium",
                     configuration: .init(people: [.p1, .p2, .p3], carIDs: [.e1, .e2, .e3], floorCount: 3),
                     checking: [.TypeInvariant, .SafetyInvariant])
        }
    }

    package static var elevatorSafetySmall: Run {
        get throws {
            .run("ElevatorSafetySmall",
                     configuration: .init(people: [.p1, .p2], carIDs: [.e1, .e2], floorCount: 2),
                     checking: [.TypeInvariant, .SafetyInvariant])
        }
    }

    package static var scenarios: [Run] {
        get throws { try [elevatorLivenessLarge, elevatorLivenessMedium, elevatorSafetyLarge, elevatorSafetyMedium, elevatorSafetySmall] }
    }
}
