import Testing
@testable import SwiftTLA
import SwiftTLAMacros

/// The smallest end-to-end witness: a finite map holds typed records, an
/// atomic action updates one nested field, and generated state stays typed.
@TLAModel
private enum StructuredCarModel {

    enum Car: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case north
        case south

        static var defaultValue: Self { .north }
        static let finiteValues = allCases

        var tlaValue: TLAValue { .string(rawValue) }
    }

    enum Door: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case closed
        case open

        static var defaultValue: Self { .closed }
        static let finiteValues = allCases

        var tlaValue: TLAValue { .string(rawValue) }
    }

    struct CarState: Hashable, Sendable, FormalCollectionElement {
        let floor: Int
        let door: Door
    }

    struct State {
        var cars: FormalDictionary<Car, CarState> = [
            Car.north: CarState(floor: 1, door: .closed),
            Car.south: CarState(floor: 2, door: .closed)
        ]
    }

    enum Action: Hashable, Sendable {
        case open(process: Car)
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "StructuredCar") { state in
            let structuredCar = Algorithm(label: "StructuredCar") {

                Each(Car.all) { car in
                    Do(Action.Label.open, when: state.cars[car].door == Door.closed) {
                        Assign(state.cars[car].door, to: Door.open)
                    }
                }
            }
            structuredCar
        }
    }
}

@Suite("Structured Algorithm")
struct StructuredAlgorithmTests {
    @Test("record-valued map updates survive #spec, lowering, and generated state")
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
