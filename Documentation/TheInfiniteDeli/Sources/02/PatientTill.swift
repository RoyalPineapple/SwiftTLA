import DeliMenu
import SwiftTLA
import SwiftTLAMacros

@TLAModel(outputs: Counter.self)
struct PatientTill {
    @Linked(capacity: 5) var kitchen = Kitchen()

    let menu: Set<MenuItem>

    enum Order: Hashable, Sendable {
        case empty
        case sandwich(item: MenuItem)
    }

    private(set) var promises: TotalMap<Buzzer, Order> = TotalMap(repeating: .empty)
    private(set) var ready: TotalMap<Buzzer, Order> = TotalMap(repeating: .empty)

    init(menu: Set<MenuItem>) {
        self.menu = menu
    }

    var rack: [Buzzer] {
        Buzzer.allCases.filter { promises[$0] == .empty }
    }

    @Action mutating func order(@In(\Self.menu) _ item: MenuItem) throws {
        try #when(!rack.isEmpty)
        let number = rack[0]
        promises[number] = .sandwich(item: item)
        try $kitchen.send(.accept(number: number, item: item))
        outputs.buzzer(number: number)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func receive(_ call: Call) {
        switch call {
        case .ready(let number, let item):
            ready[number] = .sandwich(item: item)
            outputs.ready(number: number)
        }
    }

    @Action mutating func pickup(_ number: Buzzer) throws {
        try #when(ready[number] != .empty)
        switch ready[number] {
        case .sandwich(let item):
            ready[number] = .empty
            promises[number] = .empty
            outputs.sandwich(item: item)
        case .empty: break
        }
    }

    @Invariant var rightSandwich: Bool {
        Buzzer.allCases.allSatisfy { ready[$0] == .empty || ready[$0] == promises[$0] }
    }

    @Reachable var allBusy: Bool { rack.isEmpty }

    @Reachable var bothReady: Bool {
        ready[.one] == .sandwich(item: .blt) && ready[.two] == .sandwich(item: .grilledCheese)
    }

    var holdingOne: Bool { promises[.one] != .empty }

    @LeadsTo(from: \Self.holdingOne) var lunchReady: Bool { ready[.one] != .empty }
    @AlwaysEventually var buzzerOneReturns: Bool { promises[.one] == .empty }
}
