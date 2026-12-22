@testable import DeliMenu
import SwiftTLA
import SwiftTLAMacros

@Outputs
enum MixedPickup: Hashable, Sendable {
    case call(number: Int, sandwich: Sandwich)
}

@TLAModel(outputs: MixedPickup.self)
struct MixedKitchen {
    private(set) var tickets: [Ticket] = []

    @Action mutating func accept(@In(1...5) number: Int, item: MenuItem) {
        tickets.append(Ticket(number: number, item: item))
    }

    @Process private static func cook() async throws {
        while true { try await serve() }
    }

    @Step private mutating func serve() throws {
        try #when(!tickets.isEmpty)
        let ticket = tickets[0]
        let filling = tickets[tickets.count - 1].item
        tickets.remove(at: 0)
        let sandwich = Sandwich(number: ticket.number, item: filling)
        outputs.call(number: ticket.number, sandwich: sandwich)
    }
}

@Outputs
enum MixedCounter: Hashable, Sendable {
    case buzzer(value: Buzzer)
    case sandwich(value: Sandwich)
}

@TLAModel(outputs: MixedCounter.self)
struct MixedDeli {
    @Linked(capacity: 5) var kitchen = MixedKitchen()
    private(set) var rack: [Int] = [1, 2, 3, 4, 5]
    private(set) var buzzers: [Buzzer] = []
    struct Handoff: Sendable, Hashable, FormalCollectionElement {
        let number: Int
        let sandwich: Sandwich
    }
    private(set) var counter: [Handoff] = []
    var waiting: Int { buzzers.count }

    @Action mutating func pay(_ item: MenuItem) throws {
        try #when(!rack.isEmpty)
        let number = rack[0]
        rack.remove(at: 0)
        let buzzer = Buzzer(number: number, item: item)
        buzzers.append(buzzer)
        try $kitchen.send(.accept(number: number, item: item))
        outputs.buzzer(value: buzzer)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func receive(_ output: MixedPickup) {
        switch output {
        case .call(let number, let sandwich):
            counter.append(Handoff(number: number, sandwich: sandwich))
        }
    }

    @Process private static func cashier() async throws {
        while true { try await handOver() }
    }

    @Step private mutating func handOver() throws {
        try #when(!counter.isEmpty)
        let call = counter[0]
        counter.remove(at: 0)
        buzzers = buzzers.filter { buzzer in buzzer.number != call.number }
        rack.append(call.number)
        outputs.sandwich(value: call.sandwich)
    }

    @Reachable var bothWaiting: Bool {
        buzzers.count >= 2 && buzzers[0].item == .blt && buzzers[1].item == .grilledCheese
    }

    @Invariant var nextBuzzerIsFree: Bool {
        rack.isEmpty || !buzzers.contains { buzzer in buzzer.number == rack[0] }
    }

    @Invariant var firstInFirstOut: Bool {
        counter.isEmpty || (!buzzers.isEmpty && counter[0].number == buzzers[0].number)
    }

    @Invariant var rightSandwich: Bool {
        counter.isEmpty || buzzers.contains { buzzer in
            buzzer.number == counter[0].number &&
            buzzer.number == counter[0].sandwich.number &&
            buzzer.item == counter[0].sandwich.item
        }
    }

    @AlwaysEventually var buzzer1Returns: Bool { rack.contains(1) }
    @AlwaysEventually var buzzer2Returns: Bool { rack.contains(2) }
    @AlwaysEventually var buzzer3Returns: Bool { rack.contains(3) }
    @AlwaysEventually var buzzer4Returns: Bool { rack.contains(4) }
    @AlwaysEventually var buzzer5Returns: Bool { rack.contains(5) }
}
