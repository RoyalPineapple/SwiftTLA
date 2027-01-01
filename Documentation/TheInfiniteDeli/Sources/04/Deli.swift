import DeliMenu
import SwiftTLA
import SwiftTLAMacros

/// The van. Only the kitchen calls it. It has other customers on its route, and it gets to us after one or two of them.
@TLAModel
struct Van {
    @Outputs
    enum Output: Hashable, Sendable {
        case arrived
    }

    private(set) var called = false
    /// Customers the van has served since the kitchen called.
    private(set) var stopsMade = 0

    @Action mutating func call() throws {
        try #when(!called)
        called = true
        stopsMade = 0
    }

    @Process private static func route() async throws {
        while true {
            try await serveAnother()
        }
    }

    @Step private mutating func serveAnother() throws {
        try #when(called && stopsMade < 2)
        stopsMade += 1
    }

    @Process private static func drive() async throws {
        while true {
            try await arrive()
        }
    }

    @Step private mutating func arrive() throws {
        try #when(called && stopsMade >= 1)
        called = false
        outputs.arrived()
    }
}

@TLAModel
struct Kitchen {
    @Outputs
    enum Call: Hashable, Sendable {
        case taken(number: Buzzer)
        case eightySixed(number: Buzzer, item: MenuItem)
        case ready(number: Buzzer, ordered: MenuItem, made: MenuItem)
    }

    @Linked var van = Van()

    /// An order slip: the buzzer number and what to make.
    struct Slip: Hashable, Sendable, FormalCollectionElement {
        let number: Buzzer
        let item: MenuItem
    }

    enum Grill: Hashable, Sendable {
        case empty
        case cooking(slip: Slip)
    }

    /// Portions in a full bin.
    static let fullBin = 2

    /// The rail of slips, oldest first.
    private(set) var rail: [Slip] = []
    private(set) var grill: Grill = .empty
    /// Portions in the walk-in, less the ones promised to slips. Only the kitchen knows these.
    private(set) var onHand: TotalMap<MenuItem, Int> = TotalMap(repeating: Self.fullBin)
    /// The kitchen has phoned the van and is waiting for it. The kitchen keeps its own note because it
    /// cannot read the van's state across the link, and the van refuses a second call.
    private(set) var vanCalled = false

    /// The kitchen takes an order only if a portion is left that no slip has claimed.
    @Action mutating func accept(number: Buzzer, item: MenuItem) throws {
        try #when(!rail.contains { slip in slip.number == number })
        if onHand[item] > 0 {
            onHand[item] -= 1
            rail.append(Slip(number: number, item: item))
            if onHand[item] == 0 && !vanCalled {
                vanCalled = true
                try $van.send(.call)
            }
            outputs.taken(number: number)
        } else {
            outputs.eightySixed(number: number, item: item)
        }
    }

    @Process private static func cook() async throws {
        while true {
            try await prepare()
            try await call()
        }
    }

    @Step private mutating func prepare() throws {
        try #when(!rail.isEmpty)
        grill = .cooking(slip: rail[0])
    }

    @Step private mutating func call() {
        switch grill {
        case .cooking(let slip):
            rail = rail.filter { other in other.number != slip.number }
            outputs.ready(number: slip.number, ordered: slip.item, made: slip.item)
            grill = .empty
        case .empty: break
        }
    }

    /// The van fills every bin back to a full bin. Slips on the rail have already claimed theirs.
    @Outputs(of: \Self.$van)
    private mutating func unload(_ arrival: Van.Output) {
        switch arrival {
        case .arrived:
            onHand = TotalMap { item in Self.fullBin - rail.filter { slip in slip.item == item }.count }
            vanCalled = false
        }
    }

    @Invariant var firstInFirstOut: Bool {
        grill == .empty || grill == .cooking(slip: rail[0])
    }

    /// Never promise a portion that is not in the walk-in.
    @Invariant var neverOversold: Bool {
        MenuItem.allCases.allSatisfy { item in
            onHand[item] >= 0 && onHand[item] + rail.filter { slip in slip.item == item }.count <= Self.fullBin
        }
    }

    @AlwaysEventually var everySlipIsCalled: TotalMap<Buzzer, Bool> {
        TotalMap { number in !rail.contains { slip in slip.number == number } }
    }
}

/// The counter: the rack of buzzers and the to-go window.
@TLAModel
struct Counter {
    @Outputs
    enum Output: Hashable, Sendable {
        case eightySixed(item: MenuItem)
        case buzzer(number: Buzzer)
        case ready(number: Buzzer)
        case sandwich(number: Buzzer, item: MenuItem)
    }

    @Linked var kitchen: Kitchen

    /// A bag in the to-go window: the slip stapled on, and what is inside.
    struct Bag: Hashable, Sendable, FormalCollectionElement {
        let number: Buzzer
        let ordered: MenuItem
        let contents: MenuItem
    }

    /// The buzzers on the rack, a stack: the last one handed back goes out first.
    private(set) var rack: [Buzzer] = [.one, .two, .three]
    private(set) var toGoWindow: Set<Bag> = []

    /// The buzzer stays behind the counter until the kitchen answers.
    @Action mutating func order(_ item: MenuItem) throws {
        try #when(!rack.isEmpty)
        let number = rack[0]
        rack.remove(at: 0)
        try $kitchen.send(.accept(number: number, item: item))
    }

    @Action mutating func kitchenTook(_ number: Buzzer) {
        outputs.buzzer(number: number)
    }

    /// The buzzer goes back on top of the rack. You never held it.
    @Action mutating func kitchenRefused(_ number: Buzzer, item: MenuItem) {
        rack.insert(number, at: 0)
        outputs.eightySixed(item: item)
    }

    @Action mutating func bag(number: Buzzer, ordered: MenuItem, made: MenuItem) {
        toGoWindow.insert(Bag(number: number, ordered: ordered, contents: made))
        outputs.ready(number: number)
    }

    /// Buzzer in, sandwich out. The buzzer goes on top of the rack.
    @Action mutating func pickup(_ number: Buzzer) throws {
        try #when(toGoWindow.contains { bag in bag.number == number })
        let bag = #choose(from: toGoWindow) { bag in bag.number == number }
        toGoWindow.remove(bag)
        rack.insert(number, at: 0)
        outputs.sandwich(number: number, item: bag.contents)
    }
}

/// The deli holds the counter and the kitchen. It keeps no state of its own.
@TLAModel
struct Deli {
    @Outputs
    enum Output: Hashable, Sendable {
        case eightySixed(item: MenuItem)
        case buzzer(number: Buzzer)
        case ready(number: Buzzer)
        case sandwich(number: Buzzer, item: MenuItem)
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

    /// Not `@Fair` in this chapter: the street's `handOver` decides when a bag goes out.
    @Action mutating func pickup(_ number: Buzzer) throws {
        try counter.pickup(number)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func kitchenSaid(_ call: Kitchen.Call) {
        switch call {
        case .taken(let number):
            counter.kitchenTook(number)
        case .eightySixed(let number, let item):
            counter.kitchenRefused(number, item: item)
        case .ready(let number, let ordered, let made):
            counter.bag(number: number, ordered: ordered, made: made)
        }
    }

    @Outputs(of: \Self.counter)
    private mutating func counterSaid(_ output: Counter.Output) {
        switch output {
        case .eightySixed(let item): outputs.eightySixed(item: item)
        case .buzzer(let number): outputs.buzzer(number: number)
        case .ready(let number): outputs.ready(number: number)
        case .sandwich(let number, let item): outputs.sandwich(number: number, item: item)
        }
    }

    /// Every bag holds what its slip says.
    @Invariant var rightSandwich: Bool {
        counter.toGoWindow.allSatisfy { bag in bag.contents == bag.ordered }
    }

    /// No buzzer is on the rack twice.
    @Invariant var noBuzzerTwice: Bool {
        Buzzer.allCases.allSatisfy { number in counter.rack.filter { other in other == number }.count <= 1 }
    }

    @AlwaysEventually var everyBuzzerComesBack: TotalMap<Buzzer, Bool> {
        TotalMap { number in counter.rack.contains(number) }
    }
}
