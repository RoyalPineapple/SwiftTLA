import SwiftTLA
import SwiftTLAMacros
import SplitShared

// An entry gate and the lot controller behind it, small enough to check in full: three cars, two bays, doors that
// hold one message. The gate never learns which bay a car is in, or how many bays are taken: it only hears
// `enter` or `full`.

/// The lot controller. Cars queue in its lane; it gives each the first free bay, or says the lot is full.
@TLAModel
struct LotController {
    @Outputs
    enum Answer: Hashable, Sendable {
        case enter(car: Car)
        case full(car: Car)
    }

    struct Parking: Hashable, Sendable, FormalCollectionElement {
        let bay: Bay
        let car: Car
    }

    private(set) var lane: [Car] = []
    private(set) var parked: Set<Parking> = []

    @Action mutating func arrive(car: Car) throws {
        try #when(!lane.contains(car))
        lane.append(car)
    }

    @Action mutating func depart(car: Car) throws {
        try #when(parked.contains { spot in spot.car == car })
        parked = parked.filter { spot in spot.car != car }
    }

    @Process private static func admit() async throws {
        while true {
            try await assign()
        }
    }

    @Step private mutating func assign() throws {
        try #when(!lane.isEmpty)
        let car = lane[0]
        if !(parked.contains { spot in spot.bay == .a }) {
            parked.insert(Parking(bay: .a, car: car))
            outputs.enter(car: car)
        } else if !(parked.contains { spot in spot.bay == .b }) {
            parked.insert(Parking(bay: .b, car: car))
            outputs.enter(car: car)
        } else {
            outputs.full(car: car)
        }
        lane.remove(at: 0)
    }

    @Invariant var oneCarABay: Bool {
        Bay.allCases.allSatisfy { bay in parked.filter { spot in spot.bay == bay }.count <= 1 }
    }

    @AlwaysEventually var everyCarInTheLaneIsAnswered: TotalMap<Car, Bool> {
        TotalMap { car in !lane.contains(car) }
    }
}

@TLAModel
struct EntryGate {
    @Outputs
    enum Output: Hashable, Sendable {
        case barrierUp(car: Car)
        case lotFull(car: Car)
    }

    @Linked(capacity: 1) var lot = LotController()

    private(set) var asking: Set<Car> = []
    private(set) var inside: Set<Car> = []
    private(set) var surprised = false

    @Action mutating func arrive(_ car: Car) throws {
        try #when(!asking.contains(car) && !inside.contains(car))
        asking.insert(car)
        try $lot.send(.arrive(car: car))
    }

    @Fair(.each) @Action mutating func leave(_ car: Car) throws {
        try #when(inside.contains(car))
        inside.remove(car)
        try $lot.send(.depart(car: car))
    }

    @Outputs(of: \Self.$lot)
    private mutating func lotSaid(_ answer: LotController.Answer) {
        switch answer {
        case .enter(let car):
            if !asking.contains(car) {
                surprised = true
            }
            asking.remove(car)
            inside.insert(car)
            outputs.barrierUp(car: car)
        case .full(let car):
            if !asking.contains(car) {
                surprised = true
            }
            asking.remove(car)
            outputs.lotFull(car: car)
        }
    }

    @Invariant var answersOnlyForAskers: Bool {
        !surprised
    }

    /// The gate lets a car in only when the lot said `enter`, so never more cars are inside than there are bays.
    @Invariant var neverMoreCarsThanBays: Bool {
        inside.count <= Bay.allCases.count
    }

    @Invariant var askingIsNotInside: Bool {
        asking.allSatisfy { car in !inside.contains(car) }
    }

    @AlwaysEventually var everyArrivalIsAnswered: TotalMap<Car, Bool> {
        TotalMap { car in !asking.contains(car) }
    }
}
