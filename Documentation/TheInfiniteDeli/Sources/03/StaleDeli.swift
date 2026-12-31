import DeliMenu
import SwiftTLA
import SwiftTLAMacros

/// Chapter 3's kitchen with one bug on purpose: `accept` never refuses, so the counter trusts its board,
/// and the board can be stale. `neverOversold` fails. The van is the one from `Deli.swift`.
@TLAModel
struct StaleKitchen {
    @Outputs
    enum Call: Hashable, Sendable {
        case ready(number: Buzzer, ordered: MenuItem, made: MenuItem)
        case offMenu(item: MenuItem)
        case fullMenu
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

    /// Every order the counter sends goes on the rail.
    @Action mutating func accept(number: Buzzer, item: MenuItem) throws {
        try #when(!rail.contains { slip in slip.number == number })
        onHand[item] -= 1
        rail.append(Slip(number: number, item: item))
        if onHand[item] == 0 && !vanCalled {
            vanCalled = true
            try $van.send(.call)
        }
        if onHand[item] == 0 {
            outputs.offMenu(item: item)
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
            outputs.fullMenu()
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
struct StaleCounter {
    @Outputs
    enum Output: Hashable, Sendable {
        case eightySixed(item: MenuItem)
        case buzzer(number: Buzzer)
        case ready(number: Buzzer)
        case sandwich(item: MenuItem)
    }

    @Linked var kitchen: StaleKitchen

    /// A bag in the to-go window: the slip stapled on, and what is inside.
    struct Bag: Hashable, Sendable, FormalCollectionElement {
        let number: Buzzer
        let ordered: MenuItem
        let contents: MenuItem
    }

    /// The buzzers on the rack, a stack: the last one handed back goes out first.
    private(set) var rack: [Buzzer] = [.one, .two, .three]
    private(set) var toGoWindow: Set<Bag> = []
    /// The board: what the kitchen last said is off the menu.
    private(set) var offMenu: Set<MenuItem> = []

    @Action mutating func order(_ item: MenuItem) throws {
        try #when(!rack.isEmpty)
        if offMenu.contains(item) {
            outputs.eightySixed(item: item)
        } else {
            let number = rack[0]
            rack.remove(at: 0)
            try $kitchen.send(.accept(number: number, item: item))
            outputs.buzzer(number: number)
        }
    }

    @Action mutating func offTheMenu(_ item: MenuItem) {
        offMenu.insert(item)
    }

    @Action mutating func backOnTheMenu() {
        offMenu = []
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
        outputs.sandwich(item: bag.contents)
    }
}

/// The deli holds the counter and the kitchen. It keeps no state of its own.
@TLAModel
struct StaleDeli {
    @Outputs
    enum Output: Hashable, Sendable {
        case eightySixed(item: MenuItem)
        case buzzer(number: Buzzer)
        case ready(number: Buzzer)
        case sandwich(item: MenuItem)
    }

    let menu: Set<MenuItem>

    @Linked(capacity: 5) var kitchen = StaleKitchen()
    @Owned private(set) var counter = StaleCounter(kitchen: \Self.$kitchen)

    init(menu: Set<MenuItem>) {
        self.menu = menu
    }

    @Action mutating func order(@In(\Self.menu) _ item: MenuItem) throws {
        try counter.order(item)
    }

    @Fair(.each) @Action mutating func pickup(_ number: Buzzer) throws {
        try counter.pickup(number)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func kitchenSaid(_ call: StaleKitchen.Call) {
        switch call {
        case .ready(let number, let ordered, let made):
            counter.bag(number: number, ordered: ordered, made: made)
        case .offMenu(let item):
            counter.offTheMenu(item)
        case .fullMenu:
            counter.backOnTheMenu()
        }
    }

    @Outputs(of: \Self.counter)
    private mutating func counterSaid(_ output: StaleCounter.Output) {
        switch output {
        case .eightySixed(let item): outputs.eightySixed(item: item)
        case .buzzer(let number): outputs.buzzer(number: number)
        case .ready(let number): outputs.ready(number: number)
        case .sandwich(let item): outputs.sandwich(item: item)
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
