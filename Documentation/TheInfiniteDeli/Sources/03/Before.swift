@testable import DeliMenu
import SwiftTLA
import SwiftTLAMacros

@Outputs
enum Counter: Hashable, Sendable {
    case receipt(value: Receipt)
    case soldOut(item: MenuItem)
    case served(sandwich: Sandwich)
}

@TLAModel(outputs: Counter.self)
struct UnreservedDeli {
    private(set) var onHand: [MenuItem: Int] = [
        .reuben: 5, .blt: 5, .grilledCheese: 5, .hotDog: 5
    ]
    private(set) var paid: [MenuItem: Int] = [
        .reuben: 0, .blt: 0, .grilledCheese: 0, .hotDog: 0
    ]
    private(set) var tickets: [Ticket] = []
    private(set) var receipts: [Receipt] = []
    private(set) var unclaimed: [Sandwich] = []
    private(set) var lastNumber = 0

    @Action mutating func pay(_ item: MenuItem) throws {
        try #when(tickets.count < 5)
        if onHand[item]! > 0 {
            paid[item] = paid[item]! + 1
            lastNumber = lastNumber % 5 + 1
            let receipt = Receipt(number: lastNumber, item: item)
            receipts.append(receipt)
            tickets.append(Ticket(number: lastNumber, item: item))
            outputs.receipt(value: receipt)
        } else {
            outputs.soldOut(item: item)
        }
    }

    @Fair @Action mutating func prepare() throws {
        try #when(!tickets.isEmpty)
        let ticket = tickets[0]
        try #when(onHand[ticket.item]! > 0)
        onHand[ticket.item] = onHand[ticket.item]! - 1
        tickets.remove(at: 0)
        let lunch = Sandwich(number: ticket.number, item: ticket.item)
        outputs.served(sandwich: lunch)
        if receipts[0].number == lunch.number && receipts[0].item == lunch.item {
            receipts.remove(at: 0)
        } else {
            unclaimed.append(lunch)
        }
    }

    @Invariant var enoughReubens: Bool { paid[.reuben]! <= 5 }

    @Invariant var neverOversell: Bool {
        paid[.reuben]! <= 5 && paid[.blt]! <= 5 &&
        paid[.grilledCheese]! <= 5 && paid[.hotDog]! <= 5
    }

    @Invariant var rightSandwich: Bool { unclaimed.isEmpty && tickets.count == receipts.count }
    @AlwaysEventually var everyoneEats: Bool { receipts.isEmpty }
}
