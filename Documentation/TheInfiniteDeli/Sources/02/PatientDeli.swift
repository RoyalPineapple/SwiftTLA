import DeliMenu
import SwiftTLA
import SwiftTLAMacros

/// Chapter 2's deli with no fairness on `pickup`: a customer may hold a buzzer and never come back for it.
/// `lunchReady` still holds. `buzzerOneReturns` fails on purpose.
@TLAModel
struct PatientDeli {
    @Outputs
    enum Output: Hashable, Sendable {
        case buzzer(number: Buzzer)
        case ready(number: Buzzer)
        case sandwich(item: MenuItem)
    }

    let menu: Set<MenuItem>

    @Linked(capacity: 5) var kitchen = Kitchen()
    @Owned private(set) var counter = Counter(kitchen: \Self.$kitchen)

    init(menu: Set<MenuItem>) {
        self.menu = menu
    }

    @Action mutating func order(@In(\Self.menu) _ item: MenuItem) throws {
        try counter.order(item)
    }

    @Action mutating func pickup(_ number: Buzzer) throws {
        try counter.pickup(number)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func kitchenSaid(_ call: Kitchen.Call) {
        switch call {
        case .ready(let number, let ordered, let made):
            counter.bag(number: number, ordered: ordered, made: made)
        }
    }

    @Outputs(of: \Self.counter)
    private mutating func counterSaid(_ output: Counter.Output) {
        switch output {
        case .buzzer(let number): outputs.buzzer(number: number)
        case .ready(let number): outputs.ready(number: number)
        case .sandwich(let item): outputs.sandwich(item: item)
        }
    }

    var holdingOne: Bool { !counter.rack.contains(.one) }

    @LeadsTo(from: \Self.holdingOne) var lunchReady: Bool {
        counter.toGoWindow.contains { bag in bag.number == .one }
    }

    @AlwaysEventually var buzzerOneReturns: Bool { counter.rack.contains(.one) }
}
