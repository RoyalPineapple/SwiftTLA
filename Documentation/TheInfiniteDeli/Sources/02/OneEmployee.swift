import SwiftTLA
import SwiftTLAMacros

@Outputs
enum Lunch: Hashable, Sendable {
    case receipt(value: OneEmployee.Receipt)
    case sandwich(value: OneEmployee.Sandwich)
}

@TLAModel(outputs: Lunch.self)
struct OneEmployee {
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

    @Process private static func employee() async throws {
        while true { try await serve() }
    }

    @Step private mutating func serve() throws {
        try #when(waiting > 0)
        let ticket = tickets[0]
        tickets.remove(at: 0)
        let sandwich = Sandwich(number: ticket.number, item: ticket.item)
        nowServing += 1
        outputs.sandwich(value: sandwich)
    }
}
