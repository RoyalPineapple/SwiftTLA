import DeliMenu
import SwiftTLA
import SwiftTLAMacros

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

    /// The kitchen's one rule for the till: never send a number that is still on the rail.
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

@TLAModel
struct MixedTill {
    @Outputs
    enum Counter: Hashable, Sendable {
        case buzzer(number: Buzzer)
        case ready(number: Buzzer)
        case sandwich(item: MenuItem)
    }
    @Linked(capacity: 5) var kitchen = MixedKitchen()

    let menu: Set<MenuItem>

    /// A bag in the to-go window: the slip stapled on, and what is inside.
    struct Bag: Hashable, Sendable, FormalCollectionElement {
        let number: Buzzer
        let ordered: MenuItem
        let contents: MenuItem
    }

    /// The buzzers on the rack, a stack: the last one handed back goes out first.
    private(set) var rack: [Buzzer] = [.one, .two, .three, .four, .five]
    private(set) var toGoWindow: Set<Bag> = []

    init(menu: Set<MenuItem>) {
        self.menu = menu
    }

    @Action mutating func order(@In(\Self.menu) _ item: MenuItem) throws {
        try #when(!rack.isEmpty)
        let number = rack[0]
        rack.remove(at: 0)
        try $kitchen.send(.accept(number: number, item: item))
        outputs.buzzer(number: number)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func receive(_ call: MixedKitchen.Call) {
        switch call {
        case .ready(let number, let ordered, let made):
            toGoWindow.insert(Bag(number: number, ordered: ordered, contents: made))
            outputs.ready(number: number)
        }
    }

    @Fair(.each) @Action mutating func pickup(_ number: Buzzer) throws {
        try #when(toGoWindow.contains { bag in bag.number == number })
        let bag = #choose(from: toGoWindow) { bag in bag.number == number }
        toGoWindow.remove(bag)
        rack.insert(number, at: 0)
        outputs.sandwich(item: bag.contents)
    }

    /// Every bag holds what its slip says.
    @Invariant var rightSandwich: Bool {
        toGoWindow.allSatisfy { bag in bag.contents == bag.ordered }
    }

    /// No buzzer is on the rack twice.
    @Invariant var noBuzzerTwice: Bool {
        Buzzer.allCases.allSatisfy { number in rack.filter { other in other == number }.count <= 1 }
    }

    @Reachable var allBusy: Bool { rack.isEmpty }

    @Reachable var bothReady: Bool {
        toGoWindow.contains(Bag(number: .one, ordered: .blt, contents: .blt))
            && toGoWindow.contains(Bag(number: .two, ordered: .grilledCheese, contents: .grilledCheese))
    }

    @AlwaysEventually var everyBuzzerComesBack: TotalMap<Buzzer, Bool> {
        TotalMap { number in rack.contains(number) }
    }
}
