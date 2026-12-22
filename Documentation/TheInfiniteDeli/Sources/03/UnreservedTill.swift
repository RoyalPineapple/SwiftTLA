import DeliMenu
import SwiftTLA
import SwiftTLAMacros

@TLAModel(outputs: Counter.self)
struct UnreservedTill {
    @Linked(capacity: 5) var kitchen = Kitchen()

    let buzzerCount: Int
    let menu: Set<MenuItem>
    let portions: Int
    private(set) var made: TotalMap<MenuItem, Int> = TotalMap(repeating: 0)

    enum Slot: Hashable, Sendable {
        case empty
        case sandwich(item: MenuItem)
    }

    private(set) var promises: TotalMap<Int, Slot> = TotalMap(keys: 1...5, repeating: .empty)
    private(set) var ready: TotalMap<Int, Slot> = TotalMap(keys: 1...5, repeating: .empty)

    init(buzzerCount: Int, menu: Set<MenuItem>, portions: Int) {
        self.portions = portions
        self.menu = menu
        self.buzzerCount = buzzerCount
    }

    var rack: [Int] {
        (1...buzzerCount).filter { number in promises[number] == .empty }
    }

    func onHand(_ item: MenuItem) -> Int { portions - made[item] }

    func reserved(_ item: MenuItem) -> Int {
        (1...buzzerCount).filter { number in
            promises[number] == .sandwich(item: item) && ready[number] == .empty
        }.count
    }

    func available(_ item: MenuItem) -> Int { onHand(item) - reserved(item) }

    @Fair @Action mutating func delivery() throws {
        try #when(menu.contains { item in made[item] > 0 })
        made = TotalMap(repeating: 0)
    }

    @Action mutating func order(@In(\Self.menu) _ item: MenuItem) throws {
        try #when(!rack.isEmpty)
        if onHand(item) > 0 {
            let number = rack[0]
            promises[number] = .sandwich(item: item)
            try $kitchen.send(.accept(number: number, item: item))
            outputs.buzzer(number: number)
        } else {
            outputs.soldOut(item: item)
        }
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func receive(_ call: Call) {
        switch call {
        case .ready(let number, let item):
            made[item] += 1
            ready[number] = .sandwich(item: item)
            outputs.ready(number: number)
        }
    }

    @Fair(.each) @Action mutating func pickup(@In(1...5) _ number: Int) throws {
        try #when(ready[number] != .empty)
        switch ready[number] {
        case .sandwich(let item):
            ready[number] = .empty
            promises[number] = .empty
            outputs.sandwich(item: item)
        case .empty: break
        }
    }

    @Invariant var rightSandwich: Bool {
        (1...5).allSatisfy { number in ready[number] == .empty || ready[number] == promises[number] }
    }

    @Invariant var enoughReubens: Bool { reserved(.reuben) <= onHand(.reuben) }

    @Invariant var neverOversell: Bool {
        menu.allSatisfy { item in reserved(item) <= onHand(item) }
    }

    @Reachable var soldEverything: Bool {
        menu.allSatisfy { item in onHand(item) == 0 }
    }

    @AlwaysEventually var restocked: Bool {
        menu.allSatisfy { item in made[item] == 0 }
    }

    @AlwaysEventually var buzzer1Returns: Bool { promises[1] == .empty }
    @AlwaysEventually var buzzer2Returns: Bool { promises[2] == .empty }
    @AlwaysEventually var buzzer3Returns: Bool { promises[3] == .empty }
    @AlwaysEventually var buzzer4Returns: Bool { promises[4] == .empty }
    @AlwaysEventually var buzzer5Returns: Bool { promises[5] == .empty }
}
