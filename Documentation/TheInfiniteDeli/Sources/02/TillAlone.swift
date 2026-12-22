import DeliMenu
import SwiftTLA
import SwiftTLAMacros

@TLAModel(outputs: Counter.self)
struct TillAlone {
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
        kitchenQueue.append(number)
        outputs.buzzer(number: number)
    }

    /// The stand-in for the kitchen: the numbers still to be called, oldest first.
    private(set) var kitchenQueue: [Buzzer] = []

    @Process private static func kitchen() async throws {
        while true { try await callOldest() }
    }

    @Step private mutating func callOldest() throws {
        try #when(!kitchenQueue.isEmpty)
        let number = kitchenQueue[0]
        kitchenQueue.remove(at: 0)
        switch buzzers[number] {
        case .out(let item):
            toGoWindow.insert(Sandwich(number: number, item: item))
            outputs.ready(number: number)
        case .onRack: break
        }
    }

    @Fair(.each) @Action mutating func pickup(_ number: Buzzer) throws {
        try #when(toGoWindow.contains { sandwich in sandwich.number == number })
        let sandwich = #choose(from: toGoWindow) { sandwich in sandwich.number == number }
        toGoWindow.remove(sandwich)
        buzzers[number] = .onRack
        rack = [number] + rack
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
