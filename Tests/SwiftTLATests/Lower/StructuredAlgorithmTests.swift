import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAMacros

/// The smallest end-to-end witness: a finite map holds typed records, an
/// atomic action updates one nested field, and generated state stays typed. Each car is a process that opens its
/// closed door once.
@TLAModel(named: "StructuredCar")
struct StructuredCarModel {

    enum Car: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case north
        case south

        static var defaultValue: Self { .north }
        static let finiteValues = allCases

    }

    enum Door: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case closed
        case open

        static var defaultValue: Self { .closed }
        static let finiteValues = allCases

    }

    struct CarState: Hashable, Sendable, FormalCollectionElement {
        let floor: Int
        // Mutable so a turn can write the one nested field.
        var door: Door
    }

    private(set) var cars: FormalDictionary<Car, CarState> = [
        Car.north: CarState(floor: 1, door: .closed),
        Car.south: CarState(floor: 2, door: .closed)
    ]

    @Process("structuredCar", label: "StructuredCar")
    private static func run(@In(Set<Car>([.north, .south])) process: Car) async throws {
        try await open(process)
    }

    @Step private mutating func open(_ car: Car) throws {
        try require(cars[car]!.door == Door.closed)
        cars[car]!.door = Door.open
    }
}

@Suite("Structured Algorithm")
struct StructuredAlgorithmTests {
    @Test("record-valued map updates survive the reader, lowering, and generated state")
    func generatedStateRetainsNestedTypedRecordUpdate() throws {
        var machine = try StructuredCarModel.Machine.makeMachine()
        let transitionBefore = machine.state
        try machine.send(.open(process: .north))

        #expect(transitionBefore.cars[.north]?.floor == 1)
        #expect(transitionBefore.cars[.north]?.door == .closed)
        #expect(machine.state.cars[.north]?.floor == 1)
        #expect(machine.state.cars[.north]?.door == .open)
        #expect(machine.state.cars[.south]?.floor == 2)
        #expect(machine.state.cars[.south]?.door == .closed)
    }
}
