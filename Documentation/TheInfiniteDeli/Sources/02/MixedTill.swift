import DeliMenu
import SwiftTLA
import SwiftTLAMacros

@TLAModel(outputs: Call.self)
struct MixedKitchen {
    struct Ticket: Hashable, Sendable, FormalCollectionElement {
        let number: Buzzer
        let item: MenuItem
    }

    enum Grill: Hashable, Sendable {
        case empty
        case cooking(ticket: Ticket)
    }

    private(set) var tickets: [Ticket] = []
    private(set) var grill: Grill = .empty

    @Action mutating func accept(number: Buzzer, item: MenuItem) {
        tickets.append(Ticket(number: number, item: item))
    }

    @Process private static func cook() async throws {
        while true {
            try await prepare()
            try await call()
        }
    }

    @Step private mutating func prepare() throws {
        try #when(!tickets.isEmpty)
        grill = .cooking(ticket: tickets[0])
    }

    @Step private mutating func call() {
        switch grill {
        case .cooking(let ticket):
            let filling = tickets[tickets.count - 1].item
            tickets.remove(at: 0)
            outputs.ready(number: ticket.number, item: filling)
            grill = .empty
        case .empty: break
        }
    }

    @Invariant var firstInFirstOut: Bool {
        grill == .empty || grill == .cooking(ticket: tickets[0])
    }
}

@TLAModel(outputs: Counter.self)
struct MixedTill {
    @Linked(capacity: 5) var kitchen = MixedKitchen()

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

    @Fair(.each) @Action mutating func pickup(_ number: Buzzer) throws {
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
}
