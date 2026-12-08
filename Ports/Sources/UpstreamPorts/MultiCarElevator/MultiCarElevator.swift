// People call elevators, board together, and leave at their destination. Dispatch picks a closest eligible car.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/MultiCarElevator/Elevator.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum MultiCarElevator {
    package enum PersonID: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case p1, p2, p3
        package static var defaultValue: Self { .p1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum CarID: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case e1, e2, e3
        package static var defaultValue: Self { .e1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum Direction: String, CaseIterable, FormalCollectionElement {
        case up = "Up", down = "Down", stationary = "Stationary"
    }

    package typealias Location = OneOf<Int, CarID>
    package struct Rider: Hashable, Sendable, FormalCollectionElement {
        package let location: Location
        package let destination: Int
        package let waiting: Bool
    }
    package struct Car: Hashable, Sendable, FormalCollectionElement {
        package let floor: Int
        package let direction: Direction
        package let doorsOpen: Bool
        package let buttonsPressed: Set<Int>
    }
    package struct Call: Hashable, Sendable, FormalCollectionElement {
        package let floor: Int
        package let direction: Direction
    }
    package struct LivenessSubject: Hashable, Sendable {
        package let floor: Int
        package let direction: Direction
        package let person: PersonID
    }

    package struct Configuration {
        @TLAName("Person") package let people: FormalSet<PersonID>
        @TLAName("Elevator") package let cars: FormalSet<CarID>
        @TLAName("FloorCount") @TLADomain(IntRange(1, through: 5)) package let floorCount: Int
    }

    package struct State {
        @TLAName("PersonState") package var riders: FormalDictionary<PersonID, Rider>
        @TLAName("ActiveElevatorCalls") package var calls: FormalSet<Call> = []
        @TLAName("ElevatorState") package var cars: FormalDictionary<CarID, Car>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("PickNewDestination") case pickNewDestination(person: PersonID)
        @TLAName("CallElevator") case callElevator(person: PersonID)
        @TLAName("OpenElevatorDoors") case openElevatorDoors(car: CarID)
        @TLAName("EnterElevator") case enterElevator(car: CarID)
        @TLAName("ExitElevator") case exitElevator(car: CarID)
        @TLAName("CloseElevatorDoors") case closeElevatorDoors(car: CarID)
        @TLAName("MoveElevator") case moveElevator(car: CarID)
        @TLAName("StopElevator") case stopElevator(car: CarID)
        @TLAName("DispatchElevator") case dispatchElevator(call: Call)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "Elevator") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers)
            let people = config.people
            let cars = config.cars
            let floors = IntRange(1, through: config.floorCount)
            let directions = Set<Direction>([.up, .down])
            let calls = floors.flatMapping { floor in directions.mapping { direction in Call.expression(floor: floor, direction: direction) } }
            let initialRiders = floors.flatMapping { f in floors.mapping { dest in
                Rider.expression(location: Location.first(f), destination: dest, waiting: false)
            } }
            let initialCars = floors.mapping { f in Car.expression(floor: f, direction: Direction.stationary,
                doorsOpen: false, buttonsPressed: Set<Int>()) }
            let state = State.initially(in: scope,
                riders: .oneOf(Functions(from: people, to: initialRiders)),
                cars: .oneOf(Functions(from: cars, to: initialCars)))

            FormalDefinition("GetDistance", taking: Int.self, Int.self) { a, b -> Expr<Int> in
                If(a > b, then: a - b, else: b - a)
            }
            FormalDefinition("GetDirection", taking: Int.self, Int.self) { current, destination -> Expr<Direction> in
                If(destination > current, then: Direction.up, else: Direction.down)
            }
            FormalDefinition("CanServiceCall", taking: CarID.self, Call.self) { e, c -> Expr<Bool> in
                state.cars[e].floor == c.floor && state.cars[e].direction == c.direction
            }
            FormalDefinition("PeopleWaiting", taking: Int.self, Direction.self) { f, d -> Expr<FormalSet<PersonID>> in
                people.filter { p in state.riders[p].location == Location.first(f) && state.riders[p].waiting
                    && FormalCall(as: Direction.self, "GetDirection", f, state.riders[p].destination) == d }
            }
            FormalDefinition("GettingOff", taking: CarID.self) { e -> Expr<FormalSet<PersonID>> in
                people.filter { p in state.riders[p].location == Location.second(e)
                    && state.riders[p].destination == state.cars[e].floor }
            }
            FormalDefinition("OpenRequested", taking: CarID.self) { e -> Expr<Bool> in
                state.calls.contains { c in FormalCall(as: Bool.self, "CanServiceCall", e, c) }
                    || state.cars[e].buttonsPressed.contains(state.cars[e].floor)
            }

            Do(Action.Label.pickNewDestination, over: people) { person in
                Guard(!state.riders[person].waiting && floors.contains { f in state.riders[person].location == Location.first(f) })
                With(floors) { f in
                    Guard(state.riders[person].location != Location.first(f))
                    state.riders[person].destination.set(f)
                }
            }
            let callElevator = Do(Action.Label.callElevator, over: people) { person in
                Guard(!state.riders[person].waiting && state.riders[person].location != Location.first(state.riders[person].destination))
                let f = state.riders[person].location.assuming(Int.self)
                let call = Call.expression(floor: f, direction: FormalCall(as: Direction.self, "GetDirection", f, state.riders[person].destination))
                If(!cars.contains { e in FormalCall(as: Bool.self, "CanServiceCall", e, call) && state.cars[e].doorsOpen }) {
                    state.calls.insert(call)
                }
                state.riders[person].waiting.set(true)
            }
            let openElevatorDoors = Do(Action.Label.openElevatorDoors, over: cars) { car in
                let carState = state.cars[car]
                Guard(!carState.doorsOpen && FormalCall(as: Bool.self, "OpenRequested", car))
                state.calls.remove(Call.expression(floor: carState.floor, direction: carState.direction))
                state.cars[car].buttonsPressed.set(carState.buttonsPressed.removing(carState.floor))
                state.cars[car].doorsOpen.set(true)
            }
            let enterElevator = Do(Action.Label.enterElevator, over: cars) { car in
                let carState = state.cars[car]
                let gettingOn = FormalCall(as: FormalSet<PersonID>.self, "PeopleWaiting", carState.floor, carState.direction)
                Guard(carState.doorsOpen && carState.direction != Direction.stationary && !gettingOn.isEmpty)
                let destinations = gettingOn.mapping { p in state.riders[p].destination }
                state.cars[car].buttonsPressed.set(carState.buttonsPressed.union(destinations))
                state.riders.set(FormalDictionary<PersonID, Rider>.mapping(over: people) { p in
                    If(gettingOn.contains(p), then: Rider.expression(location: Location.second(car),
                        destination: state.riders[p].destination, waiting: state.riders[p].waiting), else: state.riders[p])
                })
            }
            let exitElevator = Do(Action.Label.exitElevator, over: cars) { car in
                let gettingOff = FormalCall(as: FormalSet<PersonID>.self, "GettingOff", car)
                Guard(state.cars[car].doorsOpen && !gettingOff.isEmpty)
                state.riders.set(FormalDictionary<PersonID, Rider>.mapping(over: people) { p in
                    If(gettingOff.contains(p), then: Rider.expression(location: Location.first(state.cars[car].floor),
                        destination: state.riders[p].destination, waiting: false), else: state.riders[p])
                })
            }
            let closeElevatorDoors = Do(Action.Label.closeElevatorDoors, over: cars) { car in
                Guard(state.cars[car].doorsOpen)
                Guard(!enterElevator.isEnabled(for: car))
                Guard(!exitElevator.isEnabled(for: car))
                state.cars[car].doorsOpen.set(false)
            }
            let moveElevator = Do(Action.Label.moveElevator, over: cars) { car in
                let carState = state.cars[car]
                let next = If(carState.direction == Direction.up, then: carState.floor + 1, else: carState.floor - 1)
                Guard(carState.direction != Direction.stationary && !carState.doorsOpen && !carState.buttonsPressed.contains(carState.floor))
                Guard(state.calls.allSatisfy { c in !FormalCall(as: Bool.self, "CanServiceCall", car, c)
                    || cars.contains { other in other != car && FormalCall(as: Bool.self, "CanServiceCall", other, c) } })
                Guard(floors.contains(next))
                state.cars[car].floor.set(next)
            }
            let stopElevator = Do(Action.Label.stopElevator, over: cars) { car in
                let carState = state.cars[car]
                let next = If(carState.direction == Direction.up, then: carState.floor + 1, else: carState.floor - 1)
                Guard(!carState.doorsOpen && !openElevatorDoors.isEnabled(for: car) && !floors.contains(next))
                state.cars[car].direction.set(Direction.stationary)
            }
            let dispatchElevator = Do(Action.Label.dispatchElevator, over: calls) { call in
                Guard(state.calls.contains(call))
                let stationary = cars.filter { e in state.cars[e].direction == Direction.stationary }
                let approaching = cars.filter { e in state.cars[e].direction == call.direction
                    && (state.cars[e].floor == call.floor || FormalCall(as: Direction.self, "GetDirection", state.cars[e].floor, call.floor) == call.direction) }
                let eligible = stationary.union(approaching)
                Guard(!eligible.isEmpty)
                let closest = Select(from: eligible) { e in eligible.allSatisfy { other in
                    FormalCall(as: Int.self, "GetDistance", state.cars[e].floor, call.floor)
                        <= FormalCall(as: Int.self, "GetDistance", state.cars[other].floor, call.floor)
                } }
                If(stationary.contains(closest)) {
                    state.cars[closest].floor.set(call.floor)
                    state.cars[closest].direction.set(call.direction)
                }
            }

            WeakFairness(each: callElevator)
            WeakFairness(each: openElevatorDoors)
            WeakFairness(each: enterElevator)
            WeakFairness(each: exitElevator)
            StrongFairness(each: closeElevatorDoors)
            StrongFairness(each: moveElevator)
            WeakFairness(each: stopElevator)
            StrongFairness(each: dispatchElevator)

            Invariant("TypeInvariant") {
                state.riders.keys == people && state.cars.keys == cars
                state.calls.isSubset(of: calls)
                people.allSatisfy { p in floors.contains(state.riders[p].destination)
                    && (floors.contains { f in state.riders[p].location == Location.first(f) }
                        || cars.contains { e in state.riders[p].location == Location.second(e) }) }
                cars.allSatisfy { e in floors.contains(state.cars[e].floor)
                    && directions.inserting(Direction.stationary).contains(state.cars[e].direction)
                    && state.cars[e].buttonsPressed.isSubset(of: floors) }
            }
            Invariant("SafetyInvariant") {
                cars.allSatisfy { e in state.cars[e].buttonsPressed.allSatisfy { f in
                    people.contains { p in state.riders[p].location == Location.second(e) && state.riders[p].destination == f } } }
                people.allSatisfy { p in cars.allSatisfy { e in state.riders[p].location != Location.second(e)
                    || state.cars[e].floor == state.riders[p].destination
                    || state.cars[e].direction == FormalCall(as: Direction.self, "GetDirection", state.cars[e].floor, state.riders[p].destination) } }
                state.calls.allSatisfy { c in !FormalCall(as: FormalSet<PersonID>.self, "PeopleWaiting", c.floor, c.direction).isEmpty }
            }
            // Floor zero selects the rider's arrival obligation, which reads only the person field.
            let callSubjects = calls.mapping { c in
                LivenessSubject.expression(floor: c.floor, direction: c.direction, person: PersonID.p1)
            }
            let subjects = callSubjects.union(people.mapping { p in
                LivenessSubject.expression(floor: 0, direction: Direction.stationary, person: p)
            })
            Temporal("TemporalInvariant", forEach: subjects) { s in
                .conditional(s.floor == 0,
                    then: .leadsTo(state.riders[s.person].waiting,
                        state.riders[s.person].location == Location.first(state.riders[s.person].destination)),
                    else: .leadsTo(state.calls.contains { c in c.floor == s.floor && c.direction == s.direction },
                        cars.contains { e in state.cars[e].floor == s.floor && state.cars[e].direction == s.direction }))
            }
        }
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
            try .run("ElevatorLivenessLarge",
                     configuration: .init(people: [.p1, .p2], cars: [.e1, .e2], floorCount: 3),
                     checking: [.TypeInvariant, .SafetyInvariant, .TemporalInvariant])
        }
    }

    package static var elevatorLivenessMedium: Run {
        get throws {
            try .run("ElevatorLivenessMedium",
                     configuration: .init(people: [.p1, .p2], cars: [.e1, .e2], floorCount: 2),
                     checking: [.TypeInvariant, .SafetyInvariant, .TemporalInvariant])
        }
    }

    package static var elevatorSafetyLarge: Run {
        get throws {
            try .run("ElevatorSafetyLarge",
                     configuration: .init(people: [.p1, .p2, .p3], cars: [.e1, .e2], floorCount: 5),
                     checking: [.TypeInvariant, .SafetyInvariant])
        }
    }

    package static var elevatorSafetyMedium: Run {
        get throws {
            try .run("ElevatorSafetyMedium",
                     configuration: .init(people: [.p1, .p2, .p3], cars: [.e1, .e2, .e3], floorCount: 3),
                     checking: [.TypeInvariant, .SafetyInvariant])
        }
    }

    package static var elevatorSafetySmall: Run {
        get throws {
            try .run("ElevatorSafetySmall",
                     configuration: .init(people: [.p1, .p2], cars: [.e1, .e2], floorCount: 2),
                     checking: [.TypeInvariant, .SafetyInvariant])
        }
    }

    package static var scenarios: [Run] {
        get throws { try [elevatorLivenessLarge, elevatorLivenessMedium, elevatorSafetyLarge, elevatorSafetyMedium, elevatorSafetySmall] }
    }
}
