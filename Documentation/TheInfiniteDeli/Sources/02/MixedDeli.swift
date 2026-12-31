import DeliMenu
import SwiftTLA
import SwiftTLAMacros

/// Chapter 2's kitchen with one bug on purpose: `call()` makes the filling from the newest slip on the rail.
/// Everything else is the same as `Deli.swift`. `rightSandwich` fails.
@TLAModel
struct MixedKitchen {
    @Outputs
    enum Call: Hashable, Sendable {
        case ready(number: Buzzer, ordered: MenuItem, made: MenuItem)
    }

    /// An order slip: the buzzer number and what to make.
    struct Slip: Hashable, Sendable, FormalCollectionElement {
        let number: Buzzer
        let item: MenuItem
    }

    enum Grill: Hashable, Sendable {
        case empty
        case cooking(slip: Slip)
    }

    /// The rail of slips, oldest first. The order lives here, not in the numbers.
    private(set) var rail: [Slip] = []
    private(set) var grill: Grill = .empty

    /// The kitchen's one rule for the counter: never send a number that is still on the rail.
    @Action mutating func accept(number: Buzzer, item: MenuItem) throws {
        try #when(!rail.contains { slip in slip.number == number })
        rail.append(Slip(number: number, item: item))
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
            let filling = rail[rail.count - 1].item
            rail = rail.filter { other in other.number != slip.number }
            outputs.ready(number: slip.number, ordered: slip.item, made: filling)
            grill = .empty
        case .empty: break
        }
    }

    @Invariant var firstInFirstOut: Bool {
        grill == .empty || grill == .cooking(slip: rail[0])
    }

    @AlwaysEventually var everySlipIsCalled: TotalMap<Buzzer, Bool> {
        TotalMap { number in !rail.contains { slip in slip.number == number } }
    }
}

/// The counter: the rack of buzzers and the to-go window.
@TLAModel
struct MixedCounter {
    @Outputs
    enum Output: Hashable, Sendable {
        case buzzer(number: Buzzer)
        case ready(number: Buzzer)
        case sandwich(item: MenuItem)
    }

    @Linked var kitchen: MixedKitchen

    /// A bag in the to-go window: the slip stapled on, and what is inside.
    struct Bag: Hashable, Sendable, FormalCollectionElement {
        let number: Buzzer
        let ordered: MenuItem
        let contents: MenuItem
    }

    /// The buzzers on the rack, a stack: the last one handed back goes out first.
    private(set) var rack: [Buzzer] = [.one, .two, .three]
    private(set) var toGoWindow: Set<Bag> = []

    @Action mutating func order(_ item: MenuItem) throws {
        try #when(!rack.isEmpty)
        let number = rack[0]
        rack.remove(at: 0)
        try $kitchen.send(.accept(number: number, item: item))
        outputs.buzzer(number: number)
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
struct MixedDeli {
    @Outputs
    enum Output: Hashable, Sendable {
        case buzzer(number: Buzzer)
        case ready(number: Buzzer)
        case sandwich(item: MenuItem)
    }

    let menu: Set<MenuItem>

    @Linked(capacity: 5) var kitchen = MixedKitchen()
    @Owned private(set) var counter = MixedCounter(kitchen: \Self.$kitchen)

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
    private mutating func kitchenSaid(_ call: MixedKitchen.Call) {
        switch call {
        case .ready(let number, let ordered, let made):
            counter.bag(number: number, ordered: ordered, made: made)
        }
    }

    @Outputs(of: \Self.counter)
    private mutating func counterSaid(_ output: MixedCounter.Output) {
        switch output {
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

    @Reachable var allBusy: Bool { counter.rack.isEmpty }

    @Reachable var bothReady: Bool {
        counter.toGoWindow.contains { bag in bag.number == .one && bag.contents == .blt }
            && counter.toGoWindow.contains { bag in bag.number == .two && bag.contents == .grilledCheese }
    }

    @AlwaysEventually var everyBuzzerComesBack: TotalMap<Buzzer, Bool> {
        TotalMap { number in counter.rack.contains(number) }
    }
}
