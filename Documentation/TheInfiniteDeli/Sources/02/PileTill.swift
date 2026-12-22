import DeliMenu
import SwiftTLA
import SwiftTLAMacros

@TLAModel(outputs: Call.self)
struct PileKitchen {
    struct Ticket: Hashable, Sendable, FormalCollectionElement {
        let number: Int
        let item: MenuItem
    }

    enum Grill: Hashable, Sendable {
        case empty
        case cooking(ticket: Ticket)
    }

    private(set) var tickets: [Ticket] = []
    private(set) var grill: Grill = .empty

    @Action mutating func accept(@In(1...5) number: Int, item: MenuItem) {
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
        grill = .cooking(ticket: tickets[tickets.count - 1])
    }

    @Step private mutating func call() {
        switch grill {
        case .cooking(let ticket):
            tickets = tickets.filter { order in order.number != ticket.number }
            outputs.ready(number: ticket.number, item: ticket.item)
            grill = .empty
        case .empty: break
        }
    }

    @Invariant var firstInFirstOut: Bool {
        grill == .empty || grill == .cooking(ticket: tickets[0])
    }
}

@TLAModel(outputs: Counter.self)
struct PileTill {
    @Linked(capacity: 5) var kitchen = PileKitchen()

    let buzzerCount: Int
    let menu: Set<MenuItem>

    enum Slot: Hashable, Sendable {
        case empty
        case sandwich(item: MenuItem)
    }

    private(set) var promises: TotalMap<Int, Slot> = TotalMap(keys: 1...5, repeating: .empty)
    private(set) var ready: TotalMap<Int, Slot> = TotalMap(keys: 1...5, repeating: .empty)

    init(buzzerCount: Int, menu: Set<MenuItem>) {
        self.menu = menu
        self.buzzerCount = buzzerCount
    }

    var rack: [Int] {
        (1...buzzerCount).filter { number in promises[number] == .empty }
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

    @Fair(.each) @Action mutating func pickup(@In(1...5) _ number: Int) throws {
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
        (1...5).allSatisfy { number in ready[number] == .empty || ready[number] == promises[number] }
    }
}
