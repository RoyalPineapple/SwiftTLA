import DeliMenu
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PatientTill {
    @Outputs
    enum Counter: Hashable, Sendable {
        case buzzer(number: Buzzer)
        case ready(number: Buzzer)
        case sandwich(item: MenuItem)
    }
    @Linked(capacity: 5) var kitchen = Kitchen()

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
    private mutating func receive(_ call: Kitchen.Call) {
        switch call {
        case .ready(let number, let ordered, let made):
            toGoWindow.insert(Bag(number: number, ordered: ordered, contents: made))
            outputs.ready(number: number)
        }
    }

    @Action mutating func pickup(_ number: Buzzer) throws {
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

    var holdingOne: Bool { !rack.contains(.one) }

    @LeadsTo(from: \Self.holdingOne) var lunchReady: Bool {
        toGoWindow.contains { bag in bag.number == .one }
    }
    @AlwaysEventually var buzzerOneReturns: Bool { rack.contains(.one) }
}
