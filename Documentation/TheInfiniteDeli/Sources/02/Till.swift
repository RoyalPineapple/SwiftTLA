import DeliMenu
import SwiftTLA
import SwiftTLAMacros

@Outputs
enum Call: Hashable, Sendable {
    case ready(number: Int, item: MenuItem)
}

@TLAModel(outputs: Call.self)
struct Kitchen {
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
        grill = .cooking(ticket: tickets[0])
    }

    @Step private mutating func call() {
        switch grill {
        case .cooking(let ticket):
            tickets.remove(at: 0)
            outputs.ready(number: ticket.number, item: ticket.item)
            grill = .empty
        case .empty: break
        }
    }

    @Invariant var firstInFirstOut: Bool {
        grill == .empty || grill == .cooking(ticket: tickets[0])
    }
}

@Outputs
enum Counter: Hashable, Sendable {
    case buzzer(number: Int)
    case ready(number: Int)
    case sandwich(item: MenuItem)
}

@TLAModel(outputs: Counter.self)
struct Till {
    @Linked(capacity: 5) var kitchen = Kitchen()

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

    @Reachable var allBusy: Bool { rack.isEmpty }

    @Reachable var bothReady: Bool {
        ready[1] == .sandwich(item: .blt) && ready[2] == .sandwich(item: .grilledCheese)
    }

    @AlwaysEventually var buzzer1Returns: Bool { promises[1] == .empty }
    @AlwaysEventually var buzzer2Returns: Bool { promises[2] == .empty }
    @AlwaysEventually var buzzer3Returns: Bool { promises[3] == .empty }
    @AlwaysEventually var buzzer4Returns: Bool { promises[4] == .empty }
    @AlwaysEventually var buzzer5Returns: Bool { promises[5] == .empty }
}
