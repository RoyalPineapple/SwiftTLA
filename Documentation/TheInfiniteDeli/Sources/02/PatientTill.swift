import DeliMenu
import SwiftTLA
import SwiftTLAMacros

@TLAModel(outputs: Counter.self)
struct PatientTill {
    @Linked(capacity: 5) var kitchen = Kitchen()

    let buzzerCount: Int
    let menu: Set<MenuItem>

    enum Slot: Hashable, Sendable {
        case empty
        case sandwich(item: MenuItem)
    }

    private(set) var promises: TotalMap<Int, Slot> = TotalMap(keys: 1...5, repeating: .empty)
    private(set) var ready: TotalMap<Int, Slot> = TotalMap(keys: 1...5, repeating: .empty)

    init(buzzerCount: Int, menu: Set<MenuItem>) {
        self.menu = menu
        self.buzzerCount = buzzerCount
    }

    var rack: [Int] {
        (1...buzzerCount).filter { number in promises[number] == .empty }
    }

    @Action mutating func order(@In(\Self.menu) _ item: MenuItem) throws {
        try #when(!rack.isEmpty)
        let number = rack[0]
        promises[number] = .sandwich(item: item)
        try $kitchen.send(.accept(number: number, item: item))
        outputs.buzzer(number: number)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func receive(_ call: Call) {
        switch call {
        case .ready(let number, let item):
            ready[number] = .sandwich(item: item)
            outputs.ready(number: number)
        }
    }

    @Action mutating func pickup(@In(1...5) _ number: Int) throws {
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

    @Reachable var allBusy: Bool { rack.isEmpty }

    @Reachable var bothReady: Bool {
        ready[1] == .sandwich(item: .blt) && ready[2] == .sandwich(item: .grilledCheese)
    }

    var holdingOne: Bool { promises[1] != .empty }

    @LeadsTo(from: \Self.holdingOne) var lunchReady: Bool { ready[1] != .empty }
    @LeadsTo(from: \Self.holdingOne) var buzzer1Returns: Bool { promises[1] == .empty }
}
