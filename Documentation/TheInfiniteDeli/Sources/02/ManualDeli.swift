import SwiftTLA
import SwiftTLAMacros

@Outputs
enum Sale: Hashable, Sendable {
    case receipt(value: ManualDeli.Receipt)
    case sandwich(value: ManualDeli.Sandwich)
}

@TLAModel(outputs: Sale.self)
struct ManualDeli {
    enum MenuItem: String, CaseIterable, Hashable, Sendable, FormalCollectionElement {
        case blt, grilledCheese, reuben, hotDog
    }

    struct Receipt: Hashable, Sendable {
        let number: Int
        let item: MenuItem
    }

    struct Ticket: Hashable, Sendable, FormalCollectionElement {
        let number: Int
        let item: MenuItem
    }

    struct Sandwich: Hashable, Sendable {
        let number: Int
        let item: MenuItem
    }

    private(set) var lastTicket = 0
    private(set) var nowServing = 0
    private(set) var tickets: [Ticket] = []
    var waiting: Int { tickets.count }

    @Action mutating func pay(_ item: MenuItem) throws {
        try #when(lastTicket < 150)
        lastTicket += 1
        let receipt = Receipt(number: lastTicket, item: item)
        let ticket = Ticket(number: lastTicket, item: item)
        tickets.append(ticket)
        outputs.receipt(value: receipt)
    }

    @Action mutating func serve() throws {
        try #when(waiting > 0)
        let ticket = tickets[0]
        tickets.remove(at: 0)
        let sandwich = Sandwich(number: ticket.number, item: ticket.item)
        nowServing += 1
        outputs.sandwich(value: sandwich)
    }
}
