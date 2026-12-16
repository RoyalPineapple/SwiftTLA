import UpstreamPorts
import SwiftTLA
import Testing
@testable import UpstreamParity

struct ElevatorBoardingTests {
    @Test("Boarding at one car leaves the other car free to close its doors")
    func independentDoors() throws {
        let configuration = try MultiCarElevator.Configuration(
            people: [.p1, .p2], carIDs: [.e1, .e2], floorCount: 2)
        let initial = try MultiCarElevator.Machine.initialMachines(configuration: configuration)
        var machine = try #require(initial.first { machine in
            machine.state.riders[.p1]?.location == .first(1)
                && machine.state.riders[.p1]?.destination == 2
                && machine.state.riders[.p2]?.location == .first(2)
                && machine.state.riders[.p2]?.destination == 1
                && machine.state.cars[.e1]?.floor == 1
                && machine.state.cars[.e2]?.floor == 2
        })
        try machine.send(.callElevator(person: .p1))
        try machine.send(.dispatchElevator(call: .init(at: 1, going: .up)))
        try machine.send(.openElevatorDoors(car: .e1))
        try machine.send(.enterElevator(car: .e1))
        try machine.send(.callElevator(person: .p2))
        try machine.send(.dispatchElevator(call: .init(at: 2, going: .down)))
        try machine.send(.openElevatorDoors(car: .e2))

        #expect(try machine.isEnabled(.enterElevator(car: .e2)))
        #expect(try !machine.isEnabled(.closeElevatorDoors(car: .e2)))
        try machine.send(.closeElevatorDoors(car: .e1))
        #expect(machine.state.cars[.e1]?.doorsOpen == false)
        #expect(machine.state.cars[.e2]?.doorsOpen == true)
    }

    @Test("One EnterElevator action boards everyone waiting at the floor in that direction")
    func boardsBothRiders() throws {
        let configuration = try MultiCarElevator.Configuration(
            people: [.p1, .p2], carIDs: [.e1, .e2], floorCount: 2)
        let initial = try MultiCarElevator.Machine.initialMachines(configuration: configuration)
        #expect(initial.count == 64)
        var machine = try #require(initial.first { machine in
            machine.state.riders.values.allSatisfy { $0.location == .first(1) && $0.destination == 2 }
                && machine.state.cars[.e1]?.floor == 1
                && machine.state.cars[.e2]?.floor == 2
        })
        try machine.send(.callElevator(person: .p1))
        try machine.send(.callElevator(person: .p2))
        try machine.send(.dispatchElevator(call: .init(at: 1, going: .up)))
        try machine.send(.openElevatorDoors(car: .e1))
        #expect(try !machine.isEnabled(.closeElevatorDoors(car: .e1)))
        try machine.send(.enterElevator(car: .e1))
        #expect(machine.state.riders[.p1]?.location == .second(.e1))
        #expect(machine.state.riders[.p2]?.location == .second(.e1))
        #expect(machine.state.cars[.e1]?.buttonsPressed == [2])
        #expect(try machine.isEnabled(.closeElevatorDoors(car: .e1)))
    }
}
