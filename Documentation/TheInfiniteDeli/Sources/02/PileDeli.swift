@testable import DeliMenu
import SwiftTLA
import SwiftTLAMacros

@Outputs
enum PilePickup: Hashable, Sendable {
    case ready(number: Int, sandwich: Sandwich)
}

@TLAModel(outputs: PilePickup.self)
struct PileKitchen {
    private(set) var tickets: [Ticket] = []
    private(set) var nowServing = 5

    @Action mutating func accept(@In(1...5) number: Int, item: MenuItem) {
        tickets.append(Ticket(number: number, item: item))
    }

    @Process private static func cook() async throws {
        while true { try await serve() }
    }

    @Step private mutating func serve() throws {
        try #when(!tickets.isEmpty)
        let ticket = tickets[tickets.count - 1]
        tickets.remove(at: tickets.count - 1)
        let sandwich = Sandwich(number: ticket.number, item: ticket.item)
        nowServing = nowServing % 5 + 1
        outputs.ready(number: nowServing, sandwich: sandwich)
    }
}

@Outputs
enum PileCounter: Hashable, Sendable {
    case receipt(value: Receipt)
    case sandwich(value: Sandwich)
}

@TLAModel(outputs: PileCounter.self)
struct PileDeli {
    @Linked(capacity: 5) var kitchen = PileKitchen()
    private(set) var lastTicket = 5
    private(set) var receipts: [Int: MenuItem] = [:]
    struct Handoff: Sendable, Hashable, FormalCollectionElement {
        let number: Int
        let sandwich: Sandwich
    }
    private(set) var counter: [Handoff] = []
    var waiting: Int { receipts.count }

    @Action mutating func pay(_ item: MenuItem) throws {
        try #when(waiting < 5)
        lastTicket = lastTicket % 5 + 1
        let receipt = Receipt(number: lastTicket, item: item)
        receipts[receipt.number] = receipt.item
        try $kitchen.send(.accept(number: lastTicket, item: item))
        outputs.receipt(value: receipt)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func receive(_ output: PilePickup) {
        switch output {
        case .ready(let number, let sandwich):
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
        receipts[call.number] = nil
        outputs.sandwich(value: call.sandwich)
    }

    @Reachable var bothWaiting: Bool {
        receipts[1] == .blt && receipts[2] == .grilledCheese
    }

    @Invariant var rightNumber: Bool {
        counter.isEmpty || counter[0].sandwich.number == counter[0].number
    }

    @Invariant var rightSandwich: Bool {
        counter.isEmpty || receipts[counter[0].number] == counter[0].sandwich.item
    }

    @AlwaysEventually var receipt1Clears: Bool { !receipts.keys.contains(1) }
    @AlwaysEventually var receipt2Clears: Bool { !receipts.keys.contains(2) }
    @AlwaysEventually var receipt3Clears: Bool { !receipts.keys.contains(3) }
    @AlwaysEventually var receipt4Clears: Bool { !receipts.keys.contains(4) }
    @AlwaysEventually var receipt5Clears: Bool { !receipts.keys.contains(5) }
}
