import DeliMenu
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct StaleInventory {
    @Outputs
    enum Notice: Hashable, Sendable {
        case taken(number: Buzzer, item: MenuItem)
        case ranOut(item: MenuItem)
        case restocked
    }
    private(set) var onHand: TotalMap<MenuItem, Int> = TotalMap(repeating: 1)

    @Action mutating func take(number: Buzzer, item: MenuItem) {
        onHand[item] -= 1
        outputs.taken(number: number, item: item)
        if onHand[item] == 0 {
            outputs.ranOut(item: item)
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
        outputs.restocked()
    }

    @Invariant var neverOversold: Bool {
        MenuItem.allCases.allSatisfy { item in onHand[item] >= 0 }
    }
}

@TLAModel
struct StaleTill {
    @Outputs
    enum Counter: Hashable, Sendable {
        case soldOut(item: MenuItem)
        case buzzer(number: Buzzer)
        case ready(number: Buzzer)
        case sandwich(item: MenuItem)
    }
    @Linked(capacity: 5) var kitchen = Kitchen()
    @Linked(capacity: 5) var inventory = StaleInventory()

    enum BuzzerState: Hashable, Sendable {
        case onRack
        case out(ordered: MenuItem)
    }

    /// What the inventory last told us has run out.
    private(set) var soldOut: Set<MenuItem> = []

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
        if soldOut.contains(item) {
            outputs.soldOut(item: item)
        } else {
            let number = rack[0]
            rack.remove(at: 0)
            buzzers[number] = .out(ordered: item)
            try $inventory.send(.take(number: number, item: item))
            outputs.buzzer(number: number)
        }
    }

    @Outputs(of: \Self.$inventory)
    private mutating func hear(_ notice: StaleInventory.Notice) throws {
        switch notice {
        case .taken(let number, let item):
            try $kitchen.send(.accept(number: number, item: item))
        case .ranOut(let item):
            soldOut.insert(item)
        case .restocked:
            soldOut = []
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
