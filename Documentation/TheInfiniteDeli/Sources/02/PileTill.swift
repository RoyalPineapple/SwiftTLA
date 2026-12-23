import DeliMenu
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PileKitchen {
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

    /// The kitchen's one rule for the till: never send a number that is still in the queue.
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

@TLAModel
struct PileTill {
    @Outputs
    enum Counter: Hashable, Sendable {
        case buzzer(number: Buzzer)
        case ready(number: Buzzer)
        case sandwich(item: MenuItem)
    }
    @Linked(capacity: 5) var kitchen = PileKitchen()

    let menu: Set<MenuItem>

    /// Where a buzzer is: on the rack, or out with a customer waiting for what they ordered.
    enum BuzzerState: Hashable, Sendable {
        case onRack
        case out(ordered: MenuItem)
    }

    /// A wrapped sandwich on the to-go window, with a buzzer number written on it.
    struct Sandwich: Hashable, Sendable, FormalCollectionElement {
        let number: Buzzer
        let item: MenuItem
    }

    /// The rack is a stack: the buzzer handed back last goes out first.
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
        buzzers[number] = .out(ordered: item)
        try $kitchen.send(.accept(number: number, item: item))
        outputs.buzzer(number: number)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func receive(_ call: PileKitchen.Call) {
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

    /// Every sandwich on the window is what the holder of that buzzer ordered.
    @Invariant var rightSandwich: Bool {
        toGoWindow.allSatisfy { sandwich in buzzers[sandwich.number] == .out(ordered: sandwich.item) }
    }

    /// A buzzer is on the rack exactly when nobody holds it.
    @Invariant var rackIsTheFreeBuzzers: Bool {
        Buzzer.allCases.allSatisfy { number in rack.contains(number) == (buzzers[number] == .onRack) }
            && rack.count == Buzzer.allCases.filter { number in buzzers[number] == .onRack }.count
    }

    @Reachable var allBusy: Bool { rack.isEmpty }

    @Reachable var bothReady: Bool {
        toGoWindow.contains(Sandwich(number: .one, item: .blt))
            && toGoWindow.contains(Sandwich(number: .two, item: .grilledCheese))
    }

    @AlwaysEventually var everyBuzzerComesBack: TotalMap<Buzzer, Bool> {
        TotalMap { number in buzzers[number] == .onRack }
    }
}
