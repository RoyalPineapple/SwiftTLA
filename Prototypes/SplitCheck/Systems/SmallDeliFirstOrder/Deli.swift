import SwiftTLA
import SwiftTLAMacros
import SplitShared

// Planted false finding (first order): firstOrderIsTaken holds, because the kitchen starts with stock. The
// stand-in chooses freely whether it has stock, so the deli's side finds it failing; replay must find no such run
// and the full check must hold.
// Chapter 3's deli (Counter, Kitchen and van), made small enough to check in full:
// three buzzers, two fillings, two portions a shelf, doors that hold two messages.

/// The van. Only the kitchen calls it. It gets to us after one or two other stops.
@TLAModel
struct Van {
    @Outputs
    enum Output: Hashable, Sendable {
        case arrived
    }

    private(set) var called = false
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

    struct Slip: Hashable, Sendable, FormalCollectionElement {
        let number: Buzzer
        let item: MenuItem
    }

    enum Grill: Hashable, Sendable {
        case empty
        case cooking(slip: Slip)
    }

    private(set) var rail: [Slip] = []
    private(set) var grill: Grill = .empty
    private(set) var onHand: TotalMap<MenuItem, Int> = TotalMap(repeating: 2)
    private(set) var vanCalled = false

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

    @Outputs(of: \Self.$van)
    private mutating func unload(_ arrival: Van.Output) {
        switch arrival {
        case .arrived:
            onHand = TotalMap(repeating: 2)
            vanCalled = false
        }
    }

    @Invariant var firstInFirstOut: Bool {
        grill == .empty || grill == .cooking(slip: rail[0])
    }

    @Invariant var neverOversold: Bool {
        MenuItem.allCases.allSatisfy { item in onHand[item] >= 0 }
    }

    @AlwaysEventually var everySlipIsCalled: TotalMap<Buzzer, Bool> {
        TotalMap { number in !rail.contains { slip in slip.number == number } }
    }
}

@TLAModel
struct Counter {
    @Outputs
    enum Output: Hashable, Sendable {
        case eightySixed(item: MenuItem)
        case buzzer(number: Buzzer)
        case ready(number: Buzzer)
        case sandwich(item: MenuItem)
    }

    @Linked var kitchen: Kitchen

    struct Bag: Hashable, Sendable, FormalCollectionElement {
        let number: Buzzer
        let ordered: MenuItem
        let contents: MenuItem
    }

    private(set) var rack: [Buzzer] = [.one, .two, .three]
    private(set) var toGoWindow: Set<Bag> = []
    /// Whether the kitchen has answered an order yet, and whether its first answer was a refusal.
    private(set) var answered = false
    private(set) var firstAnswerRefused = false

    @Action mutating func order(_ item: MenuItem) throws {
        try #when(!rack.isEmpty)
        let number = rack[0]
        rack.remove(at: 0)
        try $kitchen.send(.accept(number: number, item: item))
    }

    @Action mutating func kitchenTook(_ number: Buzzer) {
        answered = true
        outputs.buzzer(number: number)
    }

    @Action mutating func kitchenRefused(_ number: Buzzer, item: MenuItem) {
        if !answered {
            firstAnswerRefused = true
        }
        answered = true
        rack.insert(number, at: 0)
        outputs.eightySixed(item: item)
    }

    @Action mutating func bag(number: Buzzer, ordered: MenuItem, made: MenuItem) {
        toGoWindow.insert(Bag(number: number, ordered: ordered, contents: made))
        outputs.ready(number: number)
    }

    @Action mutating func pickup(_ number: Buzzer) throws {
        try #when(toGoWindow.contains { bag in bag.number == number })
        let bag = #choose(from: toGoWindow) { bag in bag.number == number }
        toGoWindow.remove(bag)
        rack.insert(number, at: 0)
        outputs.sandwich(item: bag.contents)
    }
}

@TLAModel
struct Deli {
    @Outputs
    enum Output: Hashable, Sendable {
        case eightySixed(item: MenuItem)
        case buzzer(number: Buzzer)
        case ready(number: Buzzer)
        case sandwich(item: MenuItem)
    }

    @Linked(capacity: 2) var kitchen = Kitchen()
    @Owned private(set) var counter = Counter(kitchen: \Self.$kitchen)

    @Action mutating func order(_ item: MenuItem) throws {
        try counter.order(item)
    }

    @Fair(.each) @Action mutating func pickup(_ number: Buzzer) throws {
        try counter.pickup(number)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func kitchenSaid(_ call: Kitchen.Call) throws {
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
        case .sandwich(let item): outputs.sandwich(item: item)
        }
    }

    @Invariant var rightSandwich: Bool {
        counter.toGoWindow.allSatisfy { bag in bag.contents == bag.ordered }
    }

    /// The kitchen starts with stock, so it never refuses the first order.
    @Invariant var firstOrderIsTaken: Bool {
        !counter.firstAnswerRefused
    }

    @Invariant var noBuzzerTwice: Bool {
        Buzzer.allCases.allSatisfy { number in counter.rack.filter { other in other == number }.count <= 1 }
    }

    @AlwaysEventually var everyBuzzerComesBack: TotalMap<Buzzer, Bool> {
        TotalMap { number in counter.rack.contains(number) }
    }
}
