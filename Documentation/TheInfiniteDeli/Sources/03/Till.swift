import DeliMenu
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Kitchen {
    @Outputs
    enum Call: Hashable, Sendable {
        case ready(number: Buzzer, item: MenuItem)
    }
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

    @Action mutating func accept(number: Buzzer, item: MenuItem) throws {
        try #when(!tickets.contains { ticket in ticket.number == number })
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

@TLAModel
struct Inventory {
    @Outputs
    enum Stock: Hashable, Sendable {
        case reserved(number: Buzzer, item: MenuItem)
        case soldOut(number: Buzzer, item: MenuItem)
    }
    private(set) var onHand: TotalMap<MenuItem, Int> = TotalMap(repeating: 1)

    @Action mutating func reserve(number: Buzzer, item: MenuItem) {
        if onHand[item] > 0 {
            onHand[item] -= 1
            outputs.reserved(number: number, item: item)
        } else {
            outputs.soldOut(number: number, item: item)
        }
    }

    @Process private static func van() async throws {
        while true {
            try await restock()
        }
    }

    @Step private mutating func restock() throws {
        try #when(MenuItem.allCases.contains { item in onHand[item] == 0 })
        onHand = TotalMap(repeating: 1)
    }

    @Invariant var neverOversold: Bool {
        MenuItem.allCases.allSatisfy { item in onHand[item] >= 0 }
    }
}

@TLAModel
struct Till {
    @Outputs
    enum Counter: Hashable, Sendable {
        case soldOut(item: MenuItem)
        case buzzer(number: Buzzer)
        case ready(number: Buzzer)
        case sandwich(item: MenuItem)
    }
    @Linked(capacity: 5) var kitchen = Kitchen()
    @Linked(capacity: 5) var inventory = Inventory()

    enum BuzzerState: Hashable, Sendable {
        case onRack
        case asking(item: MenuItem)
        case out(ordered: MenuItem)
    }

    let menu: Set<MenuItem>

    struct Sandwich: Hashable, Sendable, FormalCollectionElement {
        let number: Buzzer
        let item: MenuItem
    }

    private(set) var rack: [Buzzer] = [.one, .two, .three, .four, .five]
    private(set) var buzzers: TotalMap<Buzzer, BuzzerState> = TotalMap(repeating: .onRack)
    private(set) var toGoWindow: Set<Sandwich> = []

    init(menu: Set<MenuItem>) {
        self.menu = menu
    }

    @Action mutating func order(@In(\Self.menu) _ item: MenuItem) throws {
        try #when(!rack.isEmpty)
        let number = rack[0]
        rack.remove(at: 0)
        buzzers[number] = .asking(item: item)
        try $inventory.send(.reserve(number: number, item: item))
    }

    @Outputs(of: \Self.$inventory)
    private mutating func answer(_ stock: Inventory.Stock) throws {
        switch stock {
        case .reserved(let number, let item):
            buzzers[number] = .out(ordered: item)
            try $kitchen.send(.accept(number: number, item: item))
            outputs.buzzer(number: number)
        case .soldOut(let number, let item):
            buzzers[number] = .onRack
            rack.insert(number, at: 0)
            outputs.soldOut(item: item)
        }
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func receive(_ call: Kitchen.Call) {
        switch call {
        case .ready(let number, let item):
            toGoWindow.insert(Sandwich(number: number, item: item))
            outputs.ready(number: number)
        }
    }

    @Fair(.each) @Action mutating func pickup(_ number: Buzzer) throws {
        try #when(toGoWindow.contains { sandwich in sandwich.number == number })
        let sandwich = #choose(from: toGoWindow) { sandwich in sandwich.number == number }
        toGoWindow.remove(sandwich)
        buzzers[number] = .onRack
        rack.insert(number, at: 0)
        outputs.sandwich(item: sandwich.item)
    }

    @Invariant var rightSandwich: Bool {
        toGoWindow.allSatisfy { sandwich in buzzers[sandwich.number] == .out(ordered: sandwich.item) }
    }

    @Invariant var rackIsTheFreeBuzzers: Bool {
        Buzzer.allCases.allSatisfy { number in rack.contains(number) == (buzzers[number] == .onRack) }
            && rack.count == Buzzer.allCases.filter { number in buzzers[number] == .onRack }.count
    }

    @AlwaysEventually var everyBuzzerComesBack: TotalMap<Buzzer, Bool> {
        TotalMap { number in buzzers[number] == .onRack }
    }
}
